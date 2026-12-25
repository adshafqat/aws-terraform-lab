variable "account" {
  type = string
  validation {
    condition     = contains(["a", "b"], var.account)
    error_message = "account must be a or b."
  }
}

variable "apps" {
  type = set(string)
}

variable "boundary_arn" {
  type        = string
  description = "Permissions boundary for every role this module creates. Null only in break B1."
}

variable "reader_principal_arn" {
  type = string
}

variable "extra_reader_actions" {
  type    = list(string)
  default = [] # break B3 only
}
