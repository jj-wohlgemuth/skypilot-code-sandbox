#!/usr/bin/env bash
# Open VSCode connected to the VM, directly in ~/sky_workdir — no manual
# "Open Folder" navigation. Requires the Remote-SSH extension and a running
# cluster (SkyPilot maintains the SSH host alias).
# Usage: ./code.sh [cluster]   (default: joschkas-clowd)
set -euo pipefail

CLUSTER=${1:-joschkas-clowd}
# /home/ubuntu/sky_workdir on every cloud: the real workdir on AWS, a bind
# mount of /home/gcpuser/sky_workdir on GCP (keeps Claude history shared).
exec code --remote "ssh-remote+${CLUSTER}" /home/ubuntu/sky_workdir
