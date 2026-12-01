#!/bin/bash
# kube_uncordon.sh — undo the cordon on_shutdown.sh applied
#
# on_shutdown.sh cordons the node and records that it did. Cordons live in the
# API, so without this the node would stay unschedulable after every reboot.
# A node an operator cordoned carries no marker and is left alone.
set -euo pipefail

source /usr/libexec/kuberblue/variables.sh
source /usr/libexec/kuberblue/kube_setup/kube_state.sh

MARKER="cordoned-by-shutdown"

if ! kuberblue_state_check "${MARKER}"; then
    exit 0
fi

# Same lookup as on_shutdown.sh: whatever could cordon can uncordon.
if [[ -f "/etc/kubernetes/admin.conf" ]]; then
    export KUBECONFIG="/etc/kubernetes/admin.conf"
elif [[ -f "/var/home/kuberblue/.kube/config" ]]; then
    export KUBECONFIG="/var/home/kuberblue/.kube/config"
else
    echo "ERROR: no kubeconfig found, cannot uncordon" >&2
    exit 1
fi

# The API server may still be starting. The marker goes away only once the
# node is schedulable again, so a failure here is retried on the next boot.
NODE_NAME="$(hostname)"
for (( attempt = 1; attempt <= 30; attempt++ )); do
    if kubectl --request-timeout=10s uncordon "${NODE_NAME}"; then
        kuberblue_state_clear "${MARKER}"
        echo "Uncordoned ${NODE_NAME}."
        exit 0
    fi
    sleep 10
done

echo "ERROR: could not uncordon ${NODE_NAME}. Run: kubectl uncordon ${NODE_NAME}" >&2
exit 1
