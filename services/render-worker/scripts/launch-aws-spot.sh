#!/usr/bin/env bash
# Launches a 4 vCPU / 8 GB RAM Spot EC2 render-worker instance in the active AWS CLI account.
# Usage:
#   AWS_REGION=us-east-1 KEY_NAME=my-key SECURITY_GROUP_ID=sg-xxxx SUBNET_ID=subnet-xxxx bash services/render-worker/scripts/launch-aws-spot.sh
set -euo pipefail

AWS_REGION="${AWS_REGION:-us-east-1}"
INSTANCE_TYPE="${INSTANCE_TYPE:-c6i.xlarge}"
VOLUME_SIZE_GB="${VOLUME_SIZE_GB:-40}"
KEY_NAME="${KEY_NAME:?Set KEY_NAME to an existing EC2 key pair name}"
SECURITY_GROUP_ID="${SECURITY_GROUP_ID:?Set SECURITY_GROUP_ID to a security group ID}"
SUBNET_ID="${SUBNET_ID:-}"

echo "Resolving latest Ubuntu 24.04 LTS AMI in ${AWS_REGION}..."
AMI_ID=$(aws ssm get-parameters \
  --region "${AWS_REGION}" \
  --names /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --query "Parameters[0].Value" \
  --output text)

echo "Launching ${INSTANCE_TYPE} Spot instance (${AMI_ID})..."
SUBNET_FLAG=""
if [ -n "${SUBNET_ID}" ]; then
  SUBNET_FLAG="--subnet-id ${SUBNET_ID}"
fi

# shellcheck disable=SC2086
INSTANCE_ID=$(aws ec2 run-instances \
  --region "${AWS_REGION}" \
  --image-id "${AMI_ID}" \
  --instance-type "${INSTANCE_TYPE}" \
  --key-name "${KEY_NAME}" \
  --security-group-ids "${SECURITY_GROUP_ID}" \
  ${SUBNET_FLAG} \
  --instance-market-options '{"MarketType":"spot","SpotOptions":{"SpotInstanceType":"persistent","InstanceInterruptionBehavior":"stop"}}' \
  --block-device-mappings "[{\"DeviceName\":\"/dev/sda1\",\"Ebs\":{\"VolumeSize\":${VOLUME_SIZE_GB},\"VolumeType\":\"gp3\",\"DeleteOnTermination\":true}}]" \
  --tag-specifications 'ResourceType=instance,Tags=[{Key=Name,Value=trimqa-2d-render-worker}]' \
  --query "Instances[0].InstanceId" \
  --output text)

echo "Waiting for instance ${INSTANCE_ID} to reach running state..."
aws ec2 wait instance-running --region "${AWS_REGION}" --instance-ids "${INSTANCE_ID}"

PUBLIC_IP=$(aws ec2 describe-instances \
  --region "${AWS_REGION}" \
  --instance-ids "${INSTANCE_ID}" \
  --query "Reservations[0].Instances[0].PublicIpAddress" \
  --output text)

echo "Ready!"
echo "  INSTANCE_ID: ${INSTANCE_ID}"
echo "  PUBLIC_IP:   ${PUBLIC_IP}"
echo "Next: set RENDER_WORKER_HOST=${PUBLIC_IP} in GitHub Secrets and run Deploy 2D Render Worker to AWS EC2."
