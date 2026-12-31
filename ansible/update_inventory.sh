#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="${SCRIPT_DIR}/../terraform_yc"

CP_IP=$(terraform -chdir="${TF_DIR}" output -raw cp_external_ip)
WORKER_IP=$(terraform -chdir="${TF_DIR}" output -raw worker_external_ip)

cat > "${SCRIPT_DIR}/inventory.ini" <<EOF
[control_plane]
cp-vm ansible_host=${CP_IP} ansible_user=debian

[workers]
worker-vm ansible_host=${WORKER_IP} ansible_user=debian

[k8s_cluster:children]
control_plane
workers
EOF

echo "inventory.ini updated: cp=${CP_IP}, worker=${WORKER_IP}"
