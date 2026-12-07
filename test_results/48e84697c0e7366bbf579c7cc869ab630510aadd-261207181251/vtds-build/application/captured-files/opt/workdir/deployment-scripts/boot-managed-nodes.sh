#! /usr/bin/bash
# SPDX-FileCopyrightText: (C) Copyright 2026 OpenCHAMI a Series of LF Projects, LLC
# SPDX-License-Identifier: MIT

# Phase 8: boot-managed-nodes
#
# - On cluster systems, switch DNS to the coresmd-coredns server
# - Set up boot service configuration for the nodes
# - Set up cloud-init metadata for nodes
# - Boot managed nodes (host mode: create VMs; cluster mode: power cycle)
# - Try to SSH to the nodes as a sanity check
#
# Run as the deployment user; uses sudo for privileged operations.

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" > /dev/null && pwd )"
source "${SCRIPT_DIR}/prep_setup.sh"
source "/etc/profile.d/build-image.sh"

IMAGE_BUILDERS=(
    "/opt/workdir/images/rocky-base-9.yaml"
    "/opt/workdir/images/compute-base-rocky9.yaml"
    "/opt/workdir/images/compute-debug-9.yaml"
)

WORK_DIRS=(
    "${DEPLOY_DIR}/boot"
    "${DEPLOY_DIR}/boot-metadata"
)

OCHAMI_PATH="$(command -v ochami)" || true
[ -n "${OCHAMI_PATH}" ] || { fail "'ochami' not installed"; exit 1; }


function configure_cloud_init_metadata() {
    base_url="http://${MANAGEMENT_HEADNODE_IP}:8081/metadata-service"
    if [[ ! -f ~/.ssh/id_rsa.pub ]]; then
        ssh-keygen -t rsa -q -f ~/.ssh/id_rsa -N ""
    fi
    sudo mkdir -p "${DEPLOY_DIR}/boot-metadata"
    cat <<EOF | sudo tee "${DEPLOY_DIR}/boot-metadata/md-defaults.yaml" > /dev/null
---
base_url: "${base_url}"
cluster_name: "${CLUSTER_NAME}"
nid_length: 3
public_keys:
  - "$(cat ~/.ssh/id_rsa.pub)"
short_name: "nid-"
EOF
    ochami metadata defaults add \
           -d "$(yaml_to_json < "${DEPLOY_DIR}/boot-metadata/md-defaults.yaml")"

    for group in $(node_groups); do
        cat <<EOF | sudo tee "${DEPLOY_DIR}/boot-metadata/md-group-${group}.yaml" > /dev/null
- name: "${group}"
  description: "${group} nodes"
  template: |
    ## template: jinja
    #cloud-config
    merge_how:
    - name: list
      settings: [append]
    - name: dict
      settings: [no_replace, recurse_list]
    users:
      - name: testuser
        ssh_authorized_keys: {{ ds.meta_data.instance_data.v1.public_keys }}
      - name: root
        ssh_authorized_keys: {{ ds.meta_data.instance_data.v1.public_keys }}
    disable_root: false
EOF
    ochami metadata group add \
           -d "$(yaml_to_json < "${DEPLOY_DIR}/boot-metadata/md-group-${group}.yaml")"
done
    ochami metadata instance add \
           -d '{"instance_id": "x2000c0s0b0n0", "local_hostname": "compute-001" }'
    
    ochami metadata instance add \
           -d '{"instance_id": "x2000c0s0b0n1", "local_hostname": "compute-002" }'
    
    ochami metadata instance add \
           -d '{"instance_id": "x2000c0s0b0n2", "local_hostname": "compute-003" }'
    
    ochami metadata instance add \
           -d '{"instance_id": "x2000c0s0b0n3", "local_hostname": "compute-004" }'
    
}

