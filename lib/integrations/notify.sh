#!/bin/bash
# Goombies Notifications
# Send notifications when workers complete

# Check if terminal-notifier is available (macOS)
has_terminal_notifier() {
    command -v terminal-notifier &> /dev/null
}

# Check if notify-send is available (Linux)
has_notify_send() {
    command -v notify-send &> /dev/null
}

# Send desktop notification
send_notification() {
    local title="$1"
    local message="$2"
    local sound="${3:-default}"

    if has_terminal_notifier; then
        terminal-notifier -title "$title" -message "$message" -sound "$sound" -group "goombies"
    elif has_notify_send; then
        notify-send "$title" "$message"
    else
        # Fallback: just echo
        echo ""
        echo "=== NOTIFICATION ==="
        echo "$title: $message"
        echo "===================="
    fi
}

# Notify when all workers complete
notify_workers_complete() {
    local task_id="$1"
    send_notification "Goombies" "All workers for $task_id have completed!" "Glass"
}

# Notify when a specific worker completes
notify_worker_done() {
    local task_id="$1"
    local worker_name="$2"
    send_notification "Goombies" "Worker $worker_name completed for $task_id" "Pop"
}

# Notify on error
notify_error() {
    local task_id="$1"
    local message="$2"
    send_notification "Goombies Error" "$message" "Basso"
}

# Send email notification (if configured)
send_email_notification() {
    local to="$1"
    local subject="$2"
    local body="$3"

    # Check for mail command
    if ! command -v mail &> /dev/null; then
        echo "WARNING: 'mail' command not available, skipping email notification"
        return 1
    fi

    echo "$body" | mail -s "$subject" "$to"
}
