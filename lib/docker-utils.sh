#!/bin/bash

# Docker utilities for BlueSpice MediaWiki deployment
# Provides consistent Docker container management functions

set -euo pipefail

# Get standardized container name
get_container_name() {
    local wiki_name="$1"
    echo "bluespice-${wiki_name}-wiki-web"
}

# Wait for container to be ready and healthy
wait_for_container_ready() {
    local wiki_name="$1"
    local timeout="${2:-60}"
    local container_name
    container_name=$(get_container_name "$wiki_name")
    local max_attempts=$((timeout / 2))
    local attempt=1
    
    echo "Waiting for container $container_name to be ready..."
    
    while [[ $attempt -le $max_attempts ]]; do
        # Check if container exists and is running
        if docker ps --filter name="$container_name" --format "{{.Names}}" | grep -q "^${container_name}$"; then
            # Use Docker's health check status
            local health_status
            health_status=$(docker inspect --format='{{.State.Health.Status}}' "$container_name" 2>/dev/null || echo "none")
            
            # If container has health check configured, wait for it to be healthy
            if [[ "$health_status" == "healthy" ]]; then
                echo "✓ Container $container_name is healthy and ready"
                return 0
            elif [[ "$health_status" == "none" ]]; then
                # No health check configured, check if container is in running state
                local container_state
                container_state=$(docker inspect --format='{{.State.Status}}' "$container_name" 2>/dev/null || echo "unknown")
                if [[ "$container_state" == "running" ]]; then
                    echo "✓ Container $container_name is running and ready"
                    return 0
                fi
            fi
        fi
        
        echo "⏳ Waiting for container readiness (attempt $attempt/$max_attempts)..."
        sleep 2
        ((attempt++))
    done
    
    echo "❌ Container $container_name failed to become ready within ${timeout}s" >&2
    return 1
}

# Check if container is running (not restarting/stopped)
is_container_running() {
    local wiki_name="$1"
    local container_name
    container_name=$(get_container_name "$wiki_name")

    local state
    state=$(docker inspect --format='{{.State.Status}}' "$container_name" 2>/dev/null || echo "missing")
    [[ "$state" == "running" ]]
}

# Execute command in container with error checking
docker_exec_safe() {
    local wiki_name="$1"
    local remote_command="$2"
    local container_name
    container_name=$(get_container_name "$wiki_name")
    
    if ! is_container_running "$wiki_name"; then
        log_error "❌ Container $container_name is not running" >&2
        return 1
    fi
    
    if ! docker exec --user root "$container_name" sh -c "$remote_command"; then
        log_error "❌ Docker exec failed!"
        log_error "   Container: $container_name"
        log_error "   Command: $remote_command"
        return 1
    fi
}

# Copy file to container with error checking
docker_copy_to_container() {
    local wiki_name="$1"
    local source_path="$2"
    local dest_path="$3"
    local container_name
    container_name=$(get_container_name "$wiki_name")
    
    if ! is_container_running "$wiki_name"; then
        log_error "❌ Container $container_name is not running" >&2
        return 1
    fi
    
    if [[ ! -e "$source_path" ]]; then
        log_error "❌ Source path does not exist: $source_path" >&2
        return 1
    fi
    
    docker cp "$source_path" "$container_name:$dest_path"
}

# Set ownership of file
docker_set_ownership() {
    local wiki_name="$1"
    local object_to_change="$2"
    local container_name
    container_name=$(get_container_name "$wiki_name")
    
    if ! is_container_running "$wiki_name"; then
        log_error "❌ Container $container_name is not running" >&2
        return 1
    fi
    
    # "bluespice:" = the bluespice user and its own primary group. Images from
    # 5.2.8 have no "bluespice" group (the user's group is root), so naming the
    # group explicitly fails there.
    if ! docker exec --user root "$container_name" chown -R bluespice: "$object_to_change"; then
        log_error "❌ Docker exec failed!"
        log_error "   Container: $container_name"
        log_error "   Command: chown bluespice: $object_to_change"
        return 1
    fi

}
