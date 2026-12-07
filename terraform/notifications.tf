# ---------- Transfer notifications: SQS queue -> worker pod -> SES email ----------
#
# backend pod --SendMessage--> SQS --ReceiveMessage--> worker pod --SendEmail--> SES --> notify_email
#                               └─ 5 failed tries ─▶ dead-letter queue
#
# Pods get AWS permissions with IRSA (IAM Roles for Service Accounts), without any stored key:
#   1. k3s signs each pod's service-account token and publishes its public keys in a small S3 bucket.
#   2. IAM trusts that bucket as an OpenID Connect (OIDC) identity provider.
#   3. A pod trades its token for short-lived credentials of ONE role (STS AssumeRoleWithWebIdentity).
# The role trust policies below name the exact Kubernetes service account allowed to assume each role.
#
# SMS is not built yet: India requires DLT registration before AWS can deliver it.

data "aws_caller_identity" "current" {}

locals {
  oidc_bucket = "novabank-lab-oidc-${data.aws_caller_identity.current.account_id}"
  oidc_host   = "${local.oidc_bucket}.s3.${var.region}.amazonaws.com"
  oidc_issuer = "https://${local.oidc_host}"
  # role name => the Kubernetes service account (namespace novabank) allowed to assume it
  irsa_roles = {
    publisher = "backend"
    worker    = "notifier"
  }
  # Built from the names, not from the role resources: the server needs the ARNs at first boot, but the roles can
  # only be created after the server has published the OIDC documents (see terraform_data.oidc_documents_ready).
  pod_role_arn = { for k, _ in local.irsa_roles : k => "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/novabank-lab-${k}" }
}

# ---------- Queues ----------

resource "aws_sqs_queue" "dlq" {
  name                      = "novabank-lab-notifications-dlq"
  sqs_managed_sse_enabled   = true
  message_retention_seconds = 1209600 # 14 days to look at failures
}

resource "aws_sqs_queue" "notifications" {
  name                       = "novabank-lab-notifications"
  sqs_managed_sse_enabled    = true # encrypted at rest
  visibility_timeout_seconds = 60   # time the worker has before a message is offered again
  receive_wait_time_seconds  = 20   # long polling: fewer empty calls

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = 5
  })
}

# ---------- SES: the sender and the (fixed) recipient are the same verified address ----------
# AWS emails a verification link to notify_email when this is created: click it before the first transfer.
# New accounts are in the SES sandbox: mail is delivered only to verified addresses.

resource "aws_ses_email_identity" "notify" {
  email = var.notify_email
}

# ---------- IRSA: OIDC discovery documents in S3 ----------
# Only two small public files (the discovery document and the PUBLIC signing keys). The first-boot script uploads them.

resource "aws_s3_bucket" "oidc" {
  bucket        = local.oidc_bucket
  force_destroy = true # lab: the instance uploads the objects, Terraform does not know them
}

resource "aws_s3_bucket_public_access_block" "oidc" {
  bucket                  = aws_s3_bucket.oidc.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = false # needed for the two public-read objects below
  restrict_public_buckets = false
}

data "aws_iam_policy_document" "oidc_public_read" {
  statement {
    sid     = "PublicReadOidcDocuments"
    actions = ["s3:GetObject"]
    resources = [
      "${aws_s3_bucket.oidc.arn}/.well-known/openid-configuration",
      "${aws_s3_bucket.oidc.arn}/keys.json",
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
  }
}

resource "aws_s3_bucket_policy" "oidc" {
  bucket     = aws_s3_bucket.oidc.id
  policy     = data.aws_iam_policy_document.oidc_public_read.json
  depends_on = [aws_s3_bucket_public_access_block.oidc]
}

# IAM checks that the discovery document is reachable when it creates the provider, and the document only exists
# once the server's first-boot script has uploaded it. So wait for it (up to 20 minutes) before creating the provider.
resource "terraform_data" "oidc_documents_ready" {
  triggers_replace = aws_instance.lab.id

  provisioner "local-exec" {
    command = <<-EOT
      for i in $(seq 1 120); do
        curl -fsS "${local.oidc_issuer}/.well-known/openid-configuration" >/dev/null \
          && curl -fsS "${local.oidc_issuer}/keys.json" >/dev/null && exit 0
        sleep 10
      done
      echo "OIDC documents never appeared: check /var/log/novabank-bootstrap.log on the server" >&2
      exit 1
    EOT
  }
}

resource "aws_iam_openid_connect_provider" "k3s" {
  url            = local.oidc_issuer
  client_id_list = ["sts.amazonaws.com"]
  depends_on     = [terraform_data.oidc_documents_ready]
}

# The node (first boot only) may write exactly these two objects, nothing else in S3.
data "aws_iam_policy_document" "publish_oidc_docs" {
  statement {
    actions = ["s3:PutObject"]
    resources = [
      "${aws_s3_bucket.oidc.arn}/.well-known/openid-configuration",
      "${aws_s3_bucket.oidc.arn}/keys.json",
    ]
  }
}

resource "aws_iam_role_policy" "publish_oidc_docs" {
  name   = "publish-oidc-documents"
  role   = aws_iam_role.lab.id
  policy = data.aws_iam_policy_document.publish_oidc_docs.json
}

# ---------- Pod roles: one per job, least privilege ----------

data "aws_iam_policy_document" "irsa_trust" {
  for_each = local.irsa_roles

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.k3s.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["system:serviceaccount:novabank:${each.value}"]
    }
  }
}

resource "aws_iam_role" "pod" {
  for_each           = local.irsa_roles
  name               = "novabank-lab-${each.key}" # keep in step with local.pod_role_arn
  description        = "NovaBank pod role ${each.key}: assumed only by service account ${each.value}"
  assume_role_policy = data.aws_iam_policy_document.irsa_trust[each.key].json
}

data "aws_iam_policy_document" "publisher" {
  statement {
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.notifications.arn]
  }
}

data "aws_iam_policy_document" "worker" {
  statement {
    actions   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:ChangeMessageVisibility", "sqs:GetQueueAttributes"]
    resources = [aws_sqs_queue.notifications.arn]
  }
  statement {
    actions   = ["ses:SendEmail"]
    resources = [aws_ses_email_identity.notify.arn]
    condition {
      test     = "StringEquals"
      variable = "ses:FromAddress"
      values   = [var.notify_email]
    }
  }
}

resource "aws_iam_role_policy" "publisher" {
  name   = "send-to-notifications-queue"
  role   = aws_iam_role.pod["publisher"].id
  policy = data.aws_iam_policy_document.publisher.json
}

resource "aws_iam_role_policy" "worker" {
  name   = "read-queue-and-send-email"
  role   = aws_iam_role.pod["worker"].id
  policy = data.aws_iam_policy_document.worker.json
}
