#!/bin/bash
# Goombies Linear Integration
# Fetch task details from Linear API

# Get Linear API key
get_linear_api_key() {
    local key="${LINEAR_API_KEY:-}"
    if [ -z "$key" ] && [ -f ~/.config/linear/api_key ]; then
        key=$(cat ~/.config/linear/api_key)
    fi
    echo "$key"
}

# Check if Linear is configured
check_linear_config() {
    local key
    key=$(get_linear_api_key)
    if [ -z "$key" ]; then
        echo "ERROR: LINEAR_API_KEY not set and ~/.config/linear/api_key not found"
        echo ""
        echo "To fix, either:"
        echo "  export LINEAR_API_KEY=your_api_key"
        echo "  OR"
        echo "  mkdir -p ~/.config/linear && echo 'your_api_key' > ~/.config/linear/api_key"
        return 1
    fi
    return 0
}

# Parse task ID into team key and number
parse_task_id() {
    local task_id="$1"
    local team_key
    local issue_num

    team_key=$(echo "$task_id" | sed 's/-[0-9]*$//')
    issue_num=$(echo "$task_id" | sed 's/^[A-Z]*-//')

    echo "$team_key $issue_num"
}

# Fetch task from Linear
fetch_linear_task() {
    local task_id="$1"
    local output_file="${2:-/tmp/${task_id}.json}"

    check_linear_config || return 1

    local api_key
    api_key=$(get_linear_api_key)

    # Parse task ID
    local parsed
    parsed=$(parse_task_id "$task_id")
    local team_key
    team_key=$(echo "$parsed" | cut -d' ' -f1)
    local issue_num
    issue_num=$(echo "$parsed" | cut -d' ' -f2)

    echo "Fetching Linear task: $task_id"

    # Build GraphQL query
    local query
    query=$(cat <<EOF
{
  "query": "query GetIssueByIdentifier { issues(filter: { number: { eq: $issue_num }, team: { key: { eq: \"$team_key\" } } }, first: 1) { nodes { id identifier title description priority priorityLabel state { id name } labels { nodes { id name } } parent { id identifier title } children { nodes { id identifier title state { name } } } assignee { id name email } team { id name key } } } }"
}
EOF
)

    local response
    response=$(curl -s -X POST https://api.linear.app/graphql \
        -H "Authorization: $api_key" \
        -H "Content-Type: application/json" \
        -d "$query")

    # Check for errors
    if echo "$response" | jq -e '.errors' > /dev/null 2>&1; then
        echo "ERROR: Linear API returned errors:"
        echo "$response" | jq '.errors'
        return 1
    fi

    # Extract the issue
    local issue
    issue=$(echo "$response" | jq '.data.issues.nodes[0]')

    if [ "$issue" == "null" ] || [ -z "$issue" ]; then
        echo "ERROR: Task $task_id not found in Linear"
        return 1
    fi

    # Save to output file
    echo "$issue" | jq '.' > "$output_file"

    echo "Task details saved to: $output_file"
    return 0
}

# Get task title from JSON
get_task_title() {
    local json_file="$1"
    jq -r '.title // "Unknown Task"' "$json_file"
}

# Get task description from JSON
get_task_description() {
    local json_file="$1"
    jq -r '.description // "No description"' "$json_file"
}

# Get task priority from JSON
get_task_priority() {
    local json_file="$1"
    jq -r '.priorityLabel // "Medium"' "$json_file"
}

# Get task labels from JSON
get_task_labels() {
    local json_file="$1"
    jq -r '[.labels.nodes[].name] | join(", ") // "none"' "$json_file"
}

# Print task summary
print_task_summary() {
    local json_file="$1"

    echo "Summary:"
    echo "  Title: $(get_task_title "$json_file")"
    echo "  State: $(jq -r '.state.name // "unknown"' "$json_file")"
    echo "  Priority: $(get_task_priority "$json_file")"
    echo "  Labels: $(get_task_labels "$json_file")"
}
