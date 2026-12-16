# PHASESHIFT ↔ PHASESHIFT-AI API contract

API version: `v1`  
Transport: HTTP JSON on loopback; WebSocket for job events.  
Base URL: `http://127.0.0.1:<ephemeral-port>/api/v1`  
Authentication: `Authorization: Bearer <per-installation-token>`.

Long-running work returns a `job_id`, supports progress and cancellation, and never directly controls live playback.

| Method | Path | Purpose |
|---|---|---|
| GET | `/health` | Service health |
| GET | `/capabilities` | Tasks, providers and models available |
| GET | `/models` | Installed model inventory |
| POST | `/tracks/analyse` | Analyse tracks |
| GET | `/tracks/{track_id}` | Retrieve analysis |
| POST | `/stems/separate` | Submit stem-separation job |
| POST | `/transitions/suggest` | Suggest a transition |
| POST | `/sets/build` | Generate a set proposal |
| GET | `/jobs/{job_id}` | Job status/result |
| POST | `/jobs/{job_id}/cancel` | Cancel a job |
| POST | `/models/{model_id}/activate` | Activate a version |
| POST | `/models/{model_id}/rollback` | Roll back |

## Example capability response

```json
{
  "api_version": "v1",
  "service_version": "0.1.0",
  "status": "ready",
  "capabilities": {
    "track_analysis": true,
    "stem_separation": false,
    "transition_planning": true,
    "set_generation": true
  },
  "execution": {
    "selected_provider": "cpu",
    "available_providers": ["cpu"],
    "gpu_smoke_test_passed": false
  }
}
```

## Example transition proposal

```json
{
  "proposal_id": "trn_01",
  "from_track_id": "trk_a",
  "to_track_id": "trk_b",
  "confidence": 0.86,
  "summary": "Phrase-aligned blend with gradual low-frequency handover.",
  "start_position_ms": 184000,
  "duration_ms": 32000,
  "actions": [
    {"deck": "outgoing", "control": "low_eq", "start": 1.0, "end": 0.0, "curve": "smooth"},
    {"deck": "incoming", "control": "low_eq", "start": 0.0, "end": 1.0, "curve": "smooth"}
  ],
  "warnings": [],
  "requires_user_approval": true
}
```

The AI returns proposals, not unreviewed live actions. The desktop app owns acceptance and scheduling. This document is the initial contract; schemas and compatibility tests must be added before the API is treated as stable.