function wait_for_host_script() {
    # Try to retrieve the boot script for the specified host. We do this
    # by asking the boot service (BSS or boot-service) for the boot script
    # using Curl. To be permitted to do this we need to use the
    # "X-FORWARDED-FOR: <IP>" header with Curl to masquerade as the node
    # we are checking on. If it works, we are good to go, if not we sleep
    # 5 seconds and retry. Time out after 15 minutes (or the optionally
    # provided number of attempts) and fail.
    local host_id="${1}"; shift || { fail "no target host id provided"; die; }
    local host_ip="${1}"; shift || { fail "no target host ip provided"; die; }
    local attempts="${1:-180}"
    
    for ((i = 0; i < attempts; i++)); do
        # Learn the URI that coresmd-coredns is going to hand out for
        # obtaining the boot script and use that here.  This ensures
        # we are using the same URI that coresmd-coredns is using, so
        # it should match what the boot sequence sees.
        boot_uri="$( \
          yaml_to_json < /etc/openchami/configs/coredhcp.yaml | \
          jq -r '.server4.plugins | .[] | select(has("coresmd")).coresmd' | \
          grep 'ipxe_uri=' | \
          sed -e 's/^[^=]*= *//' \
        )"
        if curl -s "${boot_uri}?host=${host_id}" \
                -H "X-FORWARDED-FOR: ${host_ip}" \
                -o /dev/null; then
            info "waited $((i * 5)) seconds for '${host_id}' boot script"
            return 0
        fi
        sleep 5
    done
    # We timed out waiting for the script to be ready...
    fail "timed out waiting for '${host_id}' boot script to be ready"
    return 1
}

function ssh_to_compute_node() {
    local hostname="${1}"; shift || { fail "no hostname specified"; die; }
    local user="${1}"; shift || { fail "no deployment username provided"; die; }
    local cmd="${1}"; shift || cmd="true"
    local retries="${1}"; shift || retries=60
    local check="-o StrictHostKeyChecking=no"
    local file="-o UserKnownHostsFile=/dev/null"
    local time="-o ConnectTimeout=10"
    local where="root@${hostname}"
    info "attempting SSH to ${hostname} as ${user}"
    for ((retry=0; retry < retries; ++retry)); do
        if sudo su - "${user}" -c \
                "ssh ${check} ${file} ${time} ${where} '${cmd}'"; then
            info "SSH to ${hostname} succeeded"
            return 0
        fi
        (( retry < retries-1 )) && sleep 10
    done
    info "failed to SSH to ${hostname} after ${retries} attempts"
    return 1
}

# Reset a compute node either using RedFish on a BMC, if we are
# deploying in 'cluster' mode, or using 'virsh destroy' and 'virsh
# start' if we are deploying in host mode.
function restart_compute_node() {
    local node_name="${1}"; shift || { fail "no node given for reset"; die; }
    local bmc_name="${1}"; shift || { fail "no BMC given for reset"; die; }
    info "boot-managed-nodes: power-cycling '${node_name}[BMC=${bmc_name}]'"
    power-off-node "${node_name}" "${bmc_name}" || true
    power-on-node "${node_name}" "${bmc_name}"
}

# (Re-)create a host mode compute node (VM on the management node) if
# we are deploying in 'host' mode. Restart the node (which already exists
# outside of the deployment process) if we are deploying in cluster mode.
function create_compute_node() {
    local node_name="${1}"; shift || { fail "no node given for reset"; die; }
    local bmc_name="${1}"; shift || { fail "no BMC given for reset"; die; } 
    local interfaces=("$@")
    # Restart the node whether we are in host mode and
    # have just created it or we are in cluster mode and
    # came here to restart it. This avoids some VM
    # instability that can crop up just after virt-install.
    restart_compute_node "${node_name}" "${bmc_name}"
}

# ── Get OCHAMI Token ─────────────────────────────────────────────
info "boot-managed-nodes: waiting for an ochami access token"
for ((i = 0; i < 10; i++ )); do
    get-ochami-token || DEMO_ACCESS_TOKEN=""
    [ -n "${DEMO_ACCESS_TOKEN}" ] && break
    sleep 10
done
[ -n "${DEMO_ACCESS_TOKEN}" ] || \
    { fail "cannot obtain ochami access token"; exit 1; }

