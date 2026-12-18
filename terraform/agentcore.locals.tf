locals {
  envs_agentcore = {
    demo = {
      claude_model_id             = "us.anthropic.claude-haiku-4-5-20251001-v1:0"
      idle_session_ttl_in_seconds = 600
    }
  }
  agentcore_config = local.envs_agentcore[var.env]
}
