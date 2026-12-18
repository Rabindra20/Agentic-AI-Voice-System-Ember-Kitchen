output "instance_id"         { value = aws_connect_instance.main.id }
output "instance_arn"        { value = aws_connect_instance.main.arn }
output "general_queue_arn"   { value = aws_connect_queue.general.arn }
output "emergency_queue_arn" { value = aws_connect_queue.emergency.arn }
output "contact_flow_arn"    { value = aws_connect_contact_flow.main.arn }
output "cases_domain_id"     { value = "" }