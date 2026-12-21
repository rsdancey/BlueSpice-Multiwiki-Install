#!/bin/bash

# Container entrypoint wrapper script management for BlueSpice MediaWiki
# NOTE: This file is sourced by other scripts; do not use set -euo pipefail here.

# Scripts installed to /opt/bluespice/scripts and bind-mounted read-only into
# the wiki containers as /scripts. start-web-wrapper.sh and start-task-wrapper.sh
# are the container entrypoints; patch-bluespice.sh is invoked by both to
# re-apply local fixes to /app, which the image resets on every container create.
WRAPPER_SCRIPTS=(
    start-web-wrapper.sh
    start-task-wrapper.sh
    patch-bluespice.sh
)

# Install the entrypoint wrapper scripts to /opt/bluespice/scripts.
# They act as the containers' entrypoint, so they must be present and current
# before any container starts — on fresh installs and on every upgrade, since
# an upgrade recreates the containers.
install_wrapper_scripts() {
    local src_dir="${SCRIPT_DIR}/scripts"
    local dest_dir="/opt/bluespice/scripts"
    local script

    for script in "${WRAPPER_SCRIPTS[@]}"; do
        if [[ ! -f "${src_dir}/${script}" ]]; then
            log_error "Wrapper script not found: ${src_dir}/${script}"
            return 1
        fi
    done

    if [[ ! -d "$dest_dir" ]]; then
        sudo mkdir -p "$dest_dir" 2>/dev/null || mkdir -p "$dest_dir"
    fi

    for script in "${WRAPPER_SCRIPTS[@]}"; do
        sudo cp "${src_dir}/${script}" "${dest_dir}/" 2>/dev/null \
            || cp "${src_dir}/${script}" "${dest_dir}/" || return 1
        sudo chmod 0755 "${dest_dir}/${script}" 2>/dev/null \
            || chmod 0755 "${dest_dir}/${script}" || return 1
    done

    log_info "Installed container wrapper scripts to ${dest_dir}"

    # The PHP-FPM pool config is bind-mounted over the image's own www.conf
    # (wiki-template/docker-compose.main.yml), so it must exist before wiki-web
    # starts. If it doesn't, Docker creates a directory at the source path and
    # the container fails to start; remove such an empty directory first.
    local fpm_src="${SCRIPT_DIR}/php-fpm/www.conf"
    local fpm_dest="/opt/bluespice/php-fpm/www.conf"
    if [[ ! -f "$fpm_src" ]]; then
        log_error "PHP-FPM pool config not found: ${fpm_src}"
        return 1
    fi
    if [[ -d "$fpm_dest" ]]; then
        sudo rmdir "$fpm_dest" 2>/dev/null || rmdir "$fpm_dest" || {
            log_error "${fpm_dest} is a non-empty directory; remove it and retry"
            return 1
        }
    fi
    sudo install -D -m 0644 "$fpm_src" "$fpm_dest" 2>/dev/null \
        || install -D -m 0644 "$fpm_src" "$fpm_dest" || return 1

    log_info "Installed PHP-FPM pool config to ${fpm_dest}"
}
