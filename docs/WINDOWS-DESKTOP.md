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

## Installing the Windows preview

1. Download and run the PHASESHIFT Windows installer.
2. Start PHASESHIFT from the Start menu or desktop shortcut.
3. Use **ADD TRACKS** in the top bar, **File → Add tracks…**, or **ADD FOLDER** in the library browser to import audio into the local library.
4. Each deck has its own **EJECT** control. Eject stops playback and unloads the track from that deck only; it does not delete the audio from your library. To remove a track from the library, use the separate remove action in the library browser.
5. To enable BPM/key/structure analysis and Set Creation, open **Tools → Set up track analysis**. Choose a drive or folder when prompted. PHASESHIFT creates a dedicated `PHASESHIFT` folder there and stores the managed library, Python 3.12 environment, AI service, dependencies, models, caches and temporary analysis files inside it. It requires Python 3.12 and FFmpeg on PATH, plus an internet connection for the first dependency download.
6. When setup completes, close and restart PHASESHIFT.

Manual decks, mixing, local playback and the persistent library do not require the Python analysis environment or a GPU. If analysis setup is not completed, the app reports that analysis is unavailable rather than generating fake BPM or cue data.

## Development prerequisites

- Windows 10/11 x64.
- Git for Windows.
- Node.js 22 or later (Node 24 is used by CI).
- Python 3.12 (the PulseGrid dependency set supports Python 3.11 to 3.12).
- FFmpeg available on PATH.

Run the developer setup script:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\setup-windows.ps1
```

Start the desktop app from the source checkout:

```powershell
.\scripts\run-windows.ps1
```

To build an unsigned Windows NSIS installer:

```powershell
.\scripts\build-windows.ps1
```

The installer is written to `release\`. Windows may display a SmartScreen warning because the installer is unsigned. Code signing will be added before public distribution.

## Music library behaviour

The interface provides three ways to add music:
- **ADD TRACKS** opens a multi-file picker.
- **ADD FOLDER** imports supported audio files from a selected folder.
- Dragging audio files onto the app uses the existing PulseGrid import flow.

Imported files are copied into PHASESHIFT's managed local library under the `PHASESHIFT/library-data` folder on the drive selected during setup. A SHA-256 hash is used to identify duplicate audio files. Re-adding identical audio is skipped instead of creating duplicate library entries.

The library index, managed audio copies, analysis results, waveform peaks, ratings, tags, hot cues, memory cues and user crates are stored under the selected drive's `PHASESHIFT/library-data` folder. A small runtime pointer remains in Electron app data on C:. If the selected drive is unavailable, PHASESHIFT refuses to start the library service rather than silently switching to C:. They do not depend on the browser's local-storage origin or the temporary localhost port, so they survive normal app restarts. Track metadata and crate membership are saved through the local authenticated library API.

Each track row has a remove control. Removing a track:
- removes PHASESHIFT's managed copy and its saved analysis;
- unloads it from Deck A or Deck B if present;
- removes it from all user crates;
- removes it from the current generated set and rebuilds the remaining set where possible;
- removes its saved library metadata.

The original file that the user first selected is never modified or deleted. Removal deletes only PHASESHIFT's copied library file.

The existing PulseGrid Set Creation workflow continues to use the same library entries. Deck loading, BPM/key/structure analysis, cue readiness, transition checks, preview, tracklist replacement/removal and Auto Play remain connected to the same track IDs.

## Current limitations

- The installer includes the Electron shell, PulseGrid frontend/service source and a setup script for the optional Python analysis environment. Python packages, models, caches and temporary analysis files are configured under the user-selected PHASESHIFT data folder; FFmpeg remains a separate prerequisite.
- Manual playback, the mixer and persistent import/remove do not require a GPU.
- AI features are not connected in this first desktop shell. The separate PHASESHIFT-AI service will be connected through `API-CONTRACT.md`.
- Model download, model activation and rollback are part of the future model-manager milestone.
- No installer signing certificate or public update feed is configured.

## Data location and backups

The desktop app stores all PHASESHIFT-managed data in the drive/folder selected during setup, beneath a dedicated `PHASESHIFT` directory. This includes the library, AI runtime, dependencies, models, caches and temporary analysis files. The small location pointer remains in Electron app data on C:.

The selected `PHASESHIFT` directory contains the managed library and the complete analysis runtime. Keep that directory intact when backing up or moving PHASESHIFT's data.

Back up the selected `PHASESHIFT` folder as well as the small PHASESHIFT app-data configuration folder before reinstalling Windows or migrating to another PC. User-selected source files elsewhere on the PC are not touched.
