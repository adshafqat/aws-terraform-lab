#!/bin/bash
# day11 probe: the registry role, from inside the VPC, through the S3 gateway endpoint
export AWS_DEFAULT_REGION=${region} AWS_MAX_ATTEMPTS=1
T="--cli-connect-timeout 5 --cli-read-timeout 5"
M=http://169.254.169.254/latest
for i in $(seq 1 12); do
  TOKEN=$(curl -s -X PUT $M/api/token -H 'X-aws-ec2-metadata-token-ttl-seconds: 60')
  ROLE=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" $M/meta-data/iam/security-credentials/)
  [ -n "$ROLE" ] && break; sleep 5
done
sleep 20   # IAM eventual consistency
echo "node payload" > /tmp/payload.txt
{
  echo "run $(date -u +%FT%TZ) role=$ROLE"
  echo "put_default=$(aws s3 cp /tmp/payload.txt s3://${bucket}/node/default.txt $T 2>&1 | tail -1)"
  echo "put_aes256=$(aws s3 cp /tmp/payload.txt s3://${bucket}/node/aes.txt --sse AES256 $T 2>&1 | tail -1)"
  echo "head_default=$(aws s3api head-object --bucket ${bucket} --key node/default.txt $T --query '[ServerSideEncryption,BucketKeyEnabled]' --output text 2>&1 | tail -1)"
} > /tmp/probe.txt 2>&1
cat /tmp/probe.txt
aws s3 cp /tmp/probe.txt s3://${bucket}/node/probe.txt $T