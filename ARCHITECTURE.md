# Architecture

```text
PHASESHIFT.exe
  UI / library / decks / mixer / real-time audio engine
  AI client
       | versioned localhost API
       v
PHASESHIFT-AI.exe
  API + job manager
  analysis / stems / transition planner / set builder
  model manager
  inference adapters: CPU / AMD / NVIDIA / Intel
       |
       v
PHASESHIFT-MODELS
  model manifests, versions, source links, checksums, licences
```

## Critical boundary
The desktop audio engine alone owns playback, audio devices, mixing and real-time callbacks. AI work must never block the audio thread. AI returns analysis, cue candidates, transition proposals, automation curves and set plans. The desktop app validates and schedules accepted plans.

## Replaceable models
Each model manifest records a stable ID, semantic version, task, input/output contract, runtime/provider compatibility, memory hints, artifact hashes, source, licence and attribution. Model updates are staged, verified and tested before activation. Previous versions remain available for rollback where licence terms permit.

## Hardware
CPU inference is the guaranteed fallback. GPU backends are optional. Never make ROCm, CUDA, DirectML or one vendor mandatory. A provider is advertised as usable only after a real smoke test succeeds.

## Security
Bind to `127.0.0.1`; use a random per-installation bearer token; verify model checksums; do not expose shell execution or arbitrary Python plugin loading; treat downloaded metadata and model files as untrusted.

## Packaging
Package the desktop and AI service separately. PHASESHIFT must launch and remain usable if AI is missing, incompatible or stopped.
