const { contextBridge, ipcRenderer } = require("electron");

function subscribe(channel, callback, includePayload = false) {
  if (typeof callback !== "function") return () => {};
  const listener = (_event, payload) => includePayload ? callback(payload) : callback();
  ipcRenderer.on(channel, listener);
  return () => ipcRenderer.removeListener(channel, listener);
}

contextBridge.exposeInMainWorld("phaseShift", Object.freeze({
  appName: "PHASESHIFT",
  version: process.argv.find((argument) => argument.startsWith("--phaseshift-version="))?.slice("--phaseshift-version=".length) || "unknown",
  onAddTracks: (callback) => subscribe("phaseshift:add-tracks", callback),
  onAddFolder: (callback) => subscribe("phaseshift:add-folder", callback),
  onSetupError: (callback) => subscribe("phaseshift:setup-error", callback, true),
  onSetupOutput: (callback) => subscribe("phaseshift:setup-output", callback, true),
  onSetupStatus: (callback) => subscribe("phaseshift:setup-status", callback, true),
}));
