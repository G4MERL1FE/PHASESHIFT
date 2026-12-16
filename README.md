# PHASESHIFT

**Working name:** PHASESHIFT. Trademark clearance has not been completed.

PHASESHIFT is a local-first Windows DJ workstation. Manual DJ operation is the foundation; AI is an optional, replaceable assistant.

## Project repositories
- **PHASESHIFT** — Windows desktop application and real-time audio engine.
- **PHASESHIFT-AI** — independently packaged local AI service.
- **PHASESHIFT-MODELS** — versioned catalogue of model manifests and licensing metadata.
- **pulsegrid** — maintained fork of the MIT-licensed PulseGrid project, subject to source and dependency review.

## Core engineering rules
- Manual DJ operation must work without the AI service.
- The desktop audio engine owns playback, audio devices, mixing and real-time callbacks.
- AI runs asynchronously and returns analysis or proposals; it never takes ownership of live audio.
- The CPU is the guaranteed inference baseline. AMD, NVIDIA and Intel acceleration are optional capabilities.
- GPU support is confirmed by an actual operation smoke test, not device enumeration alone.
- Models are independently versioned, checksummed, licence-reviewed, staged and rollback-capable.
- The local AI service binds to loopback and uses a per-installation authentication token.

## Initial technology direction
- Desktop: Electron, TypeScript and Vite.
- AI service: Python 3.12 initially, packaged separately for Windows.
- Service communication: versioned localhost HTTP/JSON API with WebSocket job events.
- Inference: ONNX Runtime where model export and operator support are suitable; vendor-specific backends remain behind adapters.

## First milestones
1. Desktop shell and application structure.
2. Two-deck manual playback and audio-device handling.
3. Mixer, waveform and local music library.
4. Mock AI client and service connection.
5. Real track analysis and transition proposals.
6. Optional background stem separation and model management.

See [ARCHITECTURE.md](ARCHITECTURE.md) and [API-CONTRACT.md](API-CONTRACT.md) for the initial boundaries and service contract.
