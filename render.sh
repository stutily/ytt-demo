#!/bin/bash

# YTT to Terraform Rendering Script
# This script renders YTT templates to Terraform configuration files
# and optionally validates and formats the output

set -euo pipefail

# Script directory and paths
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIGS_DIR="${SCRIPT_DIR}/configs"
TEMPLATES_DIR="${SCRIPT_DIR}/templates"
RENDER_DIR="${SCRIPT_DIR}/render"
SCHEMA_FILE="${SCRIPT_DIR}/schema.yaml"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Logging functions
log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# Check dependencies
check_dependencies() {
    local missing=()
    
    if ! command -v ytt &> /dev/null; then
        missing+=("ytt")
    fi
    
    if ! command -v terraform &> /dev/null; then
        log_warn "terraform not found - skipping validation and formatting"
        SKIP_TF=true
    else
        SKIP_TF=false
    fi
    
    if [ ${#missing[@]} -ne 0 ]; then
        log_error "Missing required dependencies: ${missing[*]}"
        log_info "Install ytt from: https://carvel.dev/ytt/"
        exit 1
    fi
}

# Render a single team/environment combination
render_config() {
    local team=$1
    local env=$2
    local base_config="${CONFIGS_DIR}/${team}/base.yaml"
    local env_config="${CONFIGS_DIR}/${team}/${env}.yaml"
    local output_dir="${RENDER_DIR}/${team}/${env}"
    
    log_info "Rendering ${team}/${env}..."
    
    # Validate input files exist
    if [ ! -f "$base_config" ]; then
        log_error "Base config not found: $base_config"
        return 1
    fi
    
    if [ ! -f "$env_config" ]; then
        log_error "Environment config not found: $env_config"
        return 1
    fi
    
    # Create output directory
    mkdir -p "$output_dir"
    
    # Run ytt with schema, base config, env config, and all templates
    # The env config will overlay the base config values
    ytt \
        -f "$SCHEMA_FILE" \
        -f "$base_config" \
        -f "$env_config" \
        -f "$TEMPLATES_DIR" \
        --output-files "$output_dir" \
        2>&1 || {
            log_error "YTT rendering failed for ${team}/${env}"
            return 1
        }
    
    # Rename .txt files to .tf (ytt text templates use .txt extension)
    # Skip validation file (it produces empty output and shouldn't become a .tf file)
    for txt_file in "$output_dir"/*.txt; do
        if [ -f "$txt_file" ]; then
            base_name=$(basename "$txt_file")
            # Skip validation file - it's just for validation, not output
            if [[ "$base_name" == "00_validate.txt" ]]; then
                rm "$txt_file"
            else
                tf_file="${txt_file%.txt}.tf"
                mv "$txt_file" "$tf_file"
            fi
        fi
    done
    
    # Remove any .yaml files that might have been generated
    for yaml_file in "$output_dir"/*.yaml; do
        if [ -f "$yaml_file" ]; then
            rm "$yaml_file"
        fi
    done
    
    log_info "Rendered ${team}/${env} to ${output_dir}"
}

# Validate terraform files
validate_terraform() {
    local dir=$1
    
    if [ "$SKIP_TF" = true ] || [ "${SKIP_VALIDATE:-0}" = "1" ]; then
        return 0
    fi
    
    log_info "Validating Terraform in ${dir}..."
    
    (
        cd "$dir"
        terraform init -backend=false > /dev/null 2>&1 || true
        terraform validate
    ) || {
        log_error "Terraform validation failed in ${dir}"
        return 1
    }
}

# Format terraform files
format_terraform() {
    local dir=$1
    
    if [ "$SKIP_TF" = true ] || [ "${SKIP_FORMAT:-0}" = "1" ]; then
        return 0
    fi
    
    log_info "Formatting Terraform in ${dir}..."
    terraform fmt -recursive "$dir" || {
        log_warn "Terraform formatting had issues in ${dir}"
    }
}

# Render all configurations
render_all() {
    log_info "Starting full render..."
    
    # Find all teams
    for team_dir in "$CONFIGS_DIR"/*/; do
        if [ -d "$team_dir" ]; then
            local team=$(basename "$team_dir")
            
            # Find all environment configs (not base.yaml)
            for env_file in "$team_dir"/*.yaml; do
                if [ -f "$env_file" ]; then
                    local env=$(basename "${env_file%.yaml}")
                    
                    # Skip base.yaml - it's only used for merging
                    if [ "$env" != "base" ]; then
                        render_config "$team" "$env"
                        
                        local output_dir="${RENDER_DIR}/${team}/${env}"
                        if [ -d "$output_dir" ]; then
                            format_terraform "$output_dir"
                            validate_terraform "$output_dir"
                        fi
                    fi
                fi
            done
        fi
    done
    
    log_info "Rendering complete!"
}

# Render a specific team/environment
render_single() {
    local team=$1
    local env=$2
    
    render_config "$team" "$env"
    
    local output_dir="${RENDER_DIR}/${team}/${env}"
    if [ -d "$output_dir" ]; then
        format_terraform "$output_dir"
        validate_terraform "$output_dir"
    fi
}

# Clean rendered files
clean() {
    log_info "Cleaning rendered files..."
    rm -rf "${RENDER_DIR:?}"/*
    log_info "Clean complete!"
}

# Usage information
usage() {
    cat << EOF
Usage: $(basename "$0") [command] [options]

Commands:
    all                     Render all team/environment configurations
    render <team> <env>     Render a specific team/environment
    clean                   Remove all rendered files
    help                    Show this help message

Examples:
    $(basename "$0") all                  # Render all configurations
    $(basename "$0") render sales dev     # Render sales team dev environment
    $(basename "$0") clean                # Clean rendered files

Environment Variables:
    SKIP_VALIDATE=1         Skip terraform validation
    SKIP_FORMAT=1           Skip terraform formatting

EOF
}

# Main entry point
main() {
    check_dependencies
    
    case "${1:-all}" in
        all)
            render_all
            ;;
        render)
            if [ $# -lt 3 ]; then
                log_error "Usage: $(basename "$0") render <team> <env>"
                exit 1
            fi
            render_single "$2" "$3"
            ;;
        clean)
            clean
            ;;
        help|--help|-h)
            usage
            ;;
        *)
            log_error "Unknown command: $1"
            usage
            exit 1
            ;;
    esac
}

main "$@"
