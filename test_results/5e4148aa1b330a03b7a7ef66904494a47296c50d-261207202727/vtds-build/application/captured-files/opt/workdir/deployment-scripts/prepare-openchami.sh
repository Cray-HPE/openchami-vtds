#! /usr/bin/bash
# SPDX-FileCopyrightText: (C) Copyright 2026 OpenCHAMI a Series of LF Projects, LLC
# SPDX-License-Identifier: MIT

# Phase 3: prepare-openchami
#
# - Remove any existing 'ochami' package installation
# - Install 'ochami' (download RPM or build from source)
# - Remove any existing 'openchami' package installation
# - Remove any existing 'openchami-release' git repo
# - Set up new OpenCHAMI Release repo, check out specified version, build RPM
#
# Run as the deployment user; uses sudo for privileged operations.

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" > /dev/null && pwd )"
source "${SCRIPT_DIR}/prep_setup.sh"

# ── Remove any existing ochami installation ───────────────────────────
info "prepare-openchami: removing any existing 'ochami' installation"
sudo dnf remove -y --noautoremove ochami || true

# ── Install ochami ─────────────────────────────────────────────────────
info "prepare-openchami: installing 'ochami'"
OCHAMI_VERSION="latest"
info "prepare-openchami: downloading ochami RPM version '${OCHAMI_VERSION}'"
LATEST_RELEASE_URL="$(curl -s \
    "https://api.github.com/repos/OpenCHAMI/ochami/releases/${OCHAMI_VERSION}" | \
    jq -r ".assets[] | select(.name | endswith(\"$(derive_architecture).rpm\")) | .browser_download_url")"
curl -fsSL "${LATEST_RELEASE_URL}" -o ochami.rpm
info "prepare-openchami: installing ochami RPM"
sudo dnf install -y ./ochami.rpm

# ── Remove any existing openchami installation ────────────────────────
info "prepare-openchami: removing any existing 'openchami' package"
sudo dnf remove -y --noautoremove openchami || true

# ── Remove any existing openchami-release git repo ────────────────────
info "prepare-openchami: removing old openchami-release repo (if any)"
sudo rm -rf "${DEPLOY_DIR}/openchami_release"

# ── Clone and build the openchami release RPM ─────────────────────────
OPENCHAMI_URL="https://github.com/OpenCHAMI/release.git"
RELEASE_VERSION="5e4148aa1b330a03b7a7ef66904494a47296c50d"
info "prepare-openchami: cloning openchami-release: ${OPENCHAMI_URL}"
git clone "${OPENCHAMI_URL}" "${DEPLOY_DIR}/openchami_release"
cd "${DEPLOY_DIR}/openchami_release" || {
    fail "failed to clone openchami release"
    exit 1
}
info "prepare-openchami: checking out version '${RELEASE_VERSION}'"
git checkout "${RELEASE_VERSION}"
info "prepare-openchami: building OpenCHAMI Release RPM"
make

info "prepare-openchami: complete (RPM built in ${DEPLOY_DIR}/openchami_release)"