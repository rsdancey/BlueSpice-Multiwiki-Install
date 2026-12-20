#!/bin/bash

# Configuration management for BlueSpice MediaWiki deployment
# Centralized configuration validation and management

set -euo pipefail

# Source validation library
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/lib/validation.sh"
# Source self-signed certificate helpers (is_nonpublic_domain, generate_self_signed_cert)
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/lib/ssl-cert.sh"

# Define required configuration variables
declare -A REQUIRED_CONFIG=(
    ["WIKI_NAME"]="Wiki instance name (alphanumeric, dots, dashes, underscores)"
    ["WIKI_DOMAIN"]="Wiki domain name (e.g., wiki.example.com)"
    ["WIKI_LANG"]="Wiki language code (en, de, fr, es, it, pt, nl, pl, ru, ja, zh)"
    ["SMTP_HOST"]="SMTP server hostname"
    ["SMTP_PORT"]="SMTP server port number"
    ["SMTP_USER"]="SMTP username"
    ["SMTP_PASS"]="SMTP password"
)

# Define optional configuration with defaults
declare -A DEFAULT_CONFIG=(
    ["WIKI_LANG"]="en"
    ["SMTP_PORT"]="587"
    ["SSL_ENABLED"]="false"
    ["SSL_PROVIDER"]="letsencrypt"
    ["SKIP_DIRECTORY_SETUP"]="false"
)

