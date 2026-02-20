#!/bin/bash
# Goombies Worker Monitoring
# Check status of all workers for a task

# Terminal colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Check status of all workers (handles both single and multi-repo)
check_worker_status() {
    local worktree_base="$1"
    local task_id="$2"
    local config_path="${3:-$GOOMBIES_CONFIG_PATH}"

    # Route to multi-repo version if needed
    if is_multi_repo "$config_path"; then
        check_worker_status_multi_repo "$task_id" "$config_path"
        return $?
    fi

    echo -e "${CYAN}=== Worker Status for ${task_id} ===${NC}"
    echo -e "Time: $(date '+%Y-%m-%d %H:%M:%S')"
    echo ""

    local done_count=0
    local total_dev_workers=0
    local worker_count
    worker_count=$(get_worker_count "$config_path")

    for ((i=0; i<worker_count; i++)); do
        local worker_name
        worker_name=$(get_worker_name "$i" "$config_path")
        local worker_num=$((i + 1))
        local worktree_path
        worktree_path=$(get_worktree_path "$worktree_base" "$task_id" "$worker_num" "$worker_name")

        # Track non-continuous workers
        if ! is_worker_continuous "$i" "$config_path"; then
            ((total_dev_workers++))
        fi

        if [ ! -d "$worktree_path" ]; then
            echo -e "Worker $worker_num (${worker_name}): ${RED}NOT CREATED${NC}"
            continue
        fi

        # Get commit info
        local commits
        commits=$(get_commit_count "$worktree_path")
        local last_commit
        last_commit=$(get_last_commit_message "$worktree_path")
        local uncommitted
        uncommitted=$(get_uncommitted_count "$worktree_path")

        if is_worker_continuous "$i" "$config_path"; then
            # Continuous workers run indefinitely
            echo -e "Worker $worker_num (${worker_name}): ${BLUE}RUNNING${NC}"
            echo -e "    Commits: $commits | Uncommitted: $uncommitted"
            echo -e "    Last: $last_commit"
        elif [ -f "$worktree_path/.claude/DONE" ]; then
            echo -e "Worker $worker_num (${worker_name}): ${GREEN}DONE${NC}"
            echo -e "    Commits: $commits | Uncommitted: $uncommitted"
            echo -e "    Last: $last_commit"
            ((done_count++))
        elif [ "$commits" -gt 0 ] || [ "$uncommitted" -gt 0 ]; then
            echo -e "Worker $worker_num (${worker_name}): ${YELLOW}WORKING${NC}"
            echo -e "    Commits: $commits | Uncommitted: $uncommitted"
            echo -e "    Last: $last_commit"
        else
            echo -e "Worker $worker_num (${worker_name}): ${CYAN}STARTING${NC}"
            echo -e "    No commits yet"
        fi
    done

    echo ""
    echo "---"
    echo -e "Progress: ${done_count}/${total_dev_workers} workers complete"

    if [ "$done_count" -eq "$total_dev_workers" ] && [ "$total_dev_workers" -gt 0 ]; then
        echo ""
        echo -e "${GREEN}ALL WORKERS COMPLETE!${NC}"
        echo ""
        echo "Next steps:"
        echo "  goombies merge $task_id     # Merge all branches to main"
        echo "  goombies cleanup $task_id   # Clean up worktrees and branches"
        return 0
    fi

    return 1
}

# Check status for multi-repo configuration
check_worker_status_multi_repo() {
    local task_id="$1"
    local config_path="${2:-$GOOMBIES_CONFIG_PATH}"

    echo -e "${CYAN}=== Worker Status for ${task_id} (Multi-Repo) ===${NC}"
    echo -e "Time: $(date '+%Y-%m-%d %H:%M:%S')"
    echo ""

    local done_count=0
    local total_dev_workers=0
    local worker_count
    worker_count=$(get_worker_count "$config_path")

    # Group workers by project for display
    local current_project=""

    for ((i=0; i<worker_count; i++)); do
        local worker_name
        worker_name=$(get_worker_name "$i" "$config_path")
        local worker_num=$((i + 1))
        local worker_project
        worker_project=$(get_worker_project "$i" "$config_path")

        # Print project header when project changes
        if [ "$worker_project" != "$current_project" ]; then
            current_project="$worker_project"
            local project_path
            project_path=$(get_project_path "$worker_project" "$config_path")
            echo -e "${BLUE}--- Project: $worker_project ($(basename "$project_path")) ---${NC}"
        fi

        local worktree_base
        worktree_base=$(get_worktree_base_for_project "$worker_project" "$config_path")
        local worktree_path
        worktree_path=$(get_worktree_path "$worktree_base" "$task_id" "$worker_num" "$worker_name")

        # Track non-continuous workers
        if ! is_worker_continuous "$i" "$config_path"; then
            ((total_dev_workers++))
        fi

        if [ ! -d "$worktree_path" ]; then
            echo -e "  Worker $worker_num (${worker_name}): ${RED}NOT CREATED${NC}"
            continue
        fi

        # Get commit info
        local commits
        commits=$(get_commit_count "$worktree_path")
        local last_commit
        last_commit=$(get_last_commit_message "$worktree_path")
        local uncommitted
        uncommitted=$(get_uncommitted_count "$worktree_path")

        if is_worker_continuous "$i" "$config_path"; then
            echo -e "  Worker $worker_num (${worker_name}): ${BLUE}RUNNING${NC}"
            echo -e "      Commits: $commits | Uncommitted: $uncommitted"
            echo -e "      Last: $last_commit"
        elif [ -f "$worktree_path/.claude/DONE" ]; then
            echo -e "  Worker $worker_num (${worker_name}): ${GREEN}DONE${NC}"
            echo -e "      Commits: $commits | Uncommitted: $uncommitted"
            echo -e "      Last: $last_commit"
            ((done_count++))
        elif [ "$commits" -gt 0 ] || [ "$uncommitted" -gt 0 ]; then
            echo -e "  Worker $worker_num (${worker_name}): ${YELLOW}WORKING${NC}"
            echo -e "      Commits: $commits | Uncommitted: $uncommitted"
            echo -e "      Last: $last_commit"
        else
            echo -e "  Worker $worker_num (${worker_name}): ${CYAN}STARTING${NC}"
            echo -e "      No commits yet"
        fi
    done

    echo ""
    echo "---"
    echo -e "Progress: ${done_count}/${total_dev_workers} workers complete"

    if [ "$done_count" -eq "$total_dev_workers" ] && [ "$total_dev_workers" -gt 0 ]; then
        echo ""
        echo -e "${GREEN}ALL WORKERS COMPLETE!${NC}"
        echo ""
        echo "Next steps:"
        echo "  goombies merge $task_id     # Merge all branches in all repos"
        echo "  goombies cleanup $task_id   # Clean up all worktrees and branches"
        return 0
    fi

    return 1
}

# Watch worker status (refresh every N seconds)
watch_worker_status() {
    local worktree_base="$1"
    local task_id="$2"
    local config_path="$3"
    local interval="${4:-10}"

    while true; do
        clear
        check_worker_status "$worktree_base" "$task_id" "$config_path"
        sleep "$interval"
    done
}