# ── Create work directories ───────────────────────────────────────────
for dir in "${WORK_DIRS[@]}"; do
    info "boot-managed-nodes: preparing work directory ${dir}"
    [ -d "${dir}" ] && sudo rm -rf "${dir}"
    sudo mkdir -p "${dir}"
done
# ── Switch DNS to coresmd-coredns (cluster mode only) ─────────────────
info "boot-managed-nodes: verifying coresmd-coredns is active"
systemctl is-active --quiet coresmd-coredns.service || \
    { fail "coresmd-coredns is not active -- investigate and retry"; exit 1; }
info "boot-managed-nodes: switching DNS to cluster internal nameserver"
switch_dns "${MANAGEMENT_HEADNODE_IP}" "${CLUSTER_DOMAIN}"

# ── Generate boot configuration ───────────────────────────────────────
info "boot-managed-nodes: generating boot configuration"
cd "${DEPLOY_DIR}/boot" || {
    fail "failed to enter the boot scripts directory"
    exit 1
}
for builder in "${IMAGE_BUILDERS[@]}"; do
    BOOT_CONFIG_FILE="${DEPLOY_DIR}/boot/$(basename "${builder}" .yaml).json"
    S3_PREFIX="$(yaml_to_json < "${builder}" | \
        jq -r '.options.s3_prefix' | sed -e 's:/[[:blank:]]*$::')"
    [[ "${S3_PREFIX}" != "null" ]] || continue
    # Notice that '$(managed_macs)' is not quoted here. That is
    # because we are expanding a list of MAC addresses, and want each
    # one to be a separate argument.
    #
    # shellcheck disable=SC2046
    generate-boot-config-json \
        "${S3_PREFIX}" \
        "${MANAGEMENT_HEADNODE_IP}" \
        $(managed_macs) | \
        sudo tee "${BOOT_CONFIG_FILE}" > /dev/null
done

# ── Install boot configuration ────────────────────────────────────────
ACTIVE_BOOT_CONFIG="$(basename \
    "compute-base-rocky9.yaml" \
    .yaml).json"

info "boot-managed-nodes: installing boot configuration '${ACTIVE_BOOT_CONFIG}'"
sudo "${OCHAMI_PATH}" config --system cluster set demo cluster.boot-service.uri /boot-service
ochami boot config add -d @"${DEPLOY_DIR}/boot/${ACTIVE_BOOT_CONFIG}"

# ── Set up cloud-init metadata ────────────────────────────────────────
info "boot-managed-nodes: configuring cloud-init metadata"
configure_cloud_init_metadata

# ── Clear Residual Managed Node cloud-init state ──────────────────────
#
# In cluster mode, if we are returning to a cluster that has already
# been deployed and has existing nodes in it, the managed nodes will
# have undesired residual configured state on them from when
# cloud-init was most recently run. So, if there are reachable managed
# nodes, clear away the cloud-init state on each one.
# Check reachability and clear cloud-init as needed
host="$(printf "nid-%3.3d" 1)"
# Wait for DNS to catch up if needed
retries=10
info "boot-managed-nodes: waiting for '${host}' to show up in DNS"
while ! host "${host}" | grep -q "has address"; do
    [[ "$((retries--))" -gt 0 ]] || {
        fail "timed out waiting for '${host}' in DNS"
        exit 1
    }
    sleep 10
done
if ssh_to_compute_node "${host}" "${DEPLOY_USER}" "true" "1"; then
    info "clearing cloud-init on '${host}' to prepare for fresh boot"
    ssh_to_compute_node "${host}" "${DEPLOY_USER}" \
                        "cloud-init clean --logs" "1"
fi

# Check reachability and clear cloud-init as needed
host="$(printf "nid-%3.3d" 2)"
# Wait for DNS to catch up if needed
retries=10
info "boot-managed-nodes: waiting for '${host}' to show up in DNS"
while ! host "${host}" | grep -q "has address"; do
    [[ "$((retries--))" -gt 0 ]] || {
        fail "timed out waiting for '${host}' in DNS"
        exit 1
    }
    sleep 10
done
if ssh_to_compute_node "${host}" "${DEPLOY_USER}" "true" "1"; then
    info "clearing cloud-init on '${host}' to prepare for fresh boot"
    ssh_to_compute_node "${host}" "${DEPLOY_USER}" \
                        "cloud-init clean --logs" "1"
