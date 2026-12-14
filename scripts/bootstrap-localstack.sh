#!/usr/bin/env bash
set -euo pipefail

export LSTK_ENDPOINT_URL="${LSTK_ENDPOINT_URL:-http://localhost:4566}"
BUCKET="tfstate"
REGION="${AWS_DEFAULT_REGION:-ap-south-1}"

if lstk aws s3api head-bucket --bucket "$BUCKET" --region "$REGION" 2>/dev/null; then
echo "Bucket $BUCKET already exists"
else
lstk aws s3api create-bucket \
    --bucket "$BUCKET" \
    --region "$REGION" \
    --create-bucket-configuration LocationConstraint="$REGION"
echo "Created bucket $BUCKET"
fi

lstk aws s3api put-bucket-versioning \
--bucket "$BUCKET" \
--region "$REGION" \
--versioning-configuration Status=Enabled