#!/bin/bash
# Goombies Configuration Parser
# Loads and parses .goombies.yaml configuration

# shellcheck disable=SC2034

# Default values
GOOMBIES_VERSION="1.1.0"
CONFIG_FILE=".goombies.yaml"

# Find project root by looking for config file or .git
find_project_root() {
    local dir="${1:-$(pwd)}"
    while [ "$dir" != "/" ]; do
        if [ -f "$dir/$CONFIG_FILE" ] || [ -d "$dir/.git" ]; then
            echo "$dir"
            return 0
        fi
        dir="$(dirname "$dir")"
    done
    return 1
}

# Check if yq is available
check_yq() {
    if ! command -v yq &> /dev/null; then
        echo "ERROR: yq is required but not installed."
        echo "Install with: brew install yq"
        return 1
    fi
    return 0
}

# Load configuration from .goombies.yaml
load_config() {
    local project_dir="$1"
    local config_path="$project_dir/$CONFIG_FILE"

    if [ ! -f "$config_path" ]; then
        echo "ERROR: No $CONFIG_FILE found in $project_dir"
        echo "Run 'goombies init' to create one."
        return 1
    fi

    check_yq || return 1

    # Export config path for other functions
    export GOOMBIES_CONFIG_PATH="$config_path"
    export GOOMBIES_PROJECT_DIR="$project_dir"

    # Load project settings
    GOOMBIES_PROJECT_NAME=$(yq '.project.name // "unnamed"' "$config_path")
    export GOOMBIES_PROJECT_NAME

    # Load tracking settings
    GOOMBIES_TRACKING_PROVIDER=$(yq '.tracking.provider // "linear"' "$config_path")
    GOOMBIES_TRACKING_TEAM_KEY=$(yq '.tracking.team_key // ""' "$config_path")
    export GOOMBIES_TRACKING_PROVIDER GOOMBIES_TRACKING_TEAM_KEY

    # Load database settings (optional)
    GOOMBIES_DB_PROVIDER=$(yq '.database.provider // ""' "$config_path")
    if [ -n "$GOOMBIES_DB_PROVIDER" ] && [ "$GOOMBIES_DB_PROVIDER" != "null" ]; then
        GOOMBIES_DB_IMAGE=$(yq '.database.image // "postgres:15"' "$config_path")
        GOOMBIES_DB_DEV_PORT=$(yq '.database.dev.port // 5433' "$config_path")
        GOOMBIES_DB_DEV_NAME=$(yq '.database.dev.name // "dev"' "$config_path")
        GOOMBIES_DB_TEST_PORT=$(yq '.database.test.port // 5434' "$config_path")
        GOOMBIES_DB_TEST_NAME=$(yq '.database.test.name // "test"' "$config_path")
        export GOOMBIES_DB_PROVIDER GOOMBIES_DB_IMAGE
        export GOOMBIES_DB_DEV_PORT GOOMBIES_DB_DEV_NAME
        export GOOMBIES_DB_TEST_PORT GOOMBIES_DB_TEST_NAME
    fi

    return 0
}

# Get number of workers defined
get_worker_count() {
    local config_path="${1:-$GOOMBIES_CONFIG_PATH}"
    yq '.workers | length' "$config_path"
}

# Get worker by index (0-based)
get_worker_name() {
    local index="$1"
    local config_path="${2:-$GOOMBIES_CONFIG_PATH}"
    yq ".workers[$index].name" "$config_path"
}

# Get worker scope includes as array
get_worker_scope_includes() {
    local index="$1"
    local config_path="${2:-$GOOMBIES_CONFIG_PATH}"
    yq -r ".workers[$index].scope.include[]?" "$config_path" 2>/dev/null || echo ""
}

# Get worker dependencies
get_worker_depends_on() {
    local index="$1"
    local config_path="${2:-$GOOMBIES_CONFIG_PATH}"
    yq -r ".workers[$index].depends_on[]?" "$config_path" 2>/dev/null || echo ""
}

# Get worker port
get_worker_port() {
    local index="$1"
    local port_type="$2"  # backend, frontend
    local config_path="${3:-$GOOMBIES_CONFIG_PATH}"
    yq ".workers[$index].ports.$port_type // null" "$config_path"
}

# Get worker hook
get_worker_hook() {
    local index="$1"
    local hook_name="$2"  # setup, test, run
    local config_path="${3:-$GOOMBIES_CONFIG_PATH}"
    yq -r ".workers[$index].hooks.$hook_name // \"\"" "$config_path"
}

