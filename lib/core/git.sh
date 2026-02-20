#!/bin/bash
# Goombies Git Operations
# Worktree creation, removal, and branch management

# Create worktree base directory name from project
get_worktree_base() {
    local project_dir="$1"
    local project_name="${GOOMBIES_PROJECT_NAME:-$(basename "$project_dir")}"
    echo "$(dirname "$project_dir")/${project_name}-workers"
}

# Create branch name from task and worker
get_branch_name() {
    local task_id="$1"
    local worker_name="$2"
    echo "parallel/${task_id}-${worker_name}"
}

# Create worktree path
get_worktree_path() {
    local worktree_base="$1"
    local task_id="$2"
    local worker_index="$3"
    local worker_name="$4"
    echo "${worktree_base}/${task_id}-w${worker_index}-${worker_name}"
}

# Create a single worktree for a worker
create_worktree() {
    local project_dir="$1"
    local worktree_base="$2"
    local task_id="$3"
    local worker_index="$4"
    local worker_name="$5"
    local base_branch="${6:-main}"

    local branch
    branch=$(get_branch_name "$task_id" "$worker_name")
    local worktree_path
    worktree_path=$(get_worktree_path "$worktree_base" "$task_id" "$worker_index" "$worker_name")

    # Remove existing worktree if present
    if [ -d "$worktree_path" ]; then
        echo "  Removing existing worktree..."
        git -C "$project_dir" worktree remove --force "$worktree_path" 2>/dev/null || rm -rf "$worktree_path"
    fi

    # Delete existing branch if present
    git -C "$project_dir" branch -D "$branch" 2>/dev/null || true

    # Create worktree from base branch
    echo "  Creating worktree: $worktree_path"
    git -C "$project_dir" worktree add -b "$branch" "$worktree_path" "$base_branch"

    # Copy .claude config if it exists
    if [ -d "${project_dir}/.claude" ]; then
        echo "  Copying .claude config..."
        cp -r "${project_dir}/.claude" "$worktree_path/" 2>/dev/null || mkdir -p "$worktree_path/.claude"
    else
        mkdir -p "$worktree_path/.claude"
    fi

    echo "$worktree_path"
}

# Remove all worktrees for a task
remove_worktrees() {
    local project_dir="$1"
    local worktree_base="$2"
    local task_id="$3"

    echo "Removing worktrees..."
    for worktree_path in "${worktree_base}/${task_id}-w"*; do
        if [ -d "$worktree_path" ]; then
            local name
            name=$(basename "$worktree_path")
            echo "  Removing: $name"
            git -C "$project_dir" worktree remove --force "$worktree_path" 2>/dev/null || rm -rf "$worktree_path"
        fi
    done

    # Prune worktree references
    git -C "$project_dir" worktree prune
}

# Remove all branches for a task
remove_branches() {
    local project_dir="$1"
    local task_id="$2"

    echo "Removing branches..."
    local branches
    branches=$(git -C "$project_dir" branch | grep "parallel/${task_id}" || true)

    for branch in $branches; do
        branch=$(echo "$branch" | tr -d '* ')
        echo "  Deleting: $branch"
        git -C "$project_dir" branch -D "$branch" 2>/dev/null || true
    done
}

# Get commit count since base branch
get_commit_count() {
    local worktree_path="$1"
    local base_branch="${2:-main}"
    git -C "$worktree_path" rev-list --count "${base_branch}..HEAD" 2>/dev/null || echo "0"
}

