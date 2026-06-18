# EMR Cluster Health — CloudWatch Dashboard

A ready-to-share **Amazon CloudWatch dashboard** for monitoring the *health* of an **Amazon EMR on EC2** cluster (Hadoop · YARN · HDFS · JVM daemons · OS), plus a one-command enabler for JVM/JMX daemon metrics.

> **Design principle:** the metrics you *need* to judge cluster health — not every metric that exists.

The dashboard is **generic / shareable**: there is **no hardcoded cluster**. Open it and choose your cluster from the **`EMR ClusterId`** dropdown at the top — it is auto‑populated from the EMR clusters in the viewing account/Region.

---

## Table of contents
1. [How it looks](#how-it-looks)
2. [Architecture — three metric sources](#architecture--three-metric-sources)
3. [Prerequisites](#prerequisites)
4. [Quick start](#quick-start)
5. [Using the dashboard](#using-the-dashboard)
6. [Metric reference (every widget explained)](#metric-reference)
7. [Enabling JVM / JMX daemon metrics](#enabling-jvm--jmx-daemon-metrics)
8. [Cost](#cost)
9. [Limitations](#limitations)
10. [Rollback](#rollback)
11. [Files](#files)

---

## How it looks

Seven sections, top‑to‑bottom, highest‑signal first:

| Section | What it answers |
|---|---|
| 📊 **Health Snapshot** | At a glance — is the cluster alive, are jobs failing, are nodes/blocks healthy, is YARN under pressure? (KPI tiles + sparklines) |
| 🎛️ **Utilization** | HDFS fill and YARN memory headroom — the two limits that stall a cluster (gauges + trend) |
| 🧮 **YARN Jobs & Containers** | Application throughput and scheduling backlog |
| 💾 **HDFS Health** | Capacity, block integrity (data‑loss risk), and throughput |
| 🖧 **Node Fleet** | Are the expected nodes present and healthy? |
| 🧰 **OS Resources** | Per‑node CPU · memory · disk · network · swap |
| ☕ **JVM / Daemon Health** | Heap pressure, GC pauses, volume & container faults |

Visual conventions: **green** healthy · **orange** warning · **red** critical. Charts carry threshold bands (e.g. HDFS 80/90 %, disk 90 %) and dynamic `[${LAST}]` labels so the legend doubles as a live readout.

---

## Architecture — three metric sources

| Source | CloudWatch namespace | Granularity | Cost | Needs setup? |
|---|---|---|---|---|
| **Native EMR metrics** | `AWS/ElasticMapReduce` (dim `JobFlowId`) | 5 min (1 min with managed scaling) | **Free** | No — always on |
| **OS / system metrics** | `CWAgent` · `service.name=system` | 1 min | Custom‑metric pricing | Comes with the `AmazonCloudWatchAgent` EMR application (default on EMR 7.x) |
| **JVM / daemon metrics** | `CWAgent` · `service.name=hadoop-*` | 1 min | Custom‑metric pricing | Enable once with [`apply-jvm-metrics.sh`](apply-jvm-metrics.sh) (EMR ≥ 7.1, in place) |

The `CWAgent` metrics carry four dimensions — `cluster.id`, `instance.id`, `node.type` (MASTER/CORE/TASK), `service.name` — so per‑node and per‑daemon series are cleanly separable.

---

## Prerequisites

- **AWS CLI v2** configured with credentials that can call `cloudwatch:PutDashboard`, `cloudwatch:GetDashboard`, `elasticmapreduce:*` (for the JVM enabler), and read CloudWatch metrics.
- An **EMR on EC2** cluster. For JVM/JMX metrics:
  - **EMR ≥ 7.1** → enable **in place**, no new cluster ([`apply-jvm-metrics.sh`](apply-jvm-metrics.sh)).
  - **EMR 7.0** → same metrics, but the agent config must be applied via a bootstrap action at launch (new cluster).
  - **EMR 6.x** → the native ADOT JMX path does not exist; native + OS metrics still work.
- The **`AmazonCloudWatchAgent`** application on the cluster (added by default on EMR 7.x) for the `CWAgent` system + JVM metrics. Native `AWS/ElasticMapReduce` metrics need nothing.
- `jq` (only for the helper scripts / validation).

---

## Quick start

```bash
# 1) (optional) Enable JVM/JMX daemon metrics on a running cluster (EMR >= 7.1, in place).
#    Restarts NameNode/ResourceManager (MASTER) and DataNode/NodeManager (CORE) briefly.
./apply-jvm-metrics.sh <cluster-id> [region]

# 2) Create the dashboard — GENERIC (recommended for sharing; viewers pick their cluster).
./put-dashboard.sh

#    …or bake a specific cluster as the pre-selected default:
./put-dashboard.sh <cluster-id> [region] [dashboard-name]
```

Then open **CloudWatch → Dashboards → `EMR-Cluster-Health`** and pick your cluster.

---

## Using the dashboard

- **Select your cluster** — top‑left **`EMR ClusterId`** dropdown. It lists every EMR cluster that has published metrics in the current account/Region. Pick one and every widget retargets to it. (There is intentionally **no default** so the dashboard is safe to share.)
- **Time range** — top‑right range picker (default `-PT3H`). `periodOverride: auto` keeps each widget's period sensible as you zoom.
- **Reading a section** — KPI tiles show the current value + a sparkline trend; gauges show where you sit in the green/orange/red bands; charts annotate warning/critical thresholds and label each series with its latest value.
- **JVM section empty?** That cluster hasn't had JVM metrics enabled yet — run [`apply-jvm-metrics.sh`](apply-jvm-metrics.sh). The native + OS sections work regardless.

---

## Metric reference

Legend for "Bad when": the direction/threshold that indicates a problem.

### 📊 Health Snapshot (KPI tiles · native)

| Metric | Unit | Meaning | Bad when |
|---|---|---|---|
| `IsIdle` | 0/1 | 1 = no YARN jobs **and** no tasks running | Sustained `1` (≈30 min) → idle cluster burning money |
| `AppsRunning` | count | YARN applications currently running | Drops to 0 mid‑batch → silent stall |
| `AppsPending` | count | Apps accepted but waiting for resources | Sustained high → cluster undersized / scheduler stuck |
| `AppsFailed` | count | Failed YARN applications | Any increase → job failures, investigate |
| `CoreNodesRunning` | count | Core nodes active (hold HDFS data) | Below expected count → capacity / data‑risk |
| `MissingBlocks` | count | HDFS blocks with **zero** replicas | `> 0` → **data‑loss risk / safe mode** (emergency) |
| `MRUnhealthyNodes` | count | Nodes YARN marked UNHEALTHY (usually disk full) | `> 0` → YARN stops scheduling there |
| `ContainerPendingRatio` | ratio | `ContainerPending / ContainerAllocated` | `> 1` sustained → resource starvation |

### 🎛️ Utilization (gauges + trend · native)

| Metric | Unit | Meaning | Bad when |
|---|---|---|---|
| `HDFSUtilization` | % | HDFS capacity used (gauge: green<70, orange 70–90, red>90) | `> 80` warn, `> 90` critical (NameNode safe mode) |
| `YARNMemoryAvailablePercentage` | % | Cluster‑wide YARN memory still available (gauge: red<15, orange 15–30, green>30) | `< 15` → memory pressure (scale out); `> 75` → over‑provisioned |
| (trend) `HDFSUtilization` vs `YARNMemoryAvailablePercentage` | % | The two limits over time, with 80/90 % HDFS bands | see above |

### 🧮 YARN Jobs & Containers (native)

| Metric | Unit | Meaning | Bad when |
|---|---|---|---|
| `AppsRunning` / `AppsPending` / `AppsSubmitted` / `AppsCompleted` / `AppsFailed` / `AppsKilled` | count | YARN application lifecycle counters | rising `AppsFailed` / `AppsKilled`; sustained `AppsPending` |
| `ContainerAllocated` / `ContainerPending` / `ContainerReserved` | count | YARN container scheduling state | sustained `ContainerPending` / `ContainerReserved` |
| `ContainerPendingRatio` | ratio | pending ÷ allocated containers | `> 1` sustained → scheduling backlog |

### 💾 HDFS Health (native)

| Metric | Unit | Meaning | Bad when |
|---|---|---|---|
| `HDFSUtilization` | % | HDFS capacity used | `> 80/90` |
| `CapacityRemainingGB` | GB | Absolute HDFS free space | trending toward 0 |
| `MissingBlocks` | count | Blocks with zero replicas | `> 0` (data loss) |
| `CorruptBlocks` | count | Blocks detected corrupt | `> 0` |
| `UnderReplicatedBlocks` | count | Blocks below replication factor | sustained `> 0` (transient during node churn is normal) |
| `dfs.FSNamesystem.PendingReplicationBlocks` | count | Blocks queued for replication | sustained high → replication bottleneck |
| `HDFSBytesRead` / `HDFSBytesWritten` | bytes | HDFS throughput (MapReduce jobs only) | context |
| `S3BytesRead` / `S3BytesWritten` | bytes | S3 throughput (MapReduce jobs only) | sudden drop to 0 mid‑batch |
| `TotalLoad` | count | Concurrent data transfers across DataNodes | persistently high → I/O bottleneck |

### 🖧 Node Fleet (native)

| Metric | Unit | Meaning | Bad when |
|---|---|---|---|
| `CoreNodesRunning` / `CoreNodesPending` | count | Core nodes active / awaiting provision | running below expected; pending stuck |
| `MRTotalNodes` / `MRActiveNodes` | count | Nodes available to / running YARN work | total drops unexpectedly |
| `LiveDataNodes` | count | DataNodes receiving work | drops → HDFS availability risk |
| `MRUnhealthyNodes` | count | UNHEALTHY nodes (disk full) | `> 0` |
| `MRLostNodes` | count | LOST nodes (network partition / crash) | `> 0` |
| `MRDecommissionedNodes` | count | Decommissioned nodes | unexpected `> 0` (expected during scale‑down) |

### 🧰 OS Resources — per node (`CWAgent` · `service.name=system`)

One line per instance, labelled by `node.type`.

| Metric | Unit | Meaning | Bad when |
|---|---|---|---|
| `cpu_usage_active` | % | CPU busy | sustained near 100 |
| `mem_used_percent` | % | Memory used | sustained > ~90 |
| `disk_used_percent` | % | Local disk used (HDFS data dirs + scratch); 90 % band | `> 90` → nodes go UNHEALTHY, jobs fail "No space left" |
| `net_bytes_recv` / `net_bytes_sent` | bytes/min | Network throughput per interval | anomalous vs baseline |
| `swap_used_percent` | % | Swap used | sustained `> 0` → memory pressure |

### ☕ JVM / Daemon Health (`CWAgent` · `service.name=hadoop-*`)

NameNode + ResourceManager run on **MASTER**; DataNode + NodeManager on **CORE**.

| Metric | Unit | Meaning | Bad when |
|---|---|---|---|
| `JvmMetrics.MemHeapUsedM` / `MemHeapMaxM` | MB | Daemon JVM heap used vs max | `Used` approaching `Max` → heap pressure / OOM risk |
| `JvmMetrics.GcTimeMillis` | ms/min *(rate)* | Time the daemon spent in GC per minute | high (e.g. NameNode/RM > ~10 % of wall‑clock) → RPC timeouts, cluster‑wide stalls |
| `JvmMetrics.GcCount` | collections/min *(rate)* | GC collections per minute | spiking → memory churn |
| `FSDatasetState.NumFailedVolumes` | count (DataNode) | Failed local disk volumes | `> 0` → a data disk is failing |
| `FSDatasetState.DfsUsed` / `Remaining` / `Capacity` | GB (DataNode) | DataNode HDFS storage | `Remaining` toward 0 |
| `NodeManagerMetrics.ContainersFailed` | count | Containers that failed on the node | rising |
| `NodeManagerMetrics.ContainersRunning` | count | Containers currently running | context |
| `NodeManagerMetrics.BadLocalDirs` | count | Local dirs marked bad (disk issues) | `> 0` |
| `NodeManagerMetrics.ContainerCpuUtilization` | % | Container CPU utilization on the node | sustained near 100 |
| `ClusterMetrics.NumActiveNMs` | count (RM) | NodeManagers the RM sees as active | drops below expected |
| `ClusterMetrics.NumLostNMs` / `NumUnhealthyNMs` | count (RM) | NodeManagers lost / unhealthy | `> 0` |
| `ClusterMetrics.NumDecommissionedNMs` | count (RM) | NodeManagers decommissioned | unexpected `> 0` |

> **Note on GC & rates:** `GcTimeMillis` / `GcCount` are *cumulative* JMX counters. The dashboard shows them as **per‑minute rates** via `RATE(...)*60`, so a flat 0 means "no GC happening" (healthy idle), and spikes mean real GC pressure.

---

## Enabling JVM / JMX daemon metrics

On **EMR 7.x** the JVM pipeline is already wired: the **ADOT Java agent** is attached to NameNode/ResourceManager/DataNode/NodeManager, and the CloudWatch agent runs an OTLP receiver on `127.0.0.1:4317`. By default the per‑daemon JMX **mapping rules are empty**, so nothing is collected.

[`apply-jvm-metrics.sh`](apply-jvm-metrics.sh) supplies those mapping rules **in place** using the EMR **`emr-metrics`** configuration classification (via `aws emr modify-instance-groups`, EMR ≥ 7.1). It:
1. discovers the MASTER and CORE instance‑group IDs,
2. applies NameNode + ResourceManager JMX mappings to **MASTER** and DataNode + NodeManager mappings to **CORE**,
3. polls until both groups re‑apply config and the daemons are healthy.

The classification shape (per instance group):

```jsonc
{ "Classification": "emr-metrics", "Properties": {}, "Configurations": [
  { "Classification": "emr-hadoop-hdfs-namenode-metrics", "Properties": {
      "Hadoop:service=NameNode,name=JvmMetrics": "MemHeapUsedM,MemHeapMaxM,GcCount,GcTimeMillis",
      "otel.metric.export.interval": "60000" } },
  { "Classification": "emr-hadoop-yarn-resourcemanager-metrics", "Properties": {
      "Hadoop:service=ResourceManager,name=JvmMetrics": "MemHeapUsedM,MemHeapMaxM,GcCount,GcTimeMillis",
      "Hadoop:service=ResourceManager,name=ClusterMetrics": "NumActiveNMs,NumLostNMs,NumUnhealthyNMs,NumDecommissionedNMs",
      "otel.metric.export.interval": "60000" } }
] }
```

Resulting metrics land in `CWAgent` named **`<MBean>.<Attribute>`** (e.g. `JvmMetrics.MemHeapUsedM`, `FSDatasetState.NumFailedVolumes`, `ClusterMetrics.NumActiveNMs`) with dims `cluster.id` / `instance.id` / `node.type` / `service.name`.

---

## Cost

- **Native `AWS/ElasticMapReduce` metrics:** free.
- **`CWAgent` system + JVM metrics:** standard CloudWatch custom‑metric pricing (~US$0.30/metric/month). This dashboard's JVM set is ~28 metrics ≈ **$7–10/month** per cluster; OS metrics are billed similarly per node.
- **Dashboard:** the first 3 dashboards per account are free, then ~$3/dashboard/month.

---

## Limitations

- **No collapsible sections / tabs.** CloudWatch dashboards do not support collapsible groups, accordions, or tabs (there is no such property in the dashboard JSON). This dashboard uses clean section headers + a KPI snapshot instead. For a "tabs" feel, split into multiple linked dashboards (Overview + per‑domain) and navigate with markdown buttons.
- **Native I/O counters cover MapReduce only.** `HDFSBytesRead/Written` and `S3BytesRead/Written` aggregate MapReduce jobs; Spark/Hive direct I/O is not included (use Spark UI or JMX for those).
- **Gauge image rendering.** `get-metric-widget-image` renders `gauge` widgets as line+threshold charts; the **console** shows true semicircular gauges. (Dashboard JSON is valid either way.)

---

## Rollback

```bash
# Remove the dashboard
aws cloudwatch delete-dashboards --dashboard-names EMR-Cluster-Health --region us-east-1

# Disable JVM metrics (reset the agent to default system-only metrics) on a cluster:
#   re-apply an empty `emr-metrics` config per the EMR 7.1 ReleaseGuide, or terminate the cluster.
```

---

## Files

| File | Purpose |
|---|---|
| [`EMR-Cluster-Health-dashboard.json`](EMR-Cluster-Health-dashboard.json) | The dashboard definition — generic (placeholder cluster + `ClusterId` selector), 7 sections, 38 widgets. |
| [`apply-jvm-metrics.sh`](apply-jvm-metrics.sh) | Enable JVM/JMX daemon metrics in place on an EMR ≥ 7.1 cluster (auto‑discovers instance groups, applies, polls health). |
| [`put-dashboard.sh`](put-dashboard.sh) | Create/update the dashboard — generic by default, or bake a specific cluster as default. |
| `README.md` | This document. |

---

*Built and validated on EMR 7.13.0 (us-east-1). The `EMR ClusterId` selector makes it portable to any account, Region, and cluster.*

---

## Example result

A live `EMR-Cluster-Health` dashboard:

![EMR Cluster Health dashboard — example](https://pcmyp.oss-cn-beijing.aliyuncs.com/markdown/emr-cloudwatch-agent.jpg)
