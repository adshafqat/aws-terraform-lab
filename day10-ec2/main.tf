variable "enable_sts_endpoint" {
  type    = bool
  default = false   # run 1: false (STS unreachable); run 2: true
}

variable "run_id" {
  type    = string
  default = "1"     # bump to re-run the probe (replaces the instance)
}

data "aws_region" "r" {}
data "aws_availability_zones" "az" { state = "available" }

# Latest Amazon Linux 2023 AMI, looked up instead of hard-coding an AMI ID
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

# ---------- network: no IGW, no NAT ----------
resource "aws_vpc" "lab" {
  cidr_block           = "10.42.0.0/24"
  enable_dns_support   = true
  enable_dns_hostnames = true   # both needed for interface-endpoint private DNS
  tags                 = { Name = "day10" }
}

resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.lab.id
  cidr_block              = "10.42.0.0/26"
  availability_zone       = data.aws_availability_zones.az.names[0]
  map_public_ip_on_launch = false
  tags                    = { Name = "day10-private" }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.lab.id   # no route blocks: only the implicit "local" route
  tags   = { Name = "day10-private" }
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# ---------- buckets ----------
resource "aws_s3_bucket" "results" {
  bucket_prefix = "atl-day10-results-"
  force_destroy = true   # lab only
}

resource "aws_s3_bucket" "decoy" {
  bucket_prefix = "atl-day10-decoy-"   # the role may write here; the endpoint won't let it
  force_destroy = true
}

# ---------- S3 gateway endpoint + its policy ----------
data "aws_iam_policy_document" "s3_endpoint" {
  statement {
    sid = "OnlyTheResultsBucket"
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${aws_s3_bucket.results.arn}/*"]
  }
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.lab.id
  service_name      = "com.amazonaws.${data.aws_region.r.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]   # adds "S3 prefix list → vpce" to this table
  policy            = data.aws_iam_policy_document.s3_endpoint.json
}

# ---------- security groups ----------
resource "aws_security_group" "node" {
  name        = "day10-node"
  description = "day10 node: egress to S3 and the endpoints only"
  vpc_id      = aws_vpc.lab.id
}

resource "aws_security_group" "endpoints" {
  name        = "day10-endpoints"
  description = "day10 interface endpoints: 443 from the node only"
  vpc_id      = aws_vpc.lab.id
}

resource "aws_vpc_security_group_egress_rule" "node_to_s3" {
  security_group_id = aws_security_group.node.id
  prefix_list_id    = aws_vpc_endpoint.s3.prefix_list_id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "node_to_endpoints" {
  security_group_id            = aws_security_group.node.id
  referenced_security_group_id = aws_security_group.endpoints.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_security_group_ingress_rule" "endpoints_from_node" {
  security_group_id            = aws_security_group.endpoints.id
  referenced_security_group_id = aws_security_group.node.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

# ---------- STS interface endpoint (run 2) ----------
resource "aws_vpc_endpoint" "sts" {
  count               = var.enable_sts_endpoint ? 1 : 0
  vpc_id              = aws_vpc.lab.id
  service_name        = "com.amazonaws.${data.aws_region.r.region}.sts"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = true
}

# ---------- node identity ----------
data "aws_iam_policy_document" "ec2_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name                 = "day10-node"
  assume_role_policy   = data.aws_iam_policy_document.ec2_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "node" {
  statement {
    sid       = "WriteBothBuckets"   # deliberately broader than the endpoint allows
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.results.arn}/*", "${aws_s3_bucket.decoy.arn}/*"]
  }
}

resource "aws_iam_role_policy" "node" {
  name   = "day10-node"
  role   = aws_iam_role.node.id
  policy = data.aws_iam_policy_document.node.json
}

resource "aws_iam_instance_profile" "node" {
  name = "day10-node"
  role = aws_iam_role.node.name
}

# ---------- launch template + instance ----------
resource "aws_launch_template" "node" {
  name_prefix   = "day10-node-"
  image_id      = data.aws_ssm_parameter.al2023.insecure_value
  instance_type = "t3.micro"

  iam_instance_profile { name = aws_iam_instance_profile.node.name }
  vpc_security_group_ids = [aws_security_group.node.id]

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"   # IMDSv2 only
    http_put_response_hop_limit = 1            # token can't cross an extra hop (containers)
    instance_metadata_tags      = "disabled"
  }

  block_device_mappings {
    device_name = "/dev/xvda"   # AL2023 root device
    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      encrypted             = true   # aws/ebs key unless you set kms_key_id
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/probe.sh", {
    bucket = aws_s3_bucket.results.bucket
    decoy  = aws_s3_bucket.decoy.bucket
    region = data.aws_region.r.region
    run_id = var.run_id
  }))
}

resource "aws_instance" "node" {
  subnet_id = aws_subnet.private.id

  launch_template {
    id      = aws_launch_template.node.id
    version = aws_launch_template.node.latest_version
  }

  tags = { Name = "day10-node" }

  depends_on = [aws_vpc_endpoint.sts, aws_route_table_association.private]

  lifecycle {
    replace_triggered_by = [aws_launch_template.node.latest_version]   # new probe = new instance
  }
}

output "results_bucket" { value = aws_s3_bucket.results.bucket }