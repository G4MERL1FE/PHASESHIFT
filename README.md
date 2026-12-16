# PHASESHIFT

**Working name:** PHASESHIFT. Trademark clearance has not been completed.

PHASESHIFT is a local-first Windows DJ workstation. Manual DJ operation is the foundation; analysis and future AI assistance are optional layers.

## Repositories

- **PHASESHIFT** — Windows desktop shell, packaging and integration.
- **PHASESHIFT-AI** — planned, separately packaged local AI service.
- **PHASESHIFT-MODELS** — planned versioned catalogue of model manifests, checksums and licensing metadata.
- **pulsegrid** — maintained MIT-licensed PulseGrid fork used as the current DJ interface and mixing engine.

## Current implementation

- Electron Windows desktop shell with a secured renderer and a locally managed PulseGrid service.
- Two-deck playback, mixer, cue/loop controls, waveform display, recording, crates, set creation and transition tools inherited from PulseGrid.
- Persistent local audio library with multi-file and folder import, SHA-256 duplicate detection and a per-track remove action.
- Track removal also clears deck loads, user crates, saved metadata and the current set where it can be safely rebuilt.
- Audio files, analysis results, metadata, ratings, tags, hot cues and crates are stored in the user's PHASESHIFT app-data folder, independent of the temporary loopback port.
- Windows NSIS installer build and CI install/start smoke test.
- Optional in-app setup for the Python 3.12 and FFmpeg dependencies needed by PulseGrid's analysis and set-planning pipeline.

The current Windows preview is not yet a finished public release. The installer is unsigned, and the separate PHASESHIFT-AI service and model manager have not yet been connected.

## Engineering rules

- Manual DJ operation must work without the AI service.
- The desktop audio engine owns playback, audio devices, mixing and real-time callbacks.
- AI work runs asynchronously and returns analysis or proposals; it never owns the audio thread.
- CPU execution is the guaranteed inference baseline. AMD, NVIDIA and Intel acceleration are optional.
- GPU support is confirmed by an actual operation smoke test, not device enumeration alone.
- Models are independently versioned, checksummed, licence-reviewed, staged and rollback-capable.
- Local services bind to loopback and use per-launch authentication.

## Current technology

- Desktop shell: Electron.
- DJ renderer and audio engine: PulseGrid's HTML, CSS and JavaScript with Web Audio.
- Local DJ/library service: Node.js.
- Track analysis and set planning: PulseGrid's Python 3.12 pipeline, installed into a user-data environment by the Windows setup command.
- Separate AI service: planned Python service with a versioned localhost API.
- Model catalogue: JSON manifests with source, checksum, licence and compatibility metadata.

## Next milestones

1. Complete Windows preview verification and gather real-device feedback.
2. Extract PulseGrid's analysis and set-planning calls behind the PHASESHIFT-AI API.
3. Build the replaceable model manager with staged updates and rollback.
4. Add optional advanced analysis and stem separation without making them mandatory for manual mixing.
5. Add MIDI controller mapping, library import/export and installer signing.

See [ARCHITECTURE.md](ARCHITECTURE.md), [API-CONTRACT.md](API-CONTRACT.md) and [docs/WINDOWS-DESKTOP.md](docs/WINDOWS-DESKTOP.md) for implementation details.
