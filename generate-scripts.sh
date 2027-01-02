#!/usr/bin/env bash

# Get the script directory (where all our scripts are)
SCRIPT_DIR="${SCRIPT_DIR:-$(dirname "$(realpath "${BASH_SOURCE[0]}")")}"

# Generate all management scripts for the service
generate_all_scripts() {
    local service_info="$1"
    
    log_section "Generating Management Scripts"
    
    # Extract service directory
    local service_dir
    service_dir=$(jq -r '.service_dir' <<<"$service_info")

    # run.sh inlines the pod's `-e KEY=value` environment, which can hold
    # secrets (gateway secret, API keys), so the generated scripts must never
    # be world/group readable (S3). Generate them with a tight umask so they're
    # born 0600 — closing the window where a fresh file would briefly sit at
    # 0644. Restore the umask, then add the owner exec bit (0700). They're only
    # ever invoked as `sh ./run.sh` by the controller (root), so dropping
    # other/group access costs nothing.
    #
    # Each is written beside the old one and then takes its place in one step.
    # A pod without run.sh counts as not installed (deployed_services), and
    # whatever renews the Tailscale rules in that moment takes its access away,
    # until something renews them again. It also leaves the old files when this
    # stops in the middle.
    local old_umask
    old_umask=$(umask)
    umask 077
    rm -f "$service_dir"/.*.sh.new 2>/dev/null || true
    generate_run_script "$service_info"
    generate_stop_script "$service_info"
    generate_remove_script "$service_info"
    generate_diagnose_script "$service_info"
    umask "$old_umask"
    chmod 0700 "$service_dir"/.*.sh.new
    local script
    for script in run stop remove diagnose; do
        mv -f "$service_dir/.$script.sh.new" "$service_dir/$script.sh"
    done
    
    log_success "All scripts generated successfully"
}

# Generate the run.sh script
generate_run_script() {
    local service_info="$1"
    
    log_info "Generating run.sh"
    
    # Extract variables
    local service=$(jq -r '.service' <<<"$service_info")
    local service_dir=$(jq -r '.service_dir' <<<"$service_info")
    local service_image=$(jq -r '.image' <<<"$service_info")
    local ts_image=$(jq -r '.ts_image' <<<"$service_info")
    local restart_policy=$(jq -r '.restart_policy' <<<"$service_info")
    local auth_key_file=$(jq -r '.auth_key_file' <<<"$service_info")
    local primary_port=$(jq -r '.primary_port' <<<"$service_info")

    # Load the run script template
    source "$SCRIPT_DIR/generate-run-template.sh"

    # Generate content
    local run_content
    run_content=$(generate_run_template \
        "$service" \
        "$auth_key_file" \
        "$ts_image" \
        "$service_image" \
        "$restart_policy" \
        "$primary_port" \
        "$service_info")
    
    # Write to file
    echo "$run_content" > "$service_dir/.run.sh.new"
    
    log_success "run.sh generated"
}

# Generate the stop.sh script
generate_stop_script() {
    local service_info="$1"
    
    log_info "Generating stop.sh"
    
    local service=$(jq -r '.service' <<<"$service_info")
    local service_dir=$(jq -r '.service_dir' <<<"$service_info")

    # Create stop script content
    cat > "$service_dir/.stop.sh.new" << EOF
#!/bin/sh
set -e

echo "Stopping services..."

# Stop main service
echo "Stopping $service..."
podman stop $service 2>/dev/null || true

# Stop the Tailscale sidecar
echo "Stopping tailscale-$service..."
podman stop tailscale-$service 2>/dev/null || true

echo "All services stopped"
EOF

    log_success "stop.sh generated"
}

# Generate the remove.sh script
generate_remove_script() {
    local service_info="$1"
    
    log_info "Generating remove.sh"
    
    local service=$(jq -r '.service' <<<"$service_info")
    local service_dir=$(jq -r '.service_dir' <<<"$service_info")

    # Create remove script content
    cat > "$service_dir/.remove.sh.new" << EOF
#!/bin/sh
set -e

echo "Removing services..."

# Remove main service
echo "Removing $service..."
podman rm -f $service 2>/dev/null || true

# Remove the Tailscale sidecar
echo "Removing tailscale-$service..."
podman rm -f tailscale-$service 2>/dev/null || true

echo "All services removed"
echo "To reclaim ownership of volumes: sudo chown -R \\\$USER:\\\$USER ."
EOF

    log_success "remove.sh generated"
}

# Generate the diagnose.sh script
generate_diagnose_script() {
    local service_info="$1"
    
    log_info "Generating diagnose.sh"
    
    local service=$(jq -r '.service' <<<"$service_info")
    local service_dir=$(jq -r '.service_dir' <<<"$service_info")
    local primary_port=$(jq -r '.primary_port' <<<"$service_info")
    
    # Load the diagnose script template
    source "$SCRIPT_DIR/generate-diagnose-template.sh"
    
    # Generate content
    local diagnose_content
    diagnose_content=$(generate_diagnose_template "$service" "$primary_port")
    
    # Write to file
    echo "$diagnose_content" > "$service_dir/.diagnose.sh.new"
    
    log_success "diagnose.sh generated"
}
