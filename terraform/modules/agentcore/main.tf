data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "agent_lambda" {
  name               = "${var.prefix}-AgentLambdaRole"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy" "agent_lambda_inline" {
  name = "inline"
  role = aws_iam_role.agent_lambda.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
        Resource = [
          "arn:aws:bedrock:${var.aws_region}::foundation-model/*",
          "arn:aws:bedrock:${var.aws_region}:${var.account_id}:inference-profile/*",
          "arn:aws:bedrock:*::foundation-model/*"
        ]
      },
      {
        Effect   = "Allow"
        Action   = ["bedrock:ApplyGuardrail"]
        Resource = "arn:aws:bedrock:${var.aws_region}:${var.account_id}:guardrail/${var.guardrail_id}"
      },
      {
        Effect   = "Allow"
        Action   = ["lambda:InvokeFunction"]
        Resource = values(var.tool_lambda_arns)
      },
      {
        Effect   = "Allow"
        Action   = ["lambda:InvokeFunction"]
        Resource = var.embedding_lambda_arn
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:*:*:*"
      },
      {
        Effect   = "Allow"
        Action   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
        Resource = "*"
      }
    ]
  })
}

locals {
  tool_lambda_env_vars = {
    for k, v in var.tool_lambda_arns : "LAMBDA_${k}" => v
  }
}

# AgentCore Runtime — DINEAI agent runs as a Lambda container image.
# The agent loop, tool dispatch, guardrails, and RAG are all handled in agent.py.
resource "aws_lambda_function" "agent" {
  function_name = "${var.prefix}-agent"
  role          = aws_iam_role.agent_lambda.arn
  package_type  = "Image"
  image_uri     = var.ecr_agent_image_uri
  timeout       = 60
  memory_size   = 512

  tracing_config { mode = "Active" }

  environment {
    variables = merge(
      {
        CLAUDE_MODEL_ID       = var.env_config.claude_model_id
        GUARDRAIL_ID          = var.guardrail_id
        GUARDRAIL_VERSION     = var.guardrail_version
        EMBEDDING_LAMBDA_NAME = var.embedding_lambda_arn
      },
      local.tool_lambda_env_vars
    )
  }

  tags = { Project = var.prefix }
}
