const path = require("node:path");
const fs = require("node:fs");
const fsp = require("node:fs/promises");
const crypto = require("node:crypto");
const { spawn } = require("node:child_process");
const { app, BrowserWindow, Menu, shell, utilityProcess } = require("electron");

app.setName("PHASESHIFT");
app.setAppUserModelId("com.phaseshift.dj");

if (process.argv.includes("--phaseshift-smoke-test") && process.env.PHASESHIFT_SMOKE_TEST_USER_DATA) {
  const smokeTestUserData = path.resolve(process.env.PHASESHIFT_SMOKE_TEST_USER_DATA);
  fs.mkdirSync(smokeTestUserData, { recursive: true });
  app.setPath("userData", smokeTestUserData);
}

let mainWindow = null;
let setupWindow = null;
let localService = null;
let aiService = null;
let aiServiceUrl = null;
let aiSessionToken = null;
let serviceUrl = null;
let localBootToken = null;
let isQuitting = false;
let startupError = null;

function pulseGridRoot() {
  return app.isPackaged
    ? path.join(process.resourcesPath, "pulsegrid")
    : path.resolve(__dirname, "..", "vendor", "pulsegrid");
}

function waitForServiceReady(child, timeoutMs = 25000) {
  return new Promise((resolve, reject) => {
    let output = "";
    let errors = "";
    let settled = false;

    const finish = (error, url) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      if (error) reject(error);
      else resolve(url);
    };

    const inspectOutput = (chunk) => {
      output = (output + chunk.toString()).slice(-12000);
      const match = output.match(/PULSEGRID ready at (http:\/\/127\.0\.0\.1:\d+\/digital-mixer\/)/);
      if (match) finish(null, match[1]);
    };

    const timer = setTimeout(() => {
      child.kill();
      finish(new Error(
        `The local DJ service did not start within ${Math.round(timeoutMs / 1000)} seconds.\n\n${errors.slice(-5000)}`,
      ));
    }, timeoutMs);

    if (child.stdout) child.stdout.on("data", inspectOutput);
    if (child.stderr) {
      child.stderr.on("data", (chunk) => {
        errors = (errors + chunk.toString()).slice(-12000);
      });
    }
    child.once("exit", (code) => {
      finish(new Error(`The local DJ service exited during startup (code ${code}).\n\n${errors.slice(-5000)}`));
    });
  });
}