# Validate all required configuration
validate_configuration() {
    local missing=()
    local invalid=()
    
    echo "🔍 Validating configuration..."
    
    # Check required variables
    for var in "${!REQUIRED_CONFIG[@]}"; do
        if [[ -z "${!var:-}" ]]; then
            missing+=("$var: ${REQUIRED_CONFIG[$var]}")
        else
            # Validate specific formats
            case "$var" in
                "WIKI_NAME")
                    if ! validate_wiki_name "${!var}"; then
                        invalid+=("$var")
                    fi
                    ;;
                "WIKI_DOMAIN")
                    if ! validate_domain "${!var}"; then
                        invalid+=("$var")
                    fi
                    ;;
                "WIKI_LANG")
                    if ! validate_language_code "${!var}"; then
                        invalid+=("$var")
                    fi
                    ;;
                "SMTP_HOST")
                    if ! validate_smtp_host "${!var}"; then
                        invalid+=("$var")
                    fi
                    ;;
                "SMTP_PORT")
                    if ! validate_port "${!var}" "SMTP port"; then
                        invalid+=("$var")
                    fi
                    ;;
                "SMTP_USER")
                    if ! validate_email "${!var}"; then
                        invalid+=("$var")
                    fi
                    ;;
                "SMTP_PASS")
                    if ! validate_smtp_pass "${!var}"; then
                        invalid+=("$var")
                    fi
                    ;;
            esac
        fi
    done
    
    # Report missing configuration
    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "❌ Missing required configuration:" >&2
        printf "   %s\n" "${missing[@]}" >&2
        return 1
    fi
    
    # Report invalid configuration
    if [[ ${#invalid[@]} -gt 0 ]]; then
        echo "❌ Invalid configuration detected for: ${invalid[*]}" >&2
        return 1
    fi
    
    echo "✅ Configuration validation passed"
    return 0
}

# Apply default values for optional configuration
apply_defaults() {
    echo "⚙️ Applying default configuration values..."
    
    for var in "${!DEFAULT_CONFIG[@]}"; do
        if [[ -z "${!var:-}" ]]; then
            declare -g "$var"="${DEFAULT_CONFIG[$var]}"
            echo "  • Set $var = ${DEFAULT_CONFIG[$var]} (default)"
        fi
    done
}

# Display configuration summary
show_configuration_summary() {
    echo ""
    echo "📋 Configuration Summary:"
    echo "======================================="
    echo "  Wiki Name: $WIKI_NAME"
    echo "  Domain: $WIKI_DOMAIN" 
    echo "  Language: $WIKI_LANG"
    echo "  SSL Enabled: $SSL_ENABLED"
    echo "  Certificate: $SSL_PROVIDER"
    echo ""
    echo "  SMTP Host: $SMTP_HOST"
    echo "  SMTP Port: $SMTP_PORT"
    echo "  SMTP User: $SMTP_USER"
    echo "  SMTP Password: [CONFIGURED]"
    echo "  GTag Analytics ID: ${GTAG_ANALYTICS_ID:-[NOT SET]}"
    
    if [[ "${SETUP_MODE:-}" == "restore" ]]; then
        echo "  Backup File: ${BACKUP_FILE:-[NOT SET]}"
    elif [[ "${SETUP_MODE:-}" == "restore_with_images" ]]; then
        echo "  Backup File: ${BACKUP_FILE:-[NOT SET]}"
        echo "  Images File: ${IMAGES_FILE:-[NOT SET]}"
    fi
    echo "======================================="
    echo ""
}

# Prompt for confirmation
confirm_configuration() {
    show_configuration_summary
    
    printf "Proceed with this configuration? [y/N]: "
    read -r confirm
    
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        echo "ℹ️ Setup cancelled by user."
        return 1
    fi
    
    return 0
}

# Save configuration to environment file
save_configuration() {
    local wiki_dir="$1"
    local env_file="$wiki_dir/.env"
    
    echo "💾 Saving configuration to $env_file..."
    
    # Generate secure passwords and secrets
    local db_password internal_secretkey internal_upgradekey internal_token_auth_salt internal_wire_api_key
    db_password=$(openssl rand -base64 16 | tr -d "=+/")
    internal_secretkey=$(openssl rand -hex 32)
    internal_upgradekey=$(openssl rand -hex 32)
    internal_token_auth_salt=$(openssl rand -hex 32)
    internal_wire_api_key=$(openssl rand -hex 32)

    # Detect current BlueSpice version
    local wiki_version
    wiki_version=$("$SCRIPT_DIR/lib/get-latest-bluespice-version.sh")

    # Single-quote SMTP_PASS in the .env so the file stays sourceable even when
    # the password contains shell-special characters (e.g. [], (), $). Escape any
    # embedded single quotes using the standard '\'' sequence.
    local smtp_pass_escaped=${SMTP_PASS//\'/\'\\\'\'}

    # Non-public domains (.local, .internal, etc.) cannot get a Let's Encrypt
    # certificate. For those, leave LETSENCRYPT_HOST unset so acme-companion
    # ignores this wiki (it would otherwise retry forever and could clobber the
    # self-signed cert), and disable HSTS so browsers can accept the self-signed
    # certificate. The self-signed cert itself is generated by initialize-wiki.
    local letsencrypt_block enable_hsts="true" https_method="redirect" wiki_protocol="https" wiki_port="443"
    if [[ "$SSL_ENABLED" != "true" ]]; then
        # HTTP only: no certificate, no redirect to HTTPS, no HSTS, and the
        # wiki builds http:// links.
        enable_hsts="false"
        https_method="noredirect"
        wiki_protocol="http"
        wiki_port="80"
        letsencrypt_block="# LETSENCRYPT_HOST intentionally unset: this wiki is HTTP only."
    elif is_nonpublic_domain "$WIKI_DOMAIN"; then
        enable_hsts="false"
        letsencrypt_block="# LETSENCRYPT_HOST intentionally unset: '$WIKI_DOMAIN' is a non-public domain
# that Let's Encrypt cannot validate. A self-signed certificate is used instead."
    elif [[ "$SSL_PROVIDER" == "cloudflare" ]]; then
        # Proxied by Cloudflare: the origin certificate is installed by
        # initialize-wiki, and acme-companion must leave this wiki alone.
        letsencrypt_block="# LETSENCRYPT_HOST intentionally unset: '$WIKI_DOMAIN' is proxied by Cloudflare
# and uses a Cloudflare Origin Certificate instead."
    else
        letsencrypt_block="LETSENCRYPT_HOST=$WIKI_DOMAIN
LETSENCRYPT_EMAIL=$SMTP_USER"
    fi

    # Create environment file with all configuration
    cat > "$env_file" << EOF
# BlueSpice Wiki Configuration
# Generated on $(date)

# Wiki Configuration
WIKI_NAME=$WIKI_NAME
WIKI_HOST=$WIKI_DOMAIN
WIKI_LANG=$WIKI_LANG
WIKI_PROTOCOL=$wiki_protocol
WIKI_PORT=$wiki_port

# Database Configuration
DB_HOST=database
DB_PORT=3306
DB_NAME=${WIKI_NAME}_wiki
DB_USER=${WIKI_NAME}_user
DB_PASS=$db_password
DB_TYPE=mysql

# Cache Configuration
CACHE_HOST=bluespice-cache
CACHE_PORT=11211

# Version and Edition
VERSION=$wiki_version
EDITION=free

# Service Repository (needed for docker-compose)
BLUESPICE_SERVICE_REPOSITORY=bluespice

# Data Directory (for this wiki)
DATA_DIR=/bluespice

# Init settings paths for LocalSettings.php
WIKI_PRE_INIT_SETTINGS_FILE=/data/bluespice/pre-init-settings.php
WIKI_POST_INIT_SETTINGS_FILE=/data/bluespice/post-init-settings.php

# Web Configuration
VIRTUAL_PROTO=http
HTTP_PORT=80
HTTPS_PORT=443

# SSL/TLS Configuration
HTTPS_METHOD=$https_method
ENABLE_HSTS=$enable_hsts
HSTS_SUBDOMAINS=true
SSL_POLICY=Mozilla-Modern

# Let's Encrypt Configuration
LETSENCRYPT_TEST=false
ACME_CA_URI=https://acme-v02.api.letsencrypt.org/directory
RENEWAL_INTERVAL=3600

# Resource Limits
UPLOAD_MAX_SIZE=100m

# IPv6 Support
ENABLE_IPV6=true

# Email settings
SMTP_HOST=$SMTP_HOST
SMTP_PORT=$SMTP_PORT
SMTP_USER=$SMTP_USER
SMTP_PASS='$smtp_pass_escaped'
SMTP_ID_HOST=$WIKI_DOMAIN

# Proxy Configuration
VIRTUAL_HOST=$WIKI_DOMAIN
VIRTUAL_PORT=9090
$letsencrypt_block
ADMIN_MAIL=$SMTP_USER

# Container Configuration
CONTAINER_PREFIX=bluespice-$WIKI_NAME
BLUESPICE_WIKI_IMAGE=bluespice/wiki:$wiki_version

# SSL Configuration
SSL_ENABLED=$SSL_ENABLED
SSL_PROVIDER=$SSL_PROVIDER

# Google Analytics / Tag Manager
GTAG_ANALYTICS_ID=$GTAG_ANALYTICS_ID

# Internal secrets for BlueSpice 5.2.x (loaded by start-*-wrapper.sh via init-envs)
INTERNAL_WIKI_SECRETKEY=$internal_secretkey
INTERNAL_WIKI_UPGRADEKEY=$internal_upgradekey
INTERNAL_WIKI_TOKEN_AUTH_SALT=$internal_token_auth_salt
INTERNAL_WIRE_API_KEY=$internal_wire_api_key
EOF

    echo "✅ Configuration saved successfully"
}