fi

# Check reachability and clear cloud-init as needed
host="$(printf "nid-%3.3d" 3)"
# Wait for DNS to catch up if needed
retries=10
info "boot-managed-nodes: waiting for '${host}' to show up in DNS"
while ! host "${host}" | grep -q "has address"; do
    [[ "$((retries--))" -gt 0 ]] || {
        fail "timed out waiting for '${host}' in DNS"
        exit 1
    }
    sleep 10
done
if ssh_to_compute_node "${host}" "${DEPLOY_USER}" "true" "1"; then
    info "clearing cloud-init on '${host}' to prepare for fresh boot"
    ssh_to_compute_node "${host}" "${DEPLOY_USER}" \
                        "cloud-init clean --logs" "1"
fi

# Check reachability and clear cloud-init as needed
host="$(printf "nid-%3.3d" 4)"
# Wait for DNS to catch up if needed
retries=10
info "boot-managed-nodes: waiting for '${host}' to show up in DNS"
while ! host "${host}" | grep -q "has address"; do
    [[ "$((retries--))" -gt 0 ]] || {
        fail "timed out waiting for '${host}' in DNS"
        exit 1
    }
    sleep 10
done
if ssh_to_compute_node "${host}" "${DEPLOY_USER}" "true" "1"; then
    info "clearing cloud-init on '${host}' to prepare for fresh boot"
    ssh_to_compute_node "${host}" "${DEPLOY_USER}" \
                        "cloud-init clean --logs" "1"
fi


# ── Create managed nodes as needed ─────────────────────────────────────
#
# This could be done in-line with booting the nodes, which would
# simplify the retry logic in the case where a boot fails the first
# time. By doing it here, though, we give the nodes, especially when
# there is more than one node in the cluster) more parallel time to
# boot meaning the check for whether they booted runs faster in the
# non-retry case.
# Collect the network interface information for the node
interfaces=(
    "network=compnet,model=virtio,mac=52:54:00:8e:53:ce"
    "network=bladenet,model=virtio,mac=52:54:00:36:f2:87"
)
create_compute_node "x2000c0s0b0n0" "x2000c0s0b0" "${interfaces[@]}"
# Collect the network interface information for the node
interfaces=(
    "network=compnet,model=virtio,mac=52:54:00:e8:e4:f0"
    "network=bladenet,model=virtio,mac=52:54:00:bf:c7:75"
)
create_compute_node "x2000c0s0b0n1" "x2000c0s0b0" "${interfaces[@]}"
# Collect the network interface information for the node
interfaces=(
    "network=compnet,model=virtio,mac=52:54:00:8e:51:67"
    "network=bladenet,model=virtio,mac=52:54:00:6b:b7:91"
)
create_compute_node "x2000c0s0b0n2" "x2000c0s0b0" "${interfaces[@]}"
# Collect the network interface information for the node
interfaces=(
    "network=compnet,model=virtio,mac=52:54:00:97:85:fa"
    "network=bladenet,model=virtio,mac=52:54:00:ec:7b:28"
)
create_compute_node "x2000c0s0b0n3" "x2000c0s0b0" "${interfaces[@]}"


# ── Boot managed nodes and verify SSH connectivity ─────────────────────
  
wait_for_host_script "x2000c0s0b0n0" "10.2.1.32"
ssh_to_compute_node "$(printf "nid-%3.3d" 1)" "${DEPLOY_USER}"
  
wait_for_host_script "x2000c0s0b0n1" "10.2.1.33"
ssh_to_compute_node "$(printf "nid-%3.3d" 2)" "${DEPLOY_USER}"
  
wait_for_host_script "x2000c0s0b0n2" "10.2.1.34"
ssh_to_compute_node "$(printf "nid-%3.3d" 3)" "${DEPLOY_USER}"
  
wait_for_host_script "x2000c0s0b0n3" "10.2.1.35"
ssh_to_compute_node "$(printf "nid-%3.3d" 4)" "${DEPLOY_USER}"