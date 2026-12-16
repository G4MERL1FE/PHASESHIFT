# PHASESHIFT Windows desktop

Status: initial desktop shell implementation. It is not yet a signed public release.

## What the desktop shell does

PHASESHIFT runs the PulseGrid DJ interface inside an Electron window. Electron starts the local Node service itself and assigns it a random loopback port. Users do not need to launch a browser or Docker.

The renderer is isolated from Node.js. The main process controls the window and starts a utility process for the PulseGrid server. The local service binds to `127.0.0.1`, uses a per-launch random session token in an HttpOnly, SameSite cookie, and rejects cross-origin API requests.

## Repositories

- PHASESHIFT desktop shell: this repository.
- PulseGrid DJ engine: the `vendor/pulsegrid` Git submodule, pinned to the `phaseshift/integration` branch.
- PHASESHIFT-AI: separate local AI service, to be connected through the versioned API.
- PHASESHIFT-MODELS: model catalogue.

Clone with submodules:

```powershell
git clone --recurse-submodules https://github.com/G4MERL1FE/PHASESHIFT.git
cd PHASESHIFT
```

If the repository was cloned without submodules:

```powershell
git submodule update --init --recursive
```

## Development prerequisites

- Windows 10/11 x64.
- Git for Windows.
- Node.js 22 or later (Node 24 is used by CI).
- Python 3.12 (the PulseGrid dependency set supports Python 3.11 to 3.12).
- FFmpeg available on PATH.

Run the PowerShell setup script:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\setup-windows.ps1
```

Start the desktop app:

```powershell
.\scripts\run-windows.ps1
```

To build an unsigned Windows NSIS installer:

```powershell
.\scripts\build-windows.ps1
```

The installer is written to `release\`. Windows may display a SmartScreen warning because the initial build is unsigned. Code signing will be added before public distribution.

## Music library behaviour

The interface provides three ways to add music:
- **ADD TRACKS** opens a multi-file picker.
- **ADD FOLDER** imports supported audio files from a selected folder.
- Dragging audio files onto the app uses the existing PulseGrid import flow.

Imported files are copied into PHASESHIFT's managed local library under the operating system's application-data directory. A SHA-256 hash is used to identify duplicate audio files. Re-adding identical audio is skipped instead of creating duplicate library entries.

Each library item retains a reference to its stored audio file and, once completed, its analysis result and waveform peaks. This lets the library repopulate after PHASESHIFT restarts and allows tracks to be analysed without asking the user to select the original files again.

Each track row has a remove control. Removing a track:
- removes PHASESHIFT's managed copy and its saved analysis;
- unloads it from Deck A or Deck B if present;
- removes it from all user crates;
- removes it from the current generated set and rebuilds the remaining set where possible;
- removes its saved library metadata.

The original file that the user first selected is never modified or deleted. Removal deletes only PHASESHIFT's copied library file.

The existing PulseGrid Set Creation workflow continues to use the same library entries. Deck loading, BPM/key/structure analysis, cue readiness, transition checks, preview, tracklist replacement/removal and Auto Play remain connected to the same track IDs.

## Current limitations

- The first installer includes the Electron shell and PulseGrid frontend/service source. The Python analysis environment and FFmpeg are not embedded into the installer yet; use the setup prerequisites above for full PulseGrid analysis.
- Manual playback, the mixer and persistent import/remove do not require a GPU.
- AI features are not connected in this first desktop shell. The separate PHASESHIFT-AI service will be connected through `API-CONTRACT.md`.
- Model download, model activation and rollback are part of the future model-manager milestone.
- No installer signing certificate or public update feed is configured.

## Data location and backups

The desktop app stores its library in Electron's per-user application data folder, beneath `PHASESHIFT/library-data`. The exact resolved location depends on the Windows user profile.

Back up that folder before reinstalling Windows or migrating to another PC. It contains PHASESHIFT-managed audio copies, the library index and saved analysis data. User-selected source files elsewhere on the PC are not touched.
