const { contextBridge, ipcRenderer } = require("electron");

function subscribe(channel, callback) {
  if (typeof callback !== "function") return () => {};
  const listener = () => callback();
  ipcRenderer.on(channel, listener);
  return () => ipcRenderer.removeListener(channel, listener);
}

contextBridge.exposeInMainWorld("phaseShift", Object.freeze({
  appName: "PHASESHIFT",
  version: process.versions.electron ? "0.1.0" : "unknown",
  onAddTracks: (callback) => subscribe("phaseshift:add-tracks", callback),
  onAddFolder: (callback) => subscribe("phaseshift:add-folder", callback),
  onSetupError: (callback) => subscribe("phaseshift:setup-error", callback),
}));