# Check if worker is continuous
is_worker_continuous() {
    local index="$1"
    local config_path="${2:-$GOOMBIES_CONFIG_PATH}"
    local result
    result=$(yq ".workers[$index].continuous // false" "$config_path")
    [ "$result" = "true" ]
}

# Check if worker has merge_branches hook
has_merge_branches() {
    local index="$1"
    local config_path="${2:-$GOOMBIES_CONFIG_PATH}"
    local result
    result=$(yq ".workers[$index].hooks.merge_branches // false" "$config_path")
    [ "$result" = "true" ]
}

# Get worker database (dev or test)
get_worker_database() {
    local index="$1"
    local config_path="${2:-$GOOMBIES_CONFIG_PATH}"
    yq ".workers[$index].database // \"dev\"" "$config_path"
}

# Validate config file
validate_config() {
    local config_path="$1"

    if [ ! -f "$config_path" ]; then
        echo "ERROR: Config file not found: $config_path"
        return 1
    fi

    check_yq || return 1

    # Check version
    local version
    version=$(yq '.version // 0' "$config_path")
    if [ "$version" != "1" ] && [ "$version" != "2" ]; then
        echo "WARNING: Config version $version may not be compatible (expected 1 or 2)"
    fi

    # Check for workers
    local worker_count
    worker_count=$(yq '.workers | length' "$config_path")
    if [ "$worker_count" -eq 0 ]; then
        echo "WARNING: No workers defined in config"
    fi

    # Check tracking provider
    local tracking
    tracking=$(yq '.tracking.provider // ""' "$config_path")
    if [ -z "$tracking" ] || [ "$tracking" = "null" ]; then
        echo "WARNING: No tracking provider specified"
    fi

    # Version 2 specific validation
    if [ "$version" = "2" ]; then
        # Check projects section exists
        local project_count
        project_count=$(yq '.projects | length // 0' "$config_path")
        if [ "$project_count" -eq 0 ]; then
            echo "ERROR: Version 2 config requires 'projects' section"
            return 1
        fi

        # Validate each project path exists
        local config_dir
        config_dir=$(dirname "$config_path")

        while IFS= read -r proj; do
            [ -z "$proj" ] && continue
            local proj_path
            proj_path=$(get_project_path "$proj" "$config_path")
            if [ ! -d "$proj_path" ]; then
                echo "WARNING: Project '$proj' path does not exist: $proj_path"
            fi
        done < <(yq -r '.projects | keys | .[]' "$config_path")

        # Check workers reference valid projects
        for ((i=0; i<worker_count; i++)); do
            local worker_proj
            worker_proj=$(yq -r ".workers[$i].project // \"\"" "$config_path")
            if [ -n "$worker_proj" ] && [ "$worker_proj" != "null" ]; then
                local proj_exists
                proj_exists=$(yq -r ".projects | has(\"$worker_proj\")" "$config_path")
                if [ "$proj_exists" != "true" ]; then
                    echo "WARNING: Worker $i references unknown project: $worker_proj"
                fi
            fi
        done

        echo "Config valid (v2 multi-repo): $project_count projects, $worker_count workers"
    else
        echo "Config valid: $worker_count workers defined"
    fi

    return 0
}

# ==========================================
# Multi-Repository Support (v2 configs)
# ==========================================

# Check if config is multi-repo (version 2)
is_multi_repo() {
    local config_path="${1:-$GOOMBIES_CONFIG_PATH}"
    local version
    version=$(yq '.version // 1' "$config_path")
    [ "$version" = "2" ]
}

# Get list of project names from multi-repo config
get_project_list() {
    local config_path="${1:-$GOOMBIES_CONFIG_PATH}"
    yq -r '.projects | keys | .[]' "$config_path" 2>/dev/null || echo ""
}

