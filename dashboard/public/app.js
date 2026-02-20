// Goombies Dashboard Client

const TASK_ID =
  new URLSearchParams(window.location.search).get("task") ||
  window.location.pathname.split("/").pop() ||
  "unknown";

let selectedWorker = null;
let eventSource = null;

// Status colors and icons
const STATUS_CONFIG = {
  DONE: { color: "#22c55e", icon: "✓", label: "Done" },
  WORKING: { color: "#eab308", icon: "⚡", label: "Working" },
  RUNNING: { color: "#3b82f6", icon: "●", label: "Running" },
  STARTING: { color: "#8b5cf6", icon: "◐", label: "Starting" },
  NOT_STARTED: { color: "#6b7280", icon: "○", label: "Not Started" },
};

// Theme management
function initTheme() {
  const saved = localStorage.getItem("goombies-theme");
  const prefersDark = window.matchMedia("(prefers-color-scheme: dark)").matches;
  const theme = saved || (prefersDark ? "dark" : "light");
  document.body.classList.toggle("light-theme", theme === "light");
  updateThemeButton(theme);
}

function toggleTheme() {
  const isLight = document.body.classList.toggle("light-theme");
  const theme = isLight ? "light" : "dark";
  localStorage.setItem("goombies-theme", theme);
  updateThemeButton(theme);
}

function updateThemeButton(theme) {
  const btn = document.getElementById("theme-toggle");
  btn.textContent = theme === "light" ? "☀️" : "🌙";
}

// Fetch task metadata
async function fetchTaskInfo() {
  try {
    const res = await fetch(`/api/task/${TASK_ID}`);
    const data = await res.json();
    const taskInfo = document.getElementById("task-info");
    taskInfo.textContent = `${TASK_ID}: ${data.title || "Unknown Task"}`;
  } catch (e) {
    console.error("Failed to fetch task info:", e);
  }
}

// Fetch all worker statuses
async function fetchWorkerStatuses() {
  try {
    const res = await fetch(`/api/status/${TASK_ID}`);
    const data = await res.json();
    renderWorkerGrid(data.workers);
    updateLastUpdate();
  } catch (e) {
    console.error("Failed to fetch worker statuses:", e);
  }
}

// Render worker cards
function renderWorkerGrid(workers) {
  const grid = document.getElementById("workers-grid");
  grid.innerHTML = workers
    .map((worker) => {
      const config = STATUS_CONFIG[worker.status] || STATUS_CONFIG.NOT_STARTED;
      const isSelected = selectedWorker === worker.workerNum;

      return `
      <div class="worker-card ${isSelected ? "selected" : ""}"
           data-worker="${worker.workerNum}"
           onclick="selectWorker(${worker.workerNum})">
        <div class="worker-header">
          <span class="worker-name">W${worker.workerNum}: ${worker.name}</span>
        </div>
        <div class="worker-status" style="color: ${config.color}">
          <span class="status-icon">${config.icon}</span>
          <span class="status-label">${config.label}</span>
        </div>
        <div class="worker-stats">
          <span class="stat">${worker.commitCount} commit${worker.commitCount !== 1 ? "s" : ""}</span>
          ${
            worker.uncommittedCount > 0
              ? `<span class="stat uncommitted">${worker.uncommittedCount} uncommitted</span>`
              : ""
          }
        </div>
      </div>
    `;
    })
    .join("");
}

// Select a worker and show details
async function selectWorker(workerNum) {
  selectedWorker = workerNum;

  // Update card selection
  document.querySelectorAll(".worker-card").forEach((card) => {
    card.classList.toggle(
      "selected",
      parseInt(card.dataset.worker) === workerNum,
    );
  });

  // Fetch commits and context
  const [commitsRes, contextRes] = await Promise.all([
    fetch(`/api/workers/${TASK_ID}/${workerNum}/commits`),
    fetch(`/api/workers/${TASK_ID}/${workerNum}/context`),
  ]);

  const { commits } = await commitsRes.json();
  const { context } = await contextRes.json();

  renderWorkerDetail(workerNum, commits, context);
}

