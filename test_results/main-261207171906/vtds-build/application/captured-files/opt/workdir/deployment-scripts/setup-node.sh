#! /usr/bin/bash
# SPDX-FileCopyrightText: (C) Copyright 2026 OpenCHAMI a Series of LF Projects, LLC
# SPDX-License-Identifier: MIT

# Phase 1: setup-node
#
# - Reset DNS to original settings (in case they have been changed)
# - Install required packages
# - Create the deployment user (check first, create if absent)
# - Add deployment user to sudoers with NOPASSWD (check first)
# - Turn on IP forwarding
# - Set up the virtual environment for 'host' mode if applicable
#
# Can be run stand-alone as the deployment user; uses sudo internally
# for all privileged operations.

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" > /dev/null && pwd )"
source "${SCRIPT_DIR}/prep_setup.sh"

function remove_virtual_network() {
    local net="${1}"; shift || { fail "no virtual network specified"; die; }

    # If the network is not defined at all, there is nothing to do,
    # just return success
    if ! sudo virsh net-list --all | grep -q "${net}"; then
        return 0
    fi

    # If the network is 'active' we will want to destroy it
    active="$(sudo virsh net-info "${net}" | grep "Active:" | sed -e 's/^Active: *//')"

    # if the network is persistent we will want to undefine it as well
    persist="$(sudo virsh net-info "${net}" | grep "Persistent:" | sed -e 's/^Persistent: *//')"

    # Clean up the network...
    if [[ "${active}" == "yes" ]]; then
        sudo virsh net-destroy "${net}"
    fi
    if [[ "${persist}" == "yes" ]]; then
       sudo virsh net-undefine "${net}"
    fi
}

# ── Reset DNS Settings and Clean Out /etc/hosts ────────────────────────
reset_dns
sudo sed -i /etc/hosts -e "/openchami.cluster/d"

# ── Install required packages ──────────────────────────────────────────
info "setup-node: installing required packages"

PRE_INSTALL_PACKAGES="\
        epel-release \
"
PACKAGES="\
        dnsmasq \
        podman \
        buildah \
        git \
        ansible-core \
        openssl \
        nfs-utils \
        s3cmd \
        make \
        rpmdevtools \
"
sudo dnf -y check-update || true
# shellcheck disable=SC2086
sudo dnf install -y ${PRE_INSTALL_PACKAGES}
# shellcheck disable=SC2086
sudo dnf -y install ${PACKAGES}

# ── Create the deployment user ─────────────────────────────
info "setup-node: checking/creating deployment user '${DEPLOY_USER}'"

if ! getent group "${DEPLOY_GROUP}" > /dev/null; then
    info "setup-node: creating primary group '${DEPLOY_GROUP}'"
    sudo groupadd "${DEPLOY_GROUP}"
else
    info "setup-node: primary group '${DEPLOY_GROUP}' already exists, skipping"
fi

if ! getent passwd "${DEPLOY_USER}" > /dev/null; then
    info "setup-node: creating user '${DEPLOY_USER}'"
    sudo useradd -g "${DEPLOY_GROUP}" "${DEPLOY_USER}"
else
    info "setup-node: user '${DEPLOY_USER}' already exists, skipping"
fi

# ── Grant passwordless sudo ────────────────────────────────
info "setup-node: checking/granting passwordless sudo for '${DEPLOY_USER}'"
SUDOERS_LINE="${DEPLOY_USER} ALL=(ALL) NOPASSWD: ALL"
if sudo grep -qF "${SUDOERS_LINE}" /etc/sudoers 2>/dev/null; then
    info "setup-node: passwordless sudo entry for '${DEPLOY_USER}' already present, skipping"
else
    sudo sed -i -e "/[[:space:]]*${DEPLOY_USER}/d" /etc/sudoers
    echo "${SUDOERS_LINE}" | sudo tee -a /etc/sudoers > /dev/null
    info "setup-node: passwordless sudo entry added for '${DEPLOY_USER}'"
fi

# ── Put cluster information in /etc/hosts ───────────────────
info "setup-node: put cluster information in /etc/hosts"

# Set up an /etc/hosts entry for the OpenCHAMI management head node so
# we can use it for certs and for reaching the services before any other
# DNS is set up.
info "setup-node: adding head node (${MANAGEMENT_HEADNODE_IP}) to /etc/hosts"
sudo sed -i /etc/hosts -e "/${MANAGEMENT_HEADNODE_FQDN}/d"
echo "${MANAGEMENT_HEADNODE_IP} ${MANAGEMENT_HEADNODE_FQDN}" | \
    sudo tee -a /etc/hosts > /dev/null

info "setup-node: turning on IPv4 forwarding"
# Turn on IPv4 forwarding on the management node to allow other nodes
# to reach OpenCHAMI services
sudo sysctl -w net.ipv4.ip_forward=1
info "setup-node: complete"