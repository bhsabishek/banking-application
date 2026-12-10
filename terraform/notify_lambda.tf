# ---------- Notification Lambda: SQS queue -> Lambda -> SES email ----------
#
# SQS --(event source mapping, batches of up to 10)--> Lambda "notify" --SendEmail--> SES --> notify_email
#
# AWS polls the queue and invokes the function: there is no pod, no polling loop and no IRSA role. The function
# code is lambda/notify/handler.py. Failed messages are reported back (partial batch response), so only they are
# retried and, after 5 failed receives, moved to the dead-letter queue by the queue's redrive policy.

data "archive_file" "notify" {
  type        = "zip"
  source_file = "${path.module}/../lambda/notify/handler.py"
  output_path = "${path.module}/notify.zip"
}

resource "aws_cloudwatch_log_group" "notify" {
  name              = "/aws/lambda/novabank-lab-notify"
  retention_in_days = 14
}

data "aws_iam_policy_document" "notify_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "notify" {
  name               = "novabank-lab-notify-lambda"
  description        = "NovaBank notification Lambda: reads the queue, sends email from the verified address, writes its logs"
  assume_role_policy = data.aws_iam_policy_document.notify_trust.json
}

data "aws_iam_policy_document" "notify" {
  statement { # what the event source mapping needs to read and delete messages for the function
    actions   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"]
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
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.notify.arn}:*"]
  }
}

resource "aws_iam_role_policy" "notify" {
  name   = "read-queue-send-email-write-logs"
  role   = aws_iam_role.notify.id
  policy = data.aws_iam_policy_document.notify.json
}

resource "aws_lambda_function" "notify" {
  function_name    = "novabank-lab-notify"
  role             = aws_iam_role.notify.arn
  runtime          = "python3.12"
  handler          = "handler.lambda_handler"
  filename         = data.archive_file.notify.output_path
  source_code_hash = data.archive_file.notify.output_base64sha256
  timeout          = 10 # the queue's visibility timeout (60 s) must be at least 6 times this
  memory_size      = 128

  environment {
    variables = {
      NOTIFY_EMAIL = var.notify_email
    }
  }

  depends_on = [aws_cloudwatch_log_group.notify, aws_iam_role_policy.notify]
}

resource "aws_lambda_event_source_mapping" "notify" {
  event_source_arn        = aws_sqs_queue.notifications.arn
  function_name           = aws_lambda_function.notify.arn
  batch_size              = 10
  function_response_types = ["ReportBatchItemFailures"]

  scaling_config {
    maximum_concurrency = 2 # lab: stay well under the SES sandbox send rate
  }
}
