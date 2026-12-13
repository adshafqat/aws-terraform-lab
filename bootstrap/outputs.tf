output "state_bucket" { value = aws_s3_bucket.state.bucket }
output "running_as"   { value = data.aws_caller_identity.me.arn }  # should match the CLI identity