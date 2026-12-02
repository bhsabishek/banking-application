# ---------- CI/CD: let GitHub Actions deploy WITHOUT storing AWS keys in GitHub ----------
#
# GitHub signs a short-lived token for each workflow run (OIDC). AWS trusts that token
# only for this repository's production environment and swaps it for temporary credentials of the
# deploy role below. Nothing secret is stored in GitHub for AWS.

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "github_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    # Only jobs of this one repository that run in its "production" environment.
    # (A job with an environment gets sub = repo:OWNER/REPO:environment:NAME.)
    # The environment can be limited to the main branch and given required reviewers in GitHub.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repository}:environment:production"]
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  name                 = "novabank-github-deploy"
  description          = "GitHub Actions (production environment) deploys NovaBank to the lab EC2 via SSM"
  assume_role_policy   = data.aws_iam_policy_document.github_assume.json
  max_session_duration = 3600
}

# The deploy role can do exactly one thing: run a shell script on THIS instance through SSM,
# and read the result. It cannot start/stop instances, read secrets or touch anything else.
data "aws_iam_policy_document" "github_deploy" {
  statement {
    sid     = "RunDeployScriptOnLabInstance"
    actions = ["ssm:SendCommand"]
    resources = [
      aws_instance.lab.arn,
      "arn:aws:ssm:${var.region}::document/AWS-RunShellScript",
    ]
  }
  statement {
    sid       = "ReadCommandResults"
    actions   = ["ssm:ListCommandInvocations", "ssm:GetCommandInvocation"]
    resources = ["*"] # these actions do not support resource-level restrictions
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  name   = "deploy-novabank-via-ssm"
  role   = aws_iam_role.github_deploy.id
  policy = data.aws_iam_policy_document.github_deploy.json
}
