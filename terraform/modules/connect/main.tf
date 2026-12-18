# ── Connect instance ──────────────────────────────────────────────────────────

resource "aws_connect_instance" "main" {
  identity_management_type = "CONNECT_MANAGED"
  instance_alias           = var.env_config.instance_alias
  inbound_calls_enabled    = var.env_config.inbound_calls_enabled
  outbound_calls_enabled   = var.env_config.outbound_calls_enabled
}

# ── Hours of operation: Tue–Sun 10:00–22:00 Europe/London ────────────────────

resource "aws_connect_hours_of_operation" "main" {
  instance_id = aws_connect_instance.main.id
  name        = "${var.prefix}-Hours"
  time_zone   = "Europe/London"

  dynamic "config" {
    for_each = ["TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY", "SUNDAY"]
    content {
      day = config.value
      start_time {
        hours   = 10
        minutes = 0
      }
      end_time {
        hours   = 22
        minutes = 0
      }
    }
  }
}

# ── Queues ────────────────────────────────────────────────────────────────────

resource "aws_connect_queue" "general" {
  instance_id           = aws_connect_instance.main.id
  name                  = "${var.prefix}-GeneralQueue"
  hours_of_operation_id = aws_connect_hours_of_operation.main.hours_of_operation_id
  max_contacts          = var.env_config.general_queue_max
}

resource "aws_connect_queue" "emergency" {
  instance_id           = aws_connect_instance.main.id
  name                  = "${var.prefix}-EmergencyQueue"
  hours_of_operation_id = aws_connect_hours_of_operation.main.hours_of_operation_id
  max_contacts          = var.env_config.emergency_queue_max
}

# ── Contact flow ──────────────────────────────────────────────────────────────
# Minimal valid inbound flow: greet → disconnect.
# Full Lex + queue routing is configured in the Connect console after deploy,
# by importing the flow from contact-flows/MainFlow.json.

resource "aws_connect_contact_flow" "main" {
  instance_id = aws_connect_instance.main.id
  name        = "${var.prefix}-MainFlow"
  type        = "CONTACT_FLOW"

  content = jsonencode({
    Version     = "2019-10-30"
    StartAction = "greet"
    Actions = [
      {
        Identifier = "greet"
        Type       = "MessageParticipant"
        Parameters = {
          Text = "Thank you for calling Ember Kitchen. We are setting up. Please call back shortly."
        }
        Transitions = {
          NextAction = "end"
          Errors     = []
          Conditions = []
        }
      },
      {
        Identifier  = "end"
        Type        = "DisconnectParticipant"
        Parameters  = {}
        Transitions = {}
      }
    ]
  })
}