# Get last commit message
get_last_commit_message() {
    local worktree_path="$1"
    local max_length="${2:-50}"
    local msg
    msg=$(git -C "$worktree_path" log -1 --pretty=format:"%s" 2>/dev/null || echo "none")
    if [ ${#msg} -gt "$max_length" ]; then
        echo "${msg:0:$((max_length-3))}..."
    else
        echo "$msg"
    fi
}

# Get uncommitted change count
get_uncommitted_count() {
    local worktree_path="$1"
    git -C "$worktree_path" status --porcelain 2>/dev/null | wc -l | tr -d ' '
}

# Check if worktree exists
worktree_exists() {
    local worktree_base="$1"
    local task_id="$2"
    [ -d "${worktree_base}/${task_id}-w1-"* ] 2>/dev/null
}

# Merge a branch into current branch
merge_branch() {
    local project_dir="$1"
    local branch="$2"
    local commit_message="${3:-Merge $branch}"

    if git -C "$project_dir" show-ref --verify --quiet "refs/heads/$branch"; then
        if git -C "$project_dir" merge --no-ff "$branch" -m "$commit_message"; then
            return 0
        else
            git -C "$project_dir" merge --abort 2>/dev/null
            return 1
        fi
    else
        return 2  # Branch not found
    fi
}

# Merge all worker branches for a task (single-repo version)
merge_all_worker_branches() {
    local project_dir="$1"
    local task_id="$2"
    local config_path="${3:-$GOOMBIES_CONFIG_PATH}"

    # Save current branch
    local original_branch
    original_branch=$(git -C "$project_dir" branch --show-current)

    # Checkout main
    if [ "$original_branch" != "main" ]; then
        echo "Switching to main branch..."
        git -C "$project_dir" checkout main
    fi

    # Pull latest if possible
    git -C "$project_dir" pull origin main 2>/dev/null || echo "Could not pull from origin"

    local merged_count=0
    local failed_branches=()

    # Get worker count and iterate
    local worker_count
    worker_count=$(get_worker_count "$config_path")

    for ((i=0; i<worker_count; i++)); do
        local worker_name
        worker_name=$(get_worker_name "$i" "$config_path")

        # Skip continuous workers
        if is_worker_continuous "$i" "$config_path"; then
            echo "Skipping continuous worker: $worker_name"
            continue
        fi

        local branch
        branch=$(get_branch_name "$task_id" "$worker_name")

        echo "Merging: $branch"
        if merge_branch "$project_dir" "$branch" "Merge $branch for $task_id"; then
            echo "  ✓ Merged successfully"
            ((merged_count++))
        elif [ $? -eq 2 ]; then
            echo "  - Branch not found, skipping"
        else
            echo "  ✗ Merge failed (conflicts?)"
            failed_branches+=("$branch")
        fi
    done

    echo ""
    echo "Merged: $merged_count branches"

    if [ ${#failed_branches[@]} -gt 0 ]; then
        echo ""
        echo "Failed branches (resolve manually):"
        for branch in "${failed_branches[@]}"; do
            echo "  - $branch"
        done
        return 1
    fi

    return 0
}

# ==========================================
# Multi-Repository Support
# ==========================================

# Remove all worktrees for a task in a specific project
remove_worktrees_for_project() {
    local project_path="$1"
    local worktree_base="$2"
    local task_id="$3"

    echo "Removing worktrees in $(basename "$project_path")..."
    for worktree_path in "${worktree_base}/${task_id}-w"*; do
        if [ -d "$worktree_path" ]; then
            local name
            name=$(basename "$worktree_path")
            echo "  Removing: $name"
            git -C "$project_path" worktree remove --force "$worktree_path" 2>/dev/null || rm -rf "$worktree_path"
        fi
    done

    # Prune worktree references
    git -C "$project_path" worktree prune
}

# Remove all branches for a task in a specific project
remove_branches_for_project() {
    local project_path="$1"
    local task_id="$2"

    echo "Removing branches in $(basename "$project_path")..."
    local branches
    branches=$(git -C "$project_path" branch | grep "parallel/${task_id}" || true)

    for branch in $branches; do
        branch=$(echo "$branch" | tr -d '* ')
        echo "  Deleting: $branch"
        git -C "$project_path" branch -D "$branch" 2>/dev/null || true
    done
}

# Merge worker branches for a task in a specific project
merge_branches_for_project() {
    local project_path="$1"
    local task_id="$2"
    local worker_names="$3"  # Space-separated list of worker names for this project
    local config_path="${4:-$GOOMBIES_CONFIG_PATH}"

    local project_name
    project_name=$(basename "$project_path")

    # Save current branch
    local original_branch
    original_branch=$(git -C "$project_path" branch --show-current)

    # Checkout main
    if [ "$original_branch" != "main" ]; then
        echo "[$project_name] Switching to main branch..."
        git -C "$project_path" checkout main
    fi

    # Pull latest if possible
    git -C "$project_path" pull origin main 2>/dev/null || echo "[$project_name] Could not pull from origin"

    local merged_count=0
    local failed_branches=()

    for worker_name in $worker_names; do
        local branch
        branch=$(get_branch_name "$task_id" "$worker_name")

        echo "[$project_name] Merging: $branch"
        if merge_branch "$project_path" "$branch" "Merge $branch for $task_id"; then
            echo "  ✓ Merged successfully"
            ((merged_count++))
        elif [ $? -eq 2 ]; then
            echo "  - Branch not found, skipping"
        else
            echo "  ✗ Merge failed (conflicts?)"
            failed_branches+=("$branch")
        fi
    done

    echo ""
    echo "[$project_name] Merged: $merged_count branches"

    if [ ${#failed_branches[@]} -gt 0 ]; then
        echo ""
        echo "[$project_name] Failed branches (resolve manually):"
        for branch in "${failed_branches[@]}"; do
            echo "  - $branch"
        done
        return 1
    fi

    return 0
}
