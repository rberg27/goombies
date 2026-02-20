import express from "express";
import { fileURLToPath } from "url";
import { dirname, join } from "path";
import { readFileSync, existsSync, readdirSync, statSync } from "fs";
import { execSync } from "child_process";
import chokidar from "chokidar";
import { createServer } from "http";

const __filename = fileURLToPath(import.meta.url);
const __dirname = dirname(__filename);

const app = express();
const PORT = process.env.PORT || 3333;
const TASK_ID = process.env.TASK_ID;
const PROJECT_DIR = process.env.PROJECT_DIR || process.cwd();

if (!TASK_ID) {
  console.error("ERROR: TASK_ID environment variable required");
  process.exit(1);
}

// Find goombies config
function findGoombilesConfig() {
  const configPath = join(PROJECT_DIR, ".goombies.yaml");
  if (existsSync(configPath)) {
    return configPath;
  }
  return null;
}

// Parse YAML using yq (required by goombies anyway)
function parseYaml(filePath) {
  try {
    const output = execSync(`yq -o=json '.' "${filePath}"`, {
      encoding: "utf8",
    });
    return JSON.parse(output);
  } catch (e) {
    console.error("Failed to parse YAML:", e.message);
    return null;
  }
}

// Get worktree base directory
function getWorktreeBase() {
  const config = parseYaml(findGoombilesConfig());
  if (config?.worktree?.base) {
    return config.worktree.base.replace("~", process.env.HOME);
  }
  return join(process.env.HOME, ".goombies", "worktrees");
}

// Get worker list from config
function getWorkers() {
  const configPath = findGoombilesConfig();
  if (!configPath) return [];

  const config = parseYaml(configPath);
  return config?.workers || [];
}

// Get worktree path for a worker
function getWorktreePath(workerNum, workerName) {
  const base = getWorktreeBase();
  const projectName =
    parseYaml(findGoombilesConfig())?.project?.name || "project";
  return join(base, projectName, `${TASK_ID}-W${workerNum}-${workerName}`);
}

// Check worker status
function getWorkerStatus(worktreePath) {
  if (!existsSync(worktreePath)) {
    return "NOT_STARTED";
  }

  const doneFile = join(worktreePath, ".claude", "DONE");
  if (existsSync(doneFile)) {
    return "DONE";
  }

  // Check if there are uncommitted changes (means actively working)
  try {
    const status = execSync("git status --porcelain", {
      cwd: worktreePath,
      encoding: "utf8",
    });
    if (status.trim()) {
      return "WORKING";
    }
  } catch (e) {
    // Git command failed
  }

  // Check if branch has commits
  try {
    const commits = execSync(
      'git log main..HEAD --oneline 2>/dev/null || echo ""',
      {
        cwd: worktreePath,
        encoding: "utf8",
      },
    );
    if (commits.trim()) {
      return "RUNNING";
    }
  } catch (e) {
    // Git command failed
  }

  return "STARTING";
}

// Get commit history for a worker
function getWorkerCommits(worktreePath) {
  if (!existsSync(worktreePath)) {
    return [];
  }

  try {
    const output = execSync(
      'git log main..HEAD --format="%H|%s|%ar|%an" 2>/dev/null || echo ""',
      { cwd: worktreePath, encoding: "utf8" },
    );

    return output
      .trim()
      .split("\n")
      .filter((line) => line)
      .map((line) => {
        const [hash, message, relativeTime, author] = line.split("|");
        return { hash, message, relativeTime, author };
      });
  } catch (e) {
    return [];
  }
}

// Get uncommitted file count
function getUncommittedCount(worktreePath) {
  if (!existsSync(worktreePath)) {
    return 0;
  }

  try {
    const status = execSync("git status --porcelain", {
      cwd: worktreePath,
      encoding: "utf8",
    });
    return status
      .trim()
      .split("\n")
      .filter((l) => l).length;
  } catch (e) {
    return 0;
  }
}

// Get task context content
function getTaskContext(worktreePath) {
  const contextPath = join(worktreePath, ".claude", "task-context.md");
  if (existsSync(contextPath)) {
    return readFileSync(contextPath, "utf8");
  }
  return null;
}

// Get Linear task metadata
function getTaskMetadata() {
  const cacheFile = `/tmp/${TASK_ID}.json`;
  if (existsSync(cacheFile)) {
    try {
      return JSON.parse(readFileSync(cacheFile, "utf8"));
    } catch (e) {
      return null;
    }
  }
  return null;
}

// Static files
app.use(express.static(join(__dirname, "public")));

