output "agent_lambda_arn" {
  value       = aws_lambda_function.agent.arn
  description = "ARN of the DINEAI AgentCore container Lambda"
}