# Get project path (resolved relative to config location)
get_project_path() {
    local project_name="$1"
    local config_path="${2:-$GOOMBIES_CONFIG_PATH}"

    # For single-repo (v1), return the project dir
    if ! is_multi_repo "$config_path"; then
        echo "$GOOMBIES_PROJECT_DIR"
        return 0
    fi

    local config_dir
    config_dir=$(dirname "$config_path")
    local raw_path
    raw_path=$(yq -r ".projects.$project_name.path // \"\"" "$config_path")

    if [ -z "$raw_path" ] || [ "$raw_path" = "null" ]; then
        echo "ERROR: Project '$project_name' not found in config" >&2
        return 1
    fi

    # Resolve relative paths from config directory
    if [[ "$raw_path" = /* ]]; then
        # Absolute path
        echo "$raw_path"
    else
        # Relative path - resolve from config directory
        (cd "$config_dir" && realpath "$raw_path" 2>/dev/null || echo "$config_dir/$raw_path")
    fi
}

# Get project database setting (shared | dedicated | none)
get_project_database() {
    local project_name="$1"
    local config_path="${2:-$GOOMBIES_CONFIG_PATH}"
    yq -r ".projects.$project_name.database // \"shared\"" "$config_path"
}

# Get worker's project assignment
get_worker_project() {
    local index="$1"
    local config_path="${2:-$GOOMBIES_CONFIG_PATH}"

    # For single-repo (v1), return "default"
    if ! is_multi_repo "$config_path"; then
        echo "default"
        return 0
    fi

    local project
    project=$(yq -r ".workers[$index].project // \"\"" "$config_path")

    if [ -z "$project" ] || [ "$project" = "null" ]; then
        # Default to first project if not specified
        project=$(yq -r '.projects | keys | .[0]' "$config_path")
    fi

    echo "$project"
}

# Get worktree base directory for a specific project
get_worktree_base_for_project() {
    local project_name="$1"
    local config_path="${2:-$GOOMBIES_CONFIG_PATH}"

    local project_path
    project_path=$(get_project_path "$project_name" "$config_path")

    if [ -z "$project_path" ]; then
        return 1
    fi

    # Create workers directory sibling to project
    echo "${project_path}-workers"
}

# Get all unique projects that workers use
get_active_projects() {
    local config_path="${1:-$GOOMBIES_CONFIG_PATH}"

    if ! is_multi_repo "$config_path"; then
        echo "default"
        return 0
    fi

    local worker_count
    worker_count=$(get_worker_count "$config_path")
    local projects=()

    for ((i=0; i<worker_count; i++)); do
        local proj
        proj=$(get_worker_project "$i" "$config_path")
        # Add to array if not already present
        local found=0
        for p in "${projects[@]}"; do
            [ "$p" = "$proj" ] && found=1 && break
        done
        [ "$found" = "0" ] && projects+=("$proj")
    done

    printf '%s\n' "${projects[@]}"
}

# Generate scope text for worker context file
generate_scope_text() {
    local worker_name="$1"
    local worker_index="$2"
    local config_path="${3:-$GOOMBIES_CONFIG_PATH}"

    local includes
    includes=$(get_worker_scope_includes "$worker_index" "$config_path")
    local depends
    depends=$(get_worker_depends_on "$worker_index" "$config_path")
    local setup_hook
    setup_hook=$(get_worker_hook "$worker_index" "setup" "$config_path")
    local test_hook
    test_hook=$(get_worker_hook "$worker_index" "test" "$config_path")
    local run_hook
    run_hook=$(get_worker_hook "$worker_index" "run" "$config_path")

    echo "## Worker: $worker_name"
    echo ""

    if [ -n "$includes" ]; then
        echo "### File Scope"
        echo "You are responsible for files matching:"
        echo "$includes" | while read -r pattern; do
            [ -n "$pattern" ] && echo "- \`$pattern\`"
        done
        echo ""
    fi

    if [ -n "$depends" ]; then
        echo "### Dependencies"
        echo "Wait for these workers to complete first:"
        echo "$depends" | while read -r dep; do
            [ -n "$dep" ] && echo "- $dep"
        done
        echo ""
    fi

    echo "### Workflow"
    if [ -n "$setup_hook" ]; then
        echo "1. Setup: \`$setup_hook\`"
    fi
    if [ -n "$run_hook" ]; then
        echo "2. Run: \`$run_hook\`"
    fi
    if [ -n "$test_hook" ]; then
        echo "3. Test: \`$test_hook\`"
    fi

    if is_worker_continuous "$worker_index" "$config_path"; then
        echo ""
        echo "**This worker runs continuously.** Do not mark as complete."
    fi

    if has_merge_branches "$worker_index" "$config_path"; then
        echo ""
        echo "**Integration worker:** Monitor other workers, merge their branches when complete, run full test suite."
    fi
}
