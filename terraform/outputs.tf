output "vpc_id" {
  value = try(one(module.vpc[*].vpc_id), null)
}

output "public_subnet_ids" {
  value = try(one(module.vpc[*].public_subnet_ids), null)
}

output "private_subnet_ids" {
  value = try(one(module.vpc[*].private_subnet_ids), null)
}

output "ecr_agent_repository_url" {
  value       = try(one(module.ecr[*].agent_repository_url), null)
  description = "ECR URL for the DINEAI agent image (AgentCore Runtime)"
}

output "reservations_table_name" {
  value = try(one(module.dynamodb[*].reservations_table_name), null)
}

output "call_log_table_name" {
  value = try(one(module.dynamodb[*].call_log_table_name), null)
}

output "guardrail_id" {
  value = try(one(module.guardrails[*].guardrail_id), null)
}

output "alarm_topic_arn" {
  value = try(one(module.observability[*].alarm_topic_arn), null)
}

output "qdrant_instance_id" {
  value = try(one(module.rag[*].qdrant_instance_id), null)
}

output "qdrant_private_ip" {
  value = try(one(module.rag[*].qdrant_private_ip), null)
}
