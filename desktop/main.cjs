const path = require("node:path");
const fs = require("node:fs");
const fsp = require("node:fs/promises");
const crypto = require("node:crypto");
const { spawn } = require("node:child_process");
const { app, BrowserWindow, Menu, shell, utilityProcess } = require("electron");

app.setName("PHASESHIFT");
app.setAppUserModelId("com.phaseshift.dj");

let mainWindow = null;
let setupWindow = null;
let localService = null;
let aiService = null;
let aiServiceUrl = null;
let aiSessionToken = null;
let serviceUrl = null;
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
  try { configuration = JSON.parse((await fsp.readFile(configurationPath, "utf8")).replace(/^\\uFEFF/, "")); }
  catch (error) { if (error.code === "ENOENT") return; throw new Error(`Cannot safely read PHASESHIFT storage settings: ${error.message}`); }
  if (configuration.appVersion === app.getVersion() && configuration.setupRequired !== true) return;
  const storageRoot = String(configuration.storageRoot || "");
  const managedRoot = String(configuration.managedRoot || "");
  if (!storageRoot || !path.isAbsolute(storageRoot)) throw new Error("Update cleanup refused: saved storage location is invalid. No data was deleted.");
  const expectedManagedRoot = path.resolve(storageRoot, "PHASESHIFT");
  if (path.resolve(managedRoot) !== expectedManagedRoot || path.resolve(storageRoot) === expectedManagedRoot) throw new Error("Update cleanup refused: managed-folder boundary is invalid. No data was deleted.");
  let rootStat;
  try { rootStat = await fsp.lstat(storageRoot); } catch { throw new Error(`Saved storage location unavailable: ${storageRoot}. Reconnect it; nothing was cleaned.`); }
  if (!rootStat.isDirectory() || rootStat.isSymbolicLink()) throw new Error("Update cleanup refused: storage location is not a normal directory.");
  try {
    const managedStat = await fsp.lstat(expectedManagedRoot);
    if (managedStat.isSymbolicLink() || !managedStat.isDirectory()) throw new Error("Update cleanup refused: managed folder is a link or not a normal directory.");
    await fsp.rm(expectedManagedRoot, { recursive: true, force: false, maxRetries: 2, retryDelay: 200 });
  } catch (error) { if (error.code !== "ENOENT") throw new Error(`Could not safely clean previous managed folder: ${error.message}`); }
  const pointer = { storageRoot: path.resolve(storageRoot), managedRoot: expectedManagedRoot, appVersion: app.getVersion(), setupRequired: true, updatedAt: new Date().toISOString() };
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

  if (configuration.setupRequired === true) throw new Error("PHASESHIFT has completed its clean update and needs its managed analysis environment reinstalled. Open Tools > Set up / repair AI & track analysis.");\n