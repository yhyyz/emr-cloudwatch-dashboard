#!/usr/bin/env bash
# put-dashboard.sh — Create/update the "EMR Cluster Health" CloudWatch dashboard.
#
# The dashboard JSON is GENERIC: its widgets carry the placeholder cluster id
# `j-XXXXXXXXXXXXX` plus a `pattern` dashboard variable (ClusterId) whose dropdown is
# auto-populated from the live JobFlowIds in the viewing account/Region. There is NO
# default cluster — whoever opens the dashboard simply picks their cluster from the
# "EMR ClusterId" selector at the top.
#
# Usage: ./put-dashboard.sh [cluster-id] [region] [dashboard-name]
#   cluster-id      optional. If omitted, the dashboard stays GENERIC (recommended for
#                   sharing — the viewer selects a cluster from the dropdown).
#                   If supplied, that cluster id is baked in as the pre-selected default.
#   region          default: us-east-1
#   dashboard-name  default: EMR-Cluster-Health
set -euo pipefail

PLACEHOLDER="j-XXXXXXXXXXXXX"
CLUSTER_ID="${1:-}"
REGION="${2:-us-east-1}"
DASH_NAME="${3:-EMR-Cluster-Health}"
SRC="$(dirname "$0")/EMR-Cluster-Health-dashboard.json"

BODY=$(mktemp)
if [ -n "$CLUSTER_ID" ]; then
  sed "s/${PLACEHOLDER}/${CLUSTER_ID}/g" "$SRC" > "$BODY"
  SEL="default cluster ${CLUSTER_ID}"
else
  cp "$SRC" "$BODY"
  SEL="GENERIC (no default — viewer picks from the ClusterId dropdown)"
fi
# Retarget the widget region if a non-default Region is requested.
[ "$REGION" != "us-east-1" ] && sed -i "s/\"us-east-1\"/\"${REGION}\"/g" "$BODY"

echo "Putting dashboard '${DASH_NAME}' — ${SEL}, region ${REGION}..."
aws cloudwatch put-dashboard --dashboard-name "$DASH_NAME" \
  --dashboard-body "file://${BODY}" --region "$REGION"

echo "Console: https://${REGION}.console.aws.amazon.com/cloudwatch/home?region=${REGION}#dashboards/dashboard/${DASH_NAME}"
rm -f "$BODY"
