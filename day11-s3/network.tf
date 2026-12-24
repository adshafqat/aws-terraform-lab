data "aws_availability_zones" "az" { state = "available" }

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_vpc" "lab" {
  cidr_block           = "10.43.0.0/24"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "day11" }
}

resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.lab.id
  cidr_block              = "10.43.0.0/26"
  availability_zone       = data.aws_availability_zones.az.names[0]
  map_public_ip_on_launch = false
  tags                    = { Name = "day11-private" }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.lab.id
  tags   = { Name = "day11-private" }
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

data "aws_iam_policy_document" "s3_endpoint" {
  statement {
    sid = "OnlyTheRegistryBucket"
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    actions   = ["s3:ListBucket", "s3:GetObject", "s3:PutObject"]
    resources = local.bucket_and_objects
  }
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.lab.id
  service_name      = "com.amazonaws.${data.aws_region.r.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]
  policy            = data.aws_iam_policy_document.s3_endpoint.json
}

resource "aws_security_group" "node" {
  name        = "day11-node"
  description = "day11 node: egress to S3 only"
  vpc_id      = aws_vpc.lab.id
}

resource "aws_vpc_security_group_egress_rule" "node_to_s3" {
  security_group_id = aws_security_group.node.id
  prefix_list_id    = aws_vpc_endpoint.s3.prefix_list_id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_launch_template" "node" {
  name_prefix   = "day11-node-"
  image_id      = data.aws_ssm_parameter.al2023.insecure_value
  instance_type = "t3.micro"

  iam_instance_profile { name = aws_iam_instance_profile.registry.name }
  vpc_security_group_ids = [aws_security_group.node.id]

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/probe.sh", {
    bucket = aws_s3_bucket.registry.bucket
    region = data.aws_region.r.region
  }))
}

resource "aws_instance" "node" {
  subnet_id = aws_subnet.private.id
  launch_template {
    id      = aws_launch_template.node.id
    version = aws_launch_template.node.latest_version
  }
  tags = { Name = "day11-node" }

  # fences and permissions must exist before the probe runs at boot
  depends_on = [aws_s3_bucket_policy.registry, aws_iam_role_policy.registry, aws_route_table_association.private]
}