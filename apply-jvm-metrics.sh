#!/usr/bin/env bash
# apply-jvm-metrics.sh — Enable EMR cluster-health JVM/JMX metrics IN-PLACE on a running
# EMR >= 7.1 cluster via the `emr-metrics` configuration classification (no new cluster).
#
# Idempotent: re-running applies the same OVERWRITE payload (bumps ConfigurationsVersion).
# Restarts NameNode/ResourceManager (MASTER) and DataNode/NodeManager (CORE) — brief.
#
# Usage: ./apply-jvm-metrics.sh <cluster-id> [region]
set -euo pipefail

CLUSTER_ID="${1:?usage: apply-jvm-metrics.sh <cluster-id> [region]}"
REGION="${2:-us-east-1}"

echo "[1/4] Discovering instance groups for ${CLUSTER_ID} in ${REGION}..."
MASTER_IG=$(aws emr describe-cluster --cluster-id "$CLUSTER_ID" --region "$REGION" \
  --query "Cluster.InstanceGroups[?InstanceGroupType=='MASTER'].Id | [0]" --output text)
CORE_IG=$(aws emr describe-cluster --cluster-id "$CLUSTER_ID" --region "$REGION" \
  --query "Cluster.InstanceGroups[?InstanceGroupType=='CORE'].Id | [0]" --output text)
[ "$MASTER_IG" = "None" ] && { echo "No MASTER instance group found"; exit 1; }
[ "$CORE_IG" = "None" ]   && { echo "No CORE instance group found";   exit 1; }
echo "      MASTER=${MASTER_IG}  CORE=${CORE_IG}"

PAYLOAD=$(mktemp)
cat > "$PAYLOAD" <<JSON
[
  { "InstanceGroupId": "${MASTER_IG}",
    "Configurations": [
      { "Classification": "emr-metrics", "Properties": {}, "Configurations": [
        { "Classification": "emr-hadoop-hdfs-namenode-metrics", "Properties": {
            "Hadoop:service=NameNode,name=JvmMetrics": "MemHeapUsedM,MemHeapMaxM,GcCount,GcTimeMillis",
            "otel.metric.export.interval": "60000" } },
        { "Classification": "emr-hadoop-yarn-resourcemanager-metrics", "Properties": {
            "Hadoop:service=ResourceManager,name=JvmMetrics": "MemHeapUsedM,MemHeapMaxM,GcCount,GcTimeMillis",
            "Hadoop:service=ResourceManager,name=ClusterMetrics": "NumActiveNMs,NumLostNMs,NumUnhealthyNMs,NumDecommissionedNMs",
            "otel.metric.export.interval": "60000" } }
      ] }
    ] },
  { "InstanceGroupId": "${CORE_IG}",
    "Configurations": [
      { "Classification": "emr-metrics", "Properties": {}, "Configurations": [
        { "Classification": "emr-hadoop-hdfs-datanode-metrics", "Properties": {
            "Hadoop:service=DataNode,name=JvmMetrics": "MemHeapUsedM,MemHeapMaxM,GcCount,GcTimeMillis",
            "Hadoop:service=DataNode,name=FSDatasetState": "NumFailedVolumes,Remaining,DfsUsed,Capacity",
            "otel.metric.export.interval": "60000" } },
        { "Classification": "emr-hadoop-yarn-nodemanager-metrics", "Properties": {
            "Hadoop:service=NodeManager,name=NodeManagerMetrics": "ContainersFailed,ContainersRunning,BadLocalDirs,ContainerCpuUtilization",
            "Hadoop:service=NodeManager,name=JvmMetrics": "MemHeapUsedM,MemHeapMaxM,GcCount,GcTimeMillis",
            "otel.metric.export.interval": "60000" } }
      ] }
    ] }
]
JSON

echo "[2/4] Applying emr-metrics reconfiguration (OVERWRITE)..."
aws emr modify-instance-groups --cluster-id "$CLUSTER_ID" \
  --instance-groups "file://${PAYLOAD}" --region "$REGION"

echo "[3/4] Polling until both instance groups apply config + return to RUNNING..."
for i in $(seq 1 30); do
  sleep 20
  OUT=$(aws emr describe-cluster --cluster-id "$CLUSTER_ID" --region "$REGION" \
    --query 'Cluster.InstanceGroups[].{S:Status.State,App:LastSuccessfullyAppliedConfigurationsVersion}' --output json)
  DONE=$(echo "$OUT" | jq '[.[] | select(.S=="RUNNING" and .App>=1)] | length')
  echo "      poll $i: $(echo "$OUT" | jq -c .)  (applied=$DONE/2)"
  [ "$DONE" = "2" ] && break
done

echo "[4/4] Done. JVM metrics will appear in CWAgent namespace within ~2 min."
echo "      Verify: aws cloudwatch list-metrics --namespace CWAgent --region ${REGION} \\"
echo "                --query 'Metrics[].Dimensions[?Name==\`service.name\`].Value' --output text | tr '\\t' '\\n' | sort -u"
rm -f "$PAYLOAD"
