output "reader_role_arns" {
  value = { for k, r in aws_iam_role.reader : k => r.arn }
}

output "secret_arns" {
  value = { for k, s in aws_secretsmanager_secret.app : k => s.arn }
}
