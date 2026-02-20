#!/bin/bash
# Goombies Docker Database Management
# Start and stop Docker-based databases

# Default settings
DEFAULT_DB_USER="postgres"
DEFAULT_DB_PASSWORD="dev_password"
DEFAULT_DB_IMAGE="postgres:15"

# Get container name for a database
get_container_name() {
    local project_name="$1"
    local db_type="$2"  # dev or test
    echo "${project_name}-db-${db_type}"
}

# Check if Docker is available
check_docker() {
    if ! command -v docker &> /dev/null; then
        echo "ERROR: Docker is not installed or not in PATH"
        return 1
    fi

    if ! docker info &> /dev/null; then
        echo "ERROR: Docker daemon is not running"
        return 1
    fi

    return 0
}

# Check if container exists
container_exists() {
    local container_name="$1"
    docker ps -a --format '{{.Names}}' | grep -q "^${container_name}$"
}

# Check if container is running
container_running() {
    local container_name="$1"
    docker ps --format '{{.Names}}' | grep -q "^${container_name}$"
}

# Check if port is in use
is_port_in_use() {
    local port="$1"
    lsof -i ":$port" &>/dev/null
}

# Find container using a port
get_container_on_port() {
    local port="$1"
    docker ps -a --filter "publish=$port" --format '{{.Names}}' | head -1
}

# Check if container is a stale goombies container
is_stale_goombies_container() {
    local container="$1"
    # Check if it matches goombies naming pattern and is not running
    if [[ "$container" =~ -db-(dev|test)$ ]] && ! container_running "$container"; then
        return 0
    fi
    return 1
}

# Find next available port starting from base
find_available_port() {
    local base_port="$1"
    local port="$base_port"
    while is_port_in_use "$port"; do
        ((port++))
        # Safety limit
        if ((port > base_port + 100)); then
            echo ""
            return 1
        fi
    done
    echo "$port"
}

# Clean up stale container on port
cleanup_stale_container_on_port() {
    local port="$1"
    local container
    container=$(get_container_on_port "$port")

    if [ -n "$container" ]; then
        if is_stale_goombies_container "$container"; then
            echo "Cleaning up stale container: $container"
            docker rm -f "$container" 2>/dev/null
            return 0
        fi
    fi
    return 1
}

# Start a database container
start_database() {
    local container_name="$1"
    local port="$2"
    local db_name="$3"
    local db_user="${4:-$DEFAULT_DB_USER}"
    local db_password="${5:-$DEFAULT_DB_PASSWORD}"
    local db_image="${6:-$DEFAULT_DB_IMAGE}"

    check_docker || return 1

    # Handle port conflicts
    if is_port_in_use "$port"; then
        # Try to clean up stale goombies container first
        if cleanup_stale_container_on_port "$port"; then
            echo "Cleaned up stale container on port $port"
        else
            # Port is used by something else, find new port
            local new_port
            new_port=$(find_available_port "$port")
            if [ -z "$new_port" ]; then
                echo "ERROR: Could not find available port starting from $port"
                return 1
            fi
            echo "Port $port in use, using port $new_port instead"
            port="$new_port"
        fi
    fi

    if container_exists "$container_name"; then
        if container_running "$container_name"; then
            echo "Database already running: $container_name (port $port)"
            return 0
        else
            echo "Starting existing container: $container_name"
            docker start "$container_name"
        fi
    else
        echo "Creating new database container: $container_name"
        docker run -d \
            --name "$container_name" \
            -e POSTGRES_USER="$db_user" \
            -e POSTGRES_PASSWORD="$db_password" \
            -e POSTGRES_DB="$db_name" \
            -p "${port}:5432" \
            --restart unless-stopped \
            "$db_image"
    fi

    # Wait for database to be ready
    echo "Waiting for database to be ready..."
    for i in {1..30}; do
        if docker exec "$container_name" pg_isready -U "$db_user" -d "$db_name" > /dev/null 2>&1; then
            echo "Database ready: $container_name (port $port)"
            echo ""
            echo "Connection string:"
            echo "DATABASE_URL=postgresql://${db_user}:${db_password}@localhost:${port}/${db_name}"
            return 0
        fi
        sleep 1
    done

    echo "ERROR: Database failed to start within 30 seconds"
    return 1
}

# Stop a database container
stop_database() {
    local container_name="$1"
    local remove="${2:-true}"

    if container_exists "$container_name"; then
        echo "Stopping container: $container_name"
        docker stop "$container_name" 2>/dev/null || true

        if [ "$remove" = "true" ]; then
            echo "Removing container: $container_name"
            docker rm "$container_name" 2>/dev/null || true
        fi
    else
        echo "Container not found: $container_name"
    fi
}

# Start both dev and test databases for a project
start_project_databases() {
    local project_name="$1"
    local dev_port="${2:-5433}"
    local dev_name="${3:-${project_name}_dev}"
    local test_port="${4:-5434}"
    local test_name="${5:-${project_name}_test}"
    local db_image="${6:-$DEFAULT_DB_IMAGE}"
    local db_user="${7:-$DEFAULT_DB_USER}"
    local db_password="${8:-$DEFAULT_DB_PASSWORD}"

    echo "Starting databases for project: $project_name"
    echo ""

    local dev_container
    dev_container=$(get_container_name "$project_name" "dev")
    start_database "$dev_container" "$dev_port" "$dev_name" "$db_user" "$db_password" "$db_image"
    echo ""

    local test_container
    test_container=$(get_container_name "$project_name" "test")
    start_database "$test_container" "$test_port" "$test_name" "$db_user" "$db_password" "$db_image"
}

# Stop all databases for a project
stop_project_databases() {
    local project_name="$1"
    local remove="${2:-true}"

    echo "Stopping databases for project: $project_name"

    local dev_container
    dev_container=$(get_container_name "$project_name" "dev")
    stop_database "$dev_container" "$remove"

    local test_container
    test_container=$(get_container_name "$project_name" "test")
    stop_database "$test_container" "$remove"
}

# Get database connection info for a worker
get_worker_database_url() {
    local project_name="$1"
    local db_type="$2"  # dev or test
    local port="$3"
    local db_name="$4"
    local db_user="${5:-$DEFAULT_DB_USER}"
    local db_password="${6:-$DEFAULT_DB_PASSWORD}"

    echo "postgresql://${db_user}:${db_password}@localhost:${port}/${db_name}"
}