async function prepareCleanUpdate() {
  const configurationPath = path.join(app.getPath("userData"), "analysis-runtime.json");
  let configuration;
  try {
    configuration = JSON.parse((await fsp.readFile(configurationPath, "utf8")).replace(/^\uFEFF/, ""));
  } catch (error) {
    if (error.code === "ENOENT") return;
    throw new Error(`Cannot safely read PHASESHIFT storage settings: ${error.message}`);
  }
  if (configuration.appVersion === app.getVersion() && configuration.cleanupComplete === true) return;
  // Older 0.1 installations used Electron userData/library-data and have no managed-root metadata.
  // Leave them untouched and allow the desktop app to continue in legacy mode until setup migrates them.
  if (!configuration.storageRoot && !configuration.managedRoot) return;
  const storageRoot = String(configuration.storageRoot || "");
  const managedRoot = String(configuration.managedRoot || "");
  if (!storageRoot || !path.isAbsolute(storageRoot)) throw new Error("Update cleanup refused: saved storage location is invalid. No data was deleted.");
  const expectedManagedRoot = path.resolve(storageRoot, "PHASESHIFT");
  if (path.resolve(managedRoot) !== expectedManagedRoot || path.resolve(storageRoot) === expectedManagedRoot) throw new Error("Update cleanup refused: managed-folder boundary is invalid. No data was deleted.");
  let rootStat;
  try { rootStat = await fsp.lstat(storageRoot); } catch { throw new Error(`Saved storage location unavailable: ${storageRoot}. Reconnect it; nothing was cleaned.`); }
  if (!rootStat.isDirectory() || rootStat.isSymbolicLink()) throw new Error("Update cleanup refused: storage location is not a normal directory.");
  let managedStat = null;
  try {
    managedStat = await fsp.lstat(expectedManagedRoot);
  } catch (error) {
    if (error.code !== "ENOENT") throw new Error(`Could not inspect previous managed folder: ${error.message}`);
  }
  if (!managedStat) {
    // The selected managed folder may have been removed between installs.
    // Recreate its ownership marker before the library service can create
    // library-data, otherwise the setup wizard will correctly reject it as
    // an unowned pre-existing folder.
    await fsp.mkdir(expectedManagedRoot, { recursive: false });
    await fsp.writeFile(
      path.join(expectedManagedRoot, ".phaseshift-managed-root"),
      "PHASESHIFT managed data root v1\n",
      "utf8",
    );
  }
  if (managedStat) {
    if (managedStat.isSymbolicLink() || !managedStat.isDirectory()) throw new Error("Update cleanup refused: managed folder is a link or not a normal directory.");
    const ownershipMarker = path.join(expectedManagedRoot, ".phaseshift-managed-root");
    let markerStat;
    try {
      markerStat = await fsp.lstat(ownershipMarker);
    } catch (error) {
      throw new Error(`Update cleanup refused: PHASESHIFT ownership marker is missing or unreadable. No files were deleted. ${error.message}`);
    }
    if (!markerStat.isFile() || markerStat.isSymbolicLink()) throw new Error("Update cleanup refused: PHASESHIFT ownership marker is invalid. No files were deleted.");
    const markerContents = await fsp.readFile(ownershipMarker, "utf8");
    if (markerContents !== "PHASESHIFT managed data root v1\n") throw new Error("Update cleanup refused: PHASESHIFT ownership marker is not valid. No files were deleted.");

    // Only the rebuildable AI environment is disposable during an app update.
    // library-data contains user-imported audio, analysis and crates and must survive updates.
    for (const directoryName of ["AI"]) {
      const managedDirectory = path.join(expectedManagedRoot, directoryName);
      let directoryStat;
      try {
        directoryStat = await fsp.lstat(managedDirectory);
      } catch (error) {
        if (error.code === "ENOENT") continue;
        throw new Error(`Could not inspect managed folder ${directoryName}: ${error.message}`);
      }
      if (directoryStat.isSymbolicLink() || !directoryStat.isDirectory()) {
        throw new Error(`Update cleanup refused: managed folder ${directoryName} is a link or not a normal directory.`);
      }
      await fsp.rm(managedDirectory, { recursive: true, force: false, maxRetries: 2, retryDelay: 200 });
    }
  }
  const pointer = { storageRoot: path.resolve(storageRoot), managedRoot: expectedManagedRoot, appVersion: app.getVersion(), setupRequired: true, cleanupComplete: true, updatedAt: new Date().toISOString() };
  await fsp.mkdir(path.dirname(configurationPath), { recursive: true });
  const tempPath = `${configurationPath}.tmp`;
  await fsp.writeFile(tempPath, JSON.stringify(pointer, null, 2), "utf8");
  await fsp.rename(tempPath, configurationPath);
}

