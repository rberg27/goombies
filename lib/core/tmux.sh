#!/bin/bash
# Goombies Tmux Session Management
# Creates and manages tmux sessions for parallel workers

# Get session name for a task
get_session_name() {
    local task_id="$1"
    echo "dev-${task_id}"
}

# Check if tmux session exists
session_exists() {
    local session="$1"
    tmux has-session -t "$session" 2>/dev/null
}

# Check if a task is currently running (session exists with active workers)
is_task_running() {
    local task_id="$1"
    local session
    session=$(get_session_name "$task_id")
    session_exists "$session"
}

# Kill a tmux session
kill_session() {
    local session="$1"
    if session_exists "$session"; then
        echo "Killing existing session: $session"
        tmux kill-session -t "$session"
        return 0
    fi
    return 1
}

# Create new tmux session with monitor window
create_session() {
    local session="$1"
    local task_id="$2"
    local goombies_bin="${GOOMBIES_BIN:-goombies}"

    # Kill existing session
    kill_session "$session" || true

    echo "Creating tmux session: $session"
    tmux new-session -d -s "$session" -n "monitor"

    # Start status monitor in first window
    tmux send-keys -t "$session:monitor" "$goombies_bin check $task_id --watch" C-m
}

# Create a window for a worker
create_worker_window() {
    local session="$1"
    local worker_name="$2"
    local worktree_path="$3"

    tmux new-window -t "$session" -n "$worker_name" -c "$worktree_path"
}

# Launch Claude Code in a worker window
launch_claude_in_window() {
    local session="$1"
    local worker_name="$2"
    local worktree_path="$3"
    local prompt="$4"

    # Escape the prompt for shell
    local escaped_prompt
    escaped_prompt=$(printf '%s' "$prompt" | sed "s/'/'\\\\''/g")

    tmux send-keys -t "$session:$worker_name" "cd '$worktree_path' && claude --dangerously-skip-permissions '$escaped_prompt'" C-m
}

# Generate prompt for a worker
generate_worker_prompt() {
    local worker_name="$1"
    local is_continuous="$2"

    if [ "$is_continuous" = "true" ]; then
        echo "Read .claude/task-context.md and execute your role. Keep services running indefinitely."
    else
        echo "Read .claude/task-context.md and complete your assigned scope. Commit changes and touch .claude/DONE when finished."
    fi
}

# Print tmux navigation help
print_tmux_help() {
    local session="$1"
    local worker_count="$2"

    echo ""
    echo "Quick commands:"
    echo "  tmux attach -t $session              # Attach to session"
    echo "  tmux select-window -t $session:0     # Go to monitor"
    for ((i=1; i<=worker_count; i++)); do
        echo "  tmux select-window -t $session:$i     # Go to worker $i"
    done
    echo ""
    echo "tmux navigation:"
    echo "  Ctrl-b 0-$worker_count  = Switch to window by number"
    echo "  Ctrl-b n    = Next window"
    echo "  Ctrl-b p    = Previous window"
    echo "  Ctrl-b d    = Detach from session"
}

# Attach to a session
attach_session() {
    local session="$1"
    if session_exists "$session"; then
        tmux attach -t "$session"
        return 0
    else
        echo "Session not found: $session"
        return 1
    fi
}
