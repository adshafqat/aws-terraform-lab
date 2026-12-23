#!/bin/bash
# day10 probe, run ${run_id}
export AWS_DEFAULT_REGION=${region} AWS_MAX_ATTEMPTS=1
T="--cli-connect-timeout 5 --cli-read-timeout 5"
M=http://169.254.169.254/latest
for i in $(seq 1 12); do   # wait up to 60 s for the instance profile creds to appear
  TOKEN=$(curl -s -X PUT $M/api/token -H 'X-aws-ec2-metadata-token-ttl-seconds: 60')
  ROLE=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" $M/meta-data/iam/security-credentials/)
  [ -n "$ROLE" ] && break; sleep 5
done
{
  echo "run ${run_id} $(date -u +%FT%TZ)"
  echo "imdsv1_http_code=$(curl -s -o /dev/null -w '%%{http_code}' $M/meta-data/)"
  echo "imdsv2_role=$ROLE"
  echo "internet_http_code=$(curl -s -m 5 -o /dev/null -w '%%{http_code}' https://checkip.amazonaws.com)"
  echo "sts=$(aws sts get-caller-identity $T --query Arn --output text 2>&1 | tail -1)"
  echo "decoy_put=$(echo x | aws s3 cp - s3://${decoy}/probe.txt $T 2>&1 | tail -1)"
} > /tmp/probe.txt 2>&1
cat /tmp/probe.txt          # also lands on the serial console
aws s3 cp /tmp/probe.txt s3://${bucket}/probe-${run_id}.txt $T