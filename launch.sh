#!/usr/bin/env bash
# Launch the VM with a hardware profile. Cloud defaults to GCP; CLOUD=aws for AWS.
#
# GCP (default, project from `gcloud config`):
#   ./launch.sh claude   16 vCPU/32 GB box for Claude Code             (c2d-highcpu-16, ~$0.60/h)
#   ./launch.sh data     many CPUs + high network for data engineering (n2-standard-16, ~$0.78/h)
#   ./launch.sh l4       L4 + 32 vCPU/128 GB for bigger GPU jobs       (g2-standard-32, ~$1.73/h)
#   ./launch.sh l4-train L4 + 16 vCPU/64 GB + 700 GB disk, training (g2-standard-16, ~$1.25/h)
#   ./launch.sh a100     A100 40 GB, 12 vCPU/85 GB                     (a2-highgpu-1g,  ~$3.67/h)
#
# AWS (CLOUD=aws ./launch.sh ...):
#   claude   Mac-class box for Claude Code (~M4 Pro)       (c8i.4xlarge, 16 vCPU/32 GB, ~$0.75/h)
#   data     many CPUs + high network for data engineering (ordered list in resources-aws.yaml)
#   a10      A10G for whisper/parakeet etc.                (g5.xlarge,   ~$1.01/h)
#   l4       L4 + 32 vCPU/128 GB for bigger GPU jobs       (g6.8xlarge,  ~$2.01/h)
#   l40s     L40S 48 GB VRAM, 8 vCPU/64 GB                 (g6e.2xlarge, ~$2.24/h)
#
# Extra args are passed through to `sky launch` (e.g. -y, --use-spot).
# Cluster name defaults to joschkas-clowd; override with CLUSTER=<name>.
#
# NOTE: switching profile or cloud means switching hardware — `sky down $CLUSTER`
# first (or launch under a different CLUSTER name). All state that matters lives
# in R2 (~/.claude, /bucket_data); ~/sky_workdir is ephemeral anyway.
set -euo pipefail
cd "$(dirname "$0")"

PROFILE=${1:-}
[ $# -gt 0 ] && shift
CLUSTER=${CLUSTER:-joschkas-clowd}
CLOUD=${CLOUD:-gcp}

usage() { echo "usage: [CLOUD=gcp|aws] $0 {claude|data|l4|l4-train|a100 (gcp) | claude|data|a10|l4|l40s (aws)} [extra sky launch args]" >&2; exit 1; }

case "$CLOUD/$PROFILE" in
  gcp/claude) OVERRIDES=(--instance-type c2d-highcpu-16) ;;  # not c4: Hyperdisk-only, see resources-gcp.yaml
  gcp/data)   OVERRIDES=() ;;  # uses the ordered list in resources-gcp.yaml
  gcp/l4)     OVERRIDES=(--instance-type g2-standard-32 --gpus L4:1) ;;
  # Training: 8 dataloader workers mixing on the CPU, so 16 vCPU
  # (not g2-standard-12) and a 700 GB disk for the datasets (the default 256 GB
  # overflows). If CPU-bound (GPU util well below 80%), use l4 instead.
  gcp/l4-train) OVERRIDES=(--instance-type g2-standard-16 --gpus L4:1 --disk-size 700) ;;
  gcp/a100)   OVERRIDES=(--instance-type a2-highgpu-1g --gpus A100:1) ;;
  aws/claude) OVERRIDES=(--instance-type c8i.4xlarge) ;;
  aws/data)   OVERRIDES=() ;;  # uses the ordered list in resources-aws.yaml
  # NOTE: no custom --image-id here. SkyPilot's default AWS GPU image is
  # Ubuntu-based with NVIDIA drivers; the once-suggested DLAMI
  # ami-0f4d5ef8f66860703 is Amazon Linux 2023, which breaks the apt-based
  # setup script in run.yaml (no claude, no ~/.claude, nothing).
  # No --infra here, on purpose (either cloud): it would override the
  # per-region entries in the `ordered` list and re-open every region. The
  # allowlist there is what lets a GPU launch fail over when a type is
  # capacity-constrained (g6.8xlarge regularly is in us-east-1). /bucket_data
  # is R2 and region-agnostic, but S3 reads from another region are
  # cross-region egress and are billed as such.
  aws/a10)    OVERRIDES=(--instance-type g5.xlarge --gpus A10G:1) ;;
  aws/l4)     OVERRIDES=(--instance-type g6.8xlarge --gpus L4:1) ;;
  aws/l40s)   OVERRIDES=(--instance-type g6e.2xlarge --gpus L40S:1) ;;
  gcp/a10|gcp/l40s) echo "$PROFILE is AWS-only; use CLOUD=aws or the l4/a100 profile" >&2; exit 1 ;;
  *) usage ;;
esac

# The GCP project has no public IPs: without the IAP/internal-IP client config,
# provisioning fails or the VM is unreachable.
if [ "$CLOUD" = gcp ] && ! grep -qs 'start-iap-tunnel' ~/.sky/config.yaml; then
  echo "~/.sky/config.yaml lacks the GCP IAP config; fill in sky-config-gcp.yaml and install it there (see README), then: sky api stop && sky api start" >&2
  exit 1
fi

# SkyPilot has no include mechanism, so stitch the cloud's resources block onto
# the shared task. Relative paths in the task (workdir, .env) resolve against
# the cwd, which is the repo root, not the temp file's location.
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
TASK="$TMP/joschkas-clowd.yaml"
cat "src/resources-$CLOUD.yaml" src/run.yaml > "$TASK"

# ${arr[@]+...} guard: bash 3.2 (macOS default) errors on empty-array
# expansion under `set -u`, which hits the `data` profile (no overrides).
sky launch -c "$CLUSTER" "$TASK" ${OVERRIDES[@]+"${OVERRIDES[@]}"} "$@"
