variable "prefix" { type = string }
variable "env_config" { type = any }
variable "reservations_table_name" { type = string }
variable "reservations_table_arn" { type = string }
variable "call_log_table_name" { type = string }
variable "call_log_table_arn" { type = string }
variable "qdrant_public_ip" {
  type    = string
  default = ""
}
variable "connect_domain_id" {
  type    = string
  default = ""
}
variable "connect_cases_domain_id" {
  type    = string
  default = ""
}
