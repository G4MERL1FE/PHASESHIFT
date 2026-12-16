# AI integration

The desktop app must not import Python modules, load model weights or depend on a specific inference framework. Use a typed client for the shared, versioned API.

The client:
1. Discovers the local service endpoint and authentication token through a secure per-installation handshake.
2. Checks service health, API version and capabilities.
3. Submits analysis or planning jobs.
4. Receives job progress and results.
5. Displays proposals and warnings to the user.
6. Passes only user-approved plans to the audio engine.

If AI is absent, stopped or incompatible, manual DJ operation continues normally.

The service must bind to loopback only. Do not expose the token in logs, URLs or user-visible error messages.