async function readAnalysisRuntimeEnvironment() {
  const configurationPath = path.join(app.getPath("userData"), "analysis-runtime.json");
  let configuration;
  try {
    const configurationText = (await fsp.readFile(configurationPath, "utf8")).replace(/^\uFEFF/, "");
    configuration = JSON.parse(configurationText);
  } catch (error) {
    if (error.code === "ENOENT") return {};
    throw new Error(`The PHASESHIFT runtime configuration could not be read: ${error.message}`);
  }

  // A pre-managed 0.1 configuration has no selected storage root. Keep its existing
  // userData/library-data working until the user explicitly completes storage setup.
  if (!configuration.storageRoot && !configuration.managedRoot) return {};

  if (configuration.setupRequired === true) {
    // Keep the manual DJ/library service available while the optional analysis
    // environment is being reinstalled. Use only the already-selected managed
    // drive; never fall back to C: for a configured installation.
    const pendingDataDirectory = String(
      configuration.dataDirectory || path.join(String(configuration.managedRoot || ""), "library-data"),
    );
    if (!configuration.storageRoot || !path.isAbsolute(String(configuration.storageRoot)) ||
        !configuration.managedRoot || !path.isAbsolute(String(configuration.managedRoot)) ||
        !pendingDataDirectory || !path.isAbsolute(pendingDataDirectory)) {
      throw new Error("PHASESHIFT has an invalid saved storage location. Repair storage setup before continuing.");
    }
    const resolvedStorageRoot = path.resolve(String(configuration.storageRoot));
    const resolvedManagedRoot = path.resolve(String(configuration.managedRoot));
    if (path.resolve(pendingDataDirectory) !== path.join(resolvedManagedRoot, "library-data") ||
        path.resolve(resolvedManagedRoot) !== path.join(resolvedStorageRoot, "PHASESHIFT")) {
      throw new Error("PHASESHIFT storage settings do not match the selected managed folder. No fallback location will be used.");
    }
    await fsp.mkdir(pendingDataDirectory, { recursive: true });
    return {
      PHASESHIFT_DATA_DIR: pendingDataDirectory,
      PULSEGRID_DATA_DIR: pendingDataDirectory,
    };
  }

  const configuredDataDirectory = String(configuration.dataDirectory || "");
  const isWindowsRootRelative = /^[\\/](?![\\/])/.test(configuredDataDirectory);
  if (!configuredDataDirectory || !path.isAbsolute(configuredDataDirectory) || isWindowsRootRelative) {
    throw new Error("PHASESHIFT has a saved storage configuration that is invalid. Run storage setup again; the app will not use C: as a substitute.");
  }
  if (!fs.existsSync(configuredDataDirectory) || !fs.statSync(configuredDataDirectory).isDirectory()) {
    throw new Error(`The configured PHASESHIFT storage location is unavailable: ${configuredDataDirectory}. Reconnect that drive and restart. PHASESHIFT will not fall back to C:.`);
  }

  const runtimeEnvironment = {
    PHASESHIFT_DATA_DIR: configuredDataDirectory,
    PULSEGRID_DATA_DIR: configuredDataDirectory,
  };
  const pythonExecutable = String(configuration.pythonExecutable || "");
  if (pythonExecutable) {
    if (!path.isAbsolute(pythonExecutable) || !fs.existsSync(pythonExecutable)) {
      throw new Error(`The configured PHASESHIFT Python environment is missing: ${pythonExecutable}. Repair analysis setup on the selected drive.`);
    }
    const ffmpegDirectory = String(configuration.ffmpegDirectory || "");
    const aiHome = String(configuration.aiHome || "");
    const modelDirectory = String(configuration.modelDirectory || "");
    const cacheDirectory = String(configuration.cacheDirectory || "");
    const tempDirectory = String(configuration.tempDirectory || "");
    const pathEntries = ffmpegDirectory && fs.existsSync(ffmpegDirectory)
      ? [ffmpegDirectory, process.env.PATH || ""]
      : [process.env.PATH || ""];
    Object.assign(runtimeEnvironment, {
      PULSEGRID_PYTHON: pythonExecutable,
      PHASESHIFT_AI_PYTHON: String(configuration.aiPython || pythonExecutable),
      PATH: pathEntries.filter(Boolean).join(path.delimiter),
    });
    for (const [label, directory] of [["AI runtime", aiHome], ["model", modelDirectory], ["cache", cacheDirectory], ["temporary", tempDirectory]]) {
      if (!directory || !path.isAbsolute(directory) || !fs.existsSync(directory)) {
        throw new Error(`The configured PHASESHIFT ${label} folder is unavailable: ${directory || "(not configured)"}. Repair setup on the selected drive.`);
      }
    }
    runtimeEnvironment.PHASESHIFT_AI_HOME = aiHome;
    runtimeEnvironment.PHASESHIFT_MODELS_DIR = modelDirectory;
    runtimeEnvironment.HF_HOME = path.join(aiHome, "cache", "huggingface");
    runtimeEnvironment.TORCH_HOME = path.join(aiHome, "cache", "torch");
    runtimeEnvironment.XDG_CACHE_HOME = cacheDirectory;
    runtimeEnvironment.PIP_CACHE_DIR = path.join(cacheDirectory, "pip");
    runtimeEnvironment.UV_CACHE_DIR = path.join(cacheDirectory, "uv");
    runtimeEnvironment.TEMP = tempDirectory;
    runtimeEnvironment.TMP = tempDirectory;
  }
  return runtimeEnvironment;
}