// Render worker detail panel
function renderWorkerDetail(workerNum, commits, context) {
  const detail = document.getElementById("worker-detail");

  const commitsHtml =
    commits.length > 0
      ? commits
          .map(
            (c) => `
        <div class="commit">
          <span class="commit-hash">${c.hash.slice(0, 7)}</span>
          <span class="commit-message">${escapeHtml(c.message)}</span>
          <span class="commit-time">${c.relativeTime}</span>
        </div>
      `,
          )
          .join("")
      : '<p class="no-commits">No commits yet</p>';

  detail.innerHTML = `
    <div class="detail-row">
      <label>Worker:</label>
      <span>W${workerNum}</span>
    </div>

    <div class="detail-section">
      <h3>Commits (${commits.length})</h3>
      <div class="commits-list">
        ${commitsHtml}
      </div>
    </div>

    <div class="detail-section">
      <details class="context-details" ${context ? "open" : ""}>
        <summary>System Prompt (task-context.md)</summary>
        <pre class="context-content">${context ? escapeHtml(context) : "No context file found"}</pre>
      </details>
    </div>
  `;
}

// Escape HTML to prevent XSS
function escapeHtml(text) {
  const div = document.createElement("div");
  div.textContent = text;
  return div.innerHTML;
}

// Update last update timestamp
function updateLastUpdate() {
  const el = document.getElementById("last-update");
  el.textContent = `Last updated: ${new Date().toLocaleTimeString()}`;
}

// Set up Server-Sent Events for real-time updates
function setupSSE() {
  if (eventSource) {
    eventSource.close();
  }

  eventSource = new EventSource(`/api/events/${TASK_ID}`);

  eventSource.onopen = () => {
    const status = document.getElementById("connection-status");
    status.textContent = "● Connected";
    status.className = "connection-status connected";
  };

  eventSource.onerror = () => {
    const status = document.getElementById("connection-status");
    status.textContent = "● Disconnected";
    status.className = "connection-status disconnected";

    // Reconnect after 3 seconds
    setTimeout(setupSSE, 3000);
  };

  eventSource.onmessage = (event) => {
    const data = JSON.parse(event.data);

    switch (data.type) {
      case "worker_done":
      case "git_updated":
      case "context_updated":
        // Refresh worker statuses
        fetchWorkerStatuses();
        // If we have a selected worker, refresh its details
        if (selectedWorker) {
          selectWorker(selectedWorker);
        }
        break;
    }
  };
}

// Preview iframe management
function initPreview() {
  const urlInput = document.getElementById("preview-url");
  const refreshBtn = document.getElementById("refresh-preview");
  const iframe = document.getElementById("preview-iframe");

  // Default to localhost:3000
  const savedUrl =
    localStorage.getItem("goombies-preview-url") || "http://localhost:3000";
  urlInput.value = savedUrl;

  function loadPreview() {
    const url = urlInput.value.trim();
    if (url) {
      iframe.src = url;
      localStorage.setItem("goombies-preview-url", url);
    }
  }

  urlInput.addEventListener("keydown", (e) => {
    if (e.key === "Enter") {
      loadPreview();
    }
  });

  refreshBtn.addEventListener("click", () => {
    iframe.src = iframe.src; // Force reload
  });

  // Load initial preview
  loadPreview();
}

// Initialize
document.addEventListener("DOMContentLoaded", () => {
  initTheme();
  fetchTaskInfo();
  fetchWorkerStatuses();
  setupSSE();
  initPreview();

  // Set up theme toggle
  document
    .getElementById("theme-toggle")
    .addEventListener("click", toggleTheme);

  // Poll for updates every 10 seconds as backup
  setInterval(fetchWorkerStatuses, 10000);
});

// Expose selectWorker globally for onclick handlers
window.selectWorker = selectWorker;