// API: Get all worker statuses
app.get("/api/status/:taskId", (req, res) => {
  const workers = getWorkers();
  const statuses = workers.map((worker, index) => {
    const workerNum = index + 1;
    const workerName = worker.name;
    const worktreePath = getWorktreePath(workerNum, workerName);
    const status = getWorkerStatus(worktreePath);
    const commits = getWorkerCommits(worktreePath);
    const uncommitted = getUncommittedCount(worktreePath);

    return {
      workerNum,
      name: workerName,
      status,
      commitCount: commits.length,
      uncommittedCount: uncommitted,
      worktreePath,
    };
  });

  res.json({
    taskId: req.params.taskId,
    projectDir: PROJECT_DIR,
    workers: statuses,
  });
});

// API: Get commits for a specific worker
app.get("/api/workers/:taskId/:workerNum/commits", (req, res) => {
  const workers = getWorkers();
  const workerNum = parseInt(req.params.workerNum);
  const worker = workers[workerNum - 1];

  if (!worker) {
    return res.status(404).json({ error: "Worker not found" });
  }

  const worktreePath = getWorktreePath(workerNum, worker.name);
  const commits = getWorkerCommits(worktreePath);

  res.json({ commits });
});

// API: Get task context for a worker
app.get("/api/workers/:taskId/:workerNum/context", (req, res) => {
  const workers = getWorkers();
  const workerNum = parseInt(req.params.workerNum);
  const worker = workers[workerNum - 1];

  if (!worker) {
    return res.status(404).json({ error: "Worker not found" });
  }

  const worktreePath = getWorktreePath(workerNum, worker.name);
  const context = getTaskContext(worktreePath);

  res.json({ context });
});

// API: Get task metadata
app.get("/api/task/:taskId", (req, res) => {
  const metadata = getTaskMetadata();
  res.json(
    metadata || {
      title: req.params.taskId,
      description: "Task details not available",
    },
  );
});

// SSE: Real-time updates
const clients = new Set();

app.get("/api/events/:taskId", (req, res) => {
  res.setHeader("Content-Type", "text/event-stream");
  res.setHeader("Cache-Control", "no-cache");
  res.setHeader("Connection", "keep-alive");

  clients.add(res);

  // Send initial connection event
  res.write(
    `data: ${JSON.stringify({ type: "connected", taskId: req.params.taskId })}\n\n`,
  );

  req.on("close", () => {
    clients.delete(res);
  });
});

function broadcastUpdate(data) {
  const message = `data: ${JSON.stringify(data)}\n\n`;
  for (const client of clients) {
    client.write(message);
  }
}

// Set up file watching for worker status changes
function setupFileWatcher() {
  const workers = getWorkers();
  const watchPaths = workers.map((worker, index) => {
    const workerNum = index + 1;
    const worktreePath = getWorktreePath(workerNum, worker.name);
    return join(worktreePath, ".claude");
  });

  const watcher = chokidar.watch(watchPaths, {
    ignored: /(^|[\/\\])\../,
    persistent: true,
    ignoreInitial: true,
    depth: 1,
  });

  watcher.on("add", (path) => {
    if (path.endsWith("DONE")) {
      console.log(`Worker completed: ${path}`);
      broadcastUpdate({ type: "worker_done", path });
    }
  });

  watcher.on("change", (path) => {
    if (path.includes("task-context.md")) {
      broadcastUpdate({ type: "context_updated", path });
    }
  });

  // Also watch git directories for commit updates
  const gitWatchPaths = workers.map((worker, index) => {
    const workerNum = index + 1;
    const worktreePath = getWorktreePath(workerNum, worker.name);
    return join(worktreePath, ".git");
  });

  const gitWatcher = chokidar.watch(gitWatchPaths, {
    ignored: /(^|[\/\\])\../,
    persistent: true,
    ignoreInitial: true,
    depth: 2,
  });

  gitWatcher.on("change", (path) => {
    if (path.includes("HEAD") || path.includes("refs")) {
      broadcastUpdate({ type: "git_updated", path });
    }
  });
}

// Start server
const server = createServer(app);

server.listen(PORT, () => {
  console.log(`
╔═══════════════════════════════════════════════════════════╗
║  GOOMBIES DASHBOARD                                       ║
╠═══════════════════════════════════════════════════════════╣
║  Task: ${TASK_ID.padEnd(50)}║
║  Project: ${PROJECT_DIR.slice(-47).padEnd(47)}║
║  URL: http://localhost:${PORT}                              ║
╚═══════════════════════════════════════════════════════════╝
`);

  setupFileWatcher();
});