function launchAnalysisSetup() {
  if (process.platform !== "win32") return;
  if (setupWindow && !setupWindow.isDestroyed()) {
    setupWindow.focus();
    return;
  }

  const scriptPath = app.isPackaged
    ? path.join(process.resourcesPath, "tools", "setup-analysis-windows.ps1")
    : path.resolve(__dirname, "..", "scripts", "setup-analysis-windows.ps1");
  const aiRoot = app.isPackaged
    ? path.join(process.resourcesPath, "phaseshift-ai")
    : path.resolve(__dirname, "..", "vendor", "phaseshift-ai");

  setupWindow = new BrowserWindow({
    title: "PHASESHIFT — Track Analysis Setup",
    width: 820,
    height: 620,
    minWidth: 620,
    minHeight: 420,
    parent: mainWindow && !mainWindow.isDestroyed() ? mainWindow : undefined,
    modal: false,
    backgroundColor: "#0b0f12",
    autoHideMenuBar: true,
    webPreferences: {
      additionalArguments: [`--phaseshift-version=${app.getVersion()}`],
      preload: path.join(__dirname, "preload.cjs"),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  });
  setupWindow.on("closed", () => { setupWindow = null; });
  setupWindow.webContents.once("did-finish-load", () => {
  const sendSetupEvent = (channel, payload) => {
    if (setupWindow && !setupWindow.isDestroyed()) {
      setupWindow.webContents.send(channel, payload);
    }
  };

  if (!fs.existsSync(scriptPath)) {
    sendSetupEvent("phaseshift:setup-status", {
      state: "error",
      message: `The setup script is missing: ${scriptPath}`,
    });
    return;
  }
  if (!fs.existsSync(path.join(aiRoot, "pyproject.toml"))) {
    sendSetupEvent("phaseshift:setup-status", {
      state: "error",
      message: `The PHASESHIFT-AI files are missing: ${aiRoot}`,
    });
    return;
  }

  const args = [
    "-NoLogo", "-NoProfile", "-NonInteractive",
    "-ExecutionPolicy", "Bypass",
    "-File", scriptPath,
    "-AppDataPath", app.getPath("userData"),
    "-PulseGridRoot", pulseGridRoot(),
    "-AiRoot", aiRoot,
    "-AppVersion", app.getVersion(),
  ];

  sendSetupEvent("phaseshift:setup-status", {
    state: "running",
    message: "Starting the local track-analysis setup…",
  });

  const child = spawn("powershell.exe", args, {
    cwd: app.getPath("userData"),
    windowsHide: true,
    stdio: ["ignore", "pipe", "pipe"],
    env: { ...process.env, PHASESHIFT_SETUP_GUI: "1" },
  });

  const forwardOutput = (chunk, stream) => {
    const value = chunk.toString();
    sendSetupEvent("phaseshift:setup-output", { text: value, stream });
  };
  child.stdout.on("data", (chunk) => forwardOutput(chunk, "stdout"));
  child.stderr.on("data", (chunk) => forwardOutput(chunk, "stderr"));
  child.once("error", (error) => {
    sendSetupEvent("phaseshift:setup-status", {
      state: "error",
      message: `Windows could not start PowerShell: ${error.message}`,
    });
  });
  child.once("exit", (code, signal) => {
    const success = code === 0;
    sendSetupEvent("phaseshift:setup-status", {
      state: success ? "success" : "error",
      message: success
        ? "Setup process finished. Restart PHASESHIFT to load the analysis service."
        : `Setup process ended with exit code ${code === null ? "unknown" : code}${signal ? ` (signal ${signal})` : ""}. Review the output above.`,
    });
  });
  });
  setupWindow.loadFile(path.join(__dirname, "setup.html")).catch((error) => {
    console.error("Could not load the PHASESHIFT setup window:", error);
  });
}

async function startAiService(dataDirectory, analysisEnvironment) {
  const pythonExecutable = analysisEnvironment.PHASESHIFT_AI_PYTHON;
  if (!pythonExecutable || !fs.existsSync(pythonExecutable)) {
    console.warn("PHASESHIFT-AI is not installed yet. Run Tools > Set up / repair track analysis, then restart PHASESHIFT.");
    return null;
  }

  aiSessionToken = crypto.randomBytes(32).toString("hex");
  const libraryRoot = path.join(dataDirectory, "library");
  const child = spawn(pythonExecutable, ["-m", "phaseshift_ai", "--host", "127.0.0.1", "--port", "0"], {
    cwd: app.getPath("userData"),
    windowsHide: true,
    stdio: ["ignore", "pipe", "pipe"],
    env: {
      ...process.env,
      ...analysisEnvironment,
      PHASESHIFT_AI_TOKEN: aiSessionToken,
      PHASESHIFT_LIBRARY_ROOT: libraryRoot,
    },
  });
  aiService = child;

  try {
    aiServiceUrl = await new Promise((resolve, reject) => {
      let output = "";
      let errors = "";
      let settled = false;
      const finish = (error, url) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        if (error) reject(error);
        else resolve(url);
      };
      const inspect = (chunk) => {
        output = (output + chunk.toString()).slice(-12000);
        const match = output.match(/Uvicorn running on http:\/\/127\.0\.0\.1:(\d+)/i);
        if (match) finish(null, `http://127.0.0.1:${match[1]}`);
      };
      const timer = setTimeout(() => finish(new Error(`PHASESHIFT-AI did not start. ${errors.slice(-3000)}`)), 30000);
      child.stdout.on("data", inspect);
      child.stderr.on("data", (chunk) => {
        errors = (errors + chunk.toString()).slice(-12000);
        inspect(chunk);
      });
      child.once("error", (error) => finish(error));
      child.once("exit", (code) => finish(new Error(`PHASESHIFT-AI exited during startup (code ${code}). ${errors.slice(-3000)}`)));
    });
    const health = await fetch(`${aiServiceUrl}/api/v1/health`, {
      headers: { authorization: `Bearer ${aiSessionToken}` },
      signal: AbortSignal.timeout(5000),
    });
    if (!health.ok) throw new Error(`PHASESHIFT-AI health check failed (${health.status}).`);
    console.log(`PHASESHIFT-AI ready at ${aiServiceUrl}`);
    child.once("exit", (code) => {
      if (!isQuitting) console.warn(`PHASESHIFT-AI stopped (code ${code}). AI analysis will be unavailable until PHASESHIFT is restarted.`);
      aiServiceUrl = null;
    });
    return aiServiceUrl;
  } catch (error) {
    console.warn("PHASESHIFT-AI could not start. Manual DJ operation remains available:", error.message);
    child.kill();
    aiService = null;
    aiServiceUrl = null;
    aiSessionToken = null;
    return null;
  }
}


async function startLocalService() {
  const root = pulseGridRoot();
  const serverPath = path.join(root, "digital-mixer", "server.mjs");
  const sessionToken = crypto.randomBytes(32).toString("hex");
  localBootToken = sessionToken;
  const analysisEnvironment = await readAnalysisRuntimeEnvironment();
  const legacyDataDirectory = path.join(app.getPath("userData"), "library-data");
  const dataDirectory = analysisEnvironment.PHASESHIFT_DATA_DIR || legacyDataDirectory;
  await startAiService(dataDirectory, analysisEnvironment);

  localService = utilityProcess.fork(serverPath, [], {
    cwd: root,
    serviceName: "PHASESHIFT local DJ and library service",
    stdio: "pipe",
    env: {
      ...process.env,
      ...analysisEnvironment,
      PHASESHIFT_DESKTOP: "1",
      PULSEGRID_HOST: "127.0.0.1",
      PULSEGRID_PORT: "0",
      PULSEGRID_DATA_DIR: dataDirectory,
      PULSEGRID_SESSION_TOKEN: sessionToken,
      PULSEGRID_BOOT_TOKEN: sessionToken,
      PHASESHIFT_AI_URL: aiServiceUrl || "",
      PHASESHIFT_AI_TOKEN: aiSessionToken || "",
    },
  });

  serviceUrl = await waitForServiceReady(localService);
  localService.on("exit", (code) => {
    if (isQuitting || !mainWindow || mainWindow.isDestroyed()) return;
    mainWindow.loadURL(errorPage(
      "The local DJ service stopped",
      `PHASESHIFT's local library and audio service exited (code ${code}). Close and restart PHASESHIFT.`,
    ));
  });
  return serviceUrl;
}

async function runDesktopSmokeTest() {
  if (!app.isPackaged) {
    throw new Error("The desktop smoke test must run against the installed package.");
  }
  const analysisSetupScript = path.join(process.resourcesPath, "tools", "setup-analysis-windows.ps1");
  if (!fs.existsSync(analysisSetupScript)) {
    throw new Error("The optional track-analysis setup script was not packaged with the installer.");
  }

  await startLocalService();

  const pageResponse = await fetch(serviceUrl, { cache: "no-store" });
  const html = await pageResponse.text();
  if (!pageResponse.ok || !html.includes("PHASESHIFT")) {
    throw new Error("The packaged PulseGrid interface did not load correctly.");
  }

  const setCookie = pageResponse.headers.get("set-cookie") || "";
  const cookie = setCookie.split(";")[0];
  if (!cookie.startsWith("phaseshift_session=")) {
    throw new Error("The packaged app did not establish its local session cookie.");
  }

  const libraryUrl = new URL("/api/library", serviceUrl);
  const unauthenticated = await fetch(libraryUrl, { cache: "no-store" });
  if (unauthenticated.status !== 401) {
    throw new Error(`The local library API should reject unauthenticated requests (received ${unauthenticated.status}).`);
  }

  const libraryResponse = await fetch(libraryUrl, {
    cache: "no-store",
    headers: { cookie },
  });
  const library = await libraryResponse.json();
  if (!libraryResponse.ok || !library.ok || !Array.isArray(library.tracks)) {
    throw new Error("The authenticated packaged library API did not return a valid track list.");
  }

  await createMainWindow(serviceUrl, { showOnReady: false });
  if (!mainWindow || mainWindow.isDestroyed()) {
    throw new Error("The packaged PHASESHIFT renderer window could not be created.");
  }
  const rendererStatus = await mainWindow.webContents.executeJavaScript(`new Promise((resolve) => {
    const started = Date.now();
    const check = () => {
      const boot = document.getElementById("bootScreen");
      const startupError = document.documentElement.dataset.startupError || "";
      if (startupError) return resolve({ ready: false, error: startupError });
      if (!boot) return resolve({ ready: false, error: "Startup screen was not found." });
      if (boot.classList.contains("hidden")) return resolve({ ready: true });
      if (Date.now() - started >= 30000) return resolve({ ready: false, error: "Startup screen remained visible after 30 seconds." });
      setTimeout(check, 100);
    };
    check();
  })`);
  if (!rendererStatus.ready) {
    throw new Error("The packaged PHASESHIFT renderer did not finish startup: " + rendererStatus.error);
  }
  mainWindow.close();

  console.log("PHASESHIFT desktop smoke test passed: service, interface, session, library API and renderer startup.");
}

function errorPage(title, message) {
  const escape = (value) => String(value).replace(/[&<>"']/g, (char) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  })[char]);
  return `data:text/html;charset=utf-8,${encodeURIComponent(`<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>PHASESHIFT — startup problem</title>
<style>
  body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0b0f12;color:#d9e1e5;font:15px/1.6 Segoe UI,Arial,sans-serif}
  main{width:min(640px,calc(100% - 48px));padding:36px;border:1px solid #29343a;background:#11171b}
  h1{margin:0 0 12px;font-size:25px;letter-spacing:.08em}p{color:#9eabb2}small{color:#68777f}
</style>
<main><h1>${escape(title)}</h1><p>${escape(message)}</p><small>PHASESHIFT local-first DJ workstation</small></main>
</html>`)}`;
}

let aboutWindow = null;

function displayAppVersion(version) {
  return String(version || "unknown").replace(/\.0$/, "");
}

function compareVersions(left, right) {
  const a = String(left).split(".").map((part) => Number.parseInt(part, 10) || 0);
  const b = String(right).split(".").map((part) => Number.parseInt(part, 10) || 0);
  for (let index = 0; index < Math.max(a.length, b.length); index += 1) {
    if ((a[index] || 0) !== (b[index] || 0)) return (a[index] || 0) > (b[index] || 0) ? 1 : -1;
  }
  return 0;
}

async function openAboutWindow() {
  if (aboutWindow && !aboutWindow.isDestroyed()) {
    aboutWindow.focus();
    return;
  }

  const installedVersion = app.getVersion();
  let latestVersion = null;
  let updateMessage = "Could not check for updates. Check PHASESHIFT on GitHub.";
  try {
    const response = await fetch("https://api.github.com/repos/G4MERL1FE/PHASESHIFT/releases/latest", {
      headers: { Accept: "application/vnd.github+json" },
      signal: AbortSignal.timeout(5000),
    });
    if (response.ok) {
      const release = await response.json();
      latestVersion = String(release.tag_name || "").replace(/^v/i, "");
      if (latestVersion) {
        const comparison = compareVersions(installedVersion, latestVersion);
        updateMessage = comparison < 0
          ? "An update is available."
          : comparison === 0
            ? "You are running the latest release."
            : "This build is newer than the latest published release.";
      }
    } else if (response.status === 404) {
      updateMessage = "No public release has been published yet.";
    }
  } catch {
    // Version details remain available when offline; only the update check is unavailable.
  }

  const escapeHtml = (value) => String(value).replace(/[&<>"']/g, (char) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  })[char]);
  const installedLabel = displayAppVersion(installedVersion);
  const latestLabel = latestVersion ? displayAppVersion(latestVersion) : "Not published";
  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>About PHASESHIFT</title>
<style>
*{box-sizing:border-box}body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0b0f12;color:#e8eef1;font:14px/1.6 "Segoe UI",Arial,sans-serif}
main{width:100%;padding:34px 38px;text-align:center} .mark{font-size:30px;font-weight:800;letter-spacing:.18em;color:#e8eef1}
.sub{margin:3px 0 25px;color:#91a0a8;font-size:13px}.versions{display:grid;grid-template-columns:1fr 1fr;gap:12px;margin:0 auto 18px;max-width:430px}
.card{padding:15px 12px;border:1px solid #34424a;background:#121a1f;border-radius:8px}.label{display:block;color:#aab8bf;font-size:11px;text-transform:uppercase;letter-spacing:.1em}.value{display:block;margin-top:5px;font-size:22px;font-weight:700;color:#fff}
.status{margin:0 auto 24px;max-width:430px;padding:10px 12px;border:1px solid #34424a;border-radius:6px;color:#c5d0d5;background:#10171b}
.meta{color:#87969e;font-size:12px}button{margin-top:22px;padding:9px 28px;border:1px solid #52636c;border-radius:5px;background:#1c2a31;color:#f4f7f8;font:inherit;cursor:pointer}button:hover{background:#293b44}
</style></head><body><main><div class="mark">PHASESHIFT</div><div class="sub">Local-first DJ workstation</div>
<div class="versions"><div class="card"><span class="label">Installed version</span><span class="value">${escapeHtml(installedLabel)}</span></div>
<div class="card"><span class="label">Latest release</span><span class="value">${escapeHtml(latestLabel)}</span></div></div>
<div class="status">${escapeHtml(updateMessage)}</div>
<div class="meta">Build version: ${escapeHtml(installedVersion)}<br>Electron ${escapeHtml(process.versions.electron)} · ${escapeHtml(process.platform)}</div>
<button onclick="window.close()">Close</button></main></body></html>`;

  aboutWindow = new BrowserWindow({
    title: "About PHASESHIFT",
    width: 540,
    height: 390,
    resizable: false,
    minimizable: false,
    maximizable: false,
    modal: true,
    parent: mainWindow && !mainWindow.isDestroyed() ? mainWindow : undefined,
    show: false,
    backgroundColor: "#0b0f12",
    autoHideMenuBar: true,
    webPreferences: { contextIsolation: true, nodeIntegration: false, sandbox: true },
  });
  aboutWindow.on("closed", () => { aboutWindow = null; });
  await aboutWindow.loadURL("data:text/html;charset=utf-8," + encodeURIComponent(html));
  aboutWindow.show();
}

function installApplicationMenu() {
  const template = [
    {
      label: "File",
      submenu: [
        {
          label: "Add tracks…",
          accelerator: "CmdOrCtrl+O",
          click: () => mainWindow?.webContents.send("phaseshift:add-tracks"),
        },
        {
          label: "Add folder…",
          accelerator: "CmdOrCtrl+Shift+O",
          click: () => mainWindow?.webContents.send("phaseshift:add-folder"),
        },
        { type: "separator" },
        { role: "quit" },
      ],
    },
    {
      label: "Tools",
      submenu: [
        {
          label: "Set up / repair AI & track analysis…",
          click: () => launchAnalysisSetup(),
        },
      ],
    },
    {
      label: "View",
      submenu: [
        { role: "reload" },
        { role: "togglefullscreen" },
        { role: "toggleDevTools" },
      ],
    },
    {
      label: "Help",
      submenu: [
        {
          label: "About PHASESHIFT",
          click: () => { void openAboutWindow(); },
        },
        { type: "separator" },
        {
          label: "PHASESHIFT on GitHub",
          click: () => shell.openExternal("https://github.com/G4MERL1FE/PHASESHIFT"),
        },
      ],
    },
  ];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
}

function createMainWindow(initialUrl = (serviceUrl ? serviceUrl + "?boot=" + encodeURIComponent(localBootToken || "") : errorPage("PHASESHIFT could not start", startupError || "The local DJ service is unavailable.")), { showOnReady = true } = {}) {
  mainWindow = new BrowserWindow({
    title: "PHASESHIFT",
    width: 1560,
    height: 980,
    minWidth: 1120,
    minHeight: 720,
    show: false,
    backgroundColor: "#0b0f12",
    autoHideMenuBar: false,
    webPreferences: {
      additionalArguments: [`--phaseshift-version=${app.getVersion()}`],
      preload: path.join(__dirname, "preload.cjs"),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      webSecurity: true,
      allowRunningInsecureContent: false,
    },
  });

  const allowedOrigin = initialUrl.startsWith("http://127.0.0.1:") ? new URL(initialUrl).origin : null;
  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    try {
      const parsed = new URL(url);
      if (parsed.protocol === "https:" && parsed.hostname === "github.com") {
        void shell.openExternal(parsed.toString());
      }
    } catch {
      // Invalid or unsupported URLs are ignored.
    }
    return { action: "deny" };
  });

  mainWindow.webContents.on("will-navigate", (event, navigationUrl) => {
    try {
      if (navigationUrl.startsWith("data:text/html;charset=utf-8,")) return;
      if (!allowedOrigin || new URL(navigationUrl).origin !== allowedOrigin) event.preventDefault();
    } catch {
      event.preventDefault();
    }
  });

  mainWindow.webContents.on("will-attach-webview", (event) => event.preventDefault());
  mainWindow.once("ready-to-show", () => { if (showOnReady) mainWindow?.show(); });
  mainWindow.on("closed", () => { mainWindow = null; });
  return mainWindow.loadURL(initialUrl).catch((error) => {
    startupError = error.message || String(error);
    if (!mainWindow || mainWindow.isDestroyed()) return;
    return mainWindow.loadURL(errorPage("Could not open PHASESHIFT", startupError)).catch((fallbackError) => {
      console.error("Could not display the PHASESHIFT startup error page:", fallbackError);
    });
  });
}

app.whenReady().then(async () => {
  if (process.argv.includes("--phaseshift-smoke-test")) {
    try {
      await runDesktopSmokeTest();
    } catch (error) {
      console.error("PHASESHIFT desktop smoke test failed:", error);
      process.exitCode = 1;
    } finally {
      app.quit();
    }
    return;
  }

  installApplicationMenu();
  try {
    await prepareCleanUpdate();
    await startLocalService();
    createMainWindow();
  } catch (error) {
    startupError = error.message || String(error);
    createMainWindow(errorPage("PHASESHIFT could not start", startupError));
  }

  app.on("activate", () => {
    if (BrowserWindow.getAllWindows().length === 0) createMainWindow();
  });
});

app.on("before-quit", () => {
  isQuitting = true;
  if (localService) {
    localService.kill();
    localService = null;
  }
  if (aiService) {
    aiService.kill();
    aiService = null;
  }
});

app.on("window-all-closed", () => {
  if (process.platform !== "darwin") app.quit();
});
