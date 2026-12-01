# Primary chain audit and activation decision — 2026-12-01

Reviewed source at ba7e5591504bc51f30d61fd5e60b000c289ab161. The diagnostic pilot CI run 46630637365 completed successfully, covering 18 offline IPC and observation tests. No production deployment or device playback test was performed.

## Findings

- server/app.py: with STUDIO_LX_PLAYBACK=1, the NetEase route invokes local LX IPC; the other three platforms use studio_playback.resolve_configured_track. The older native NetEase resolver is the alternative configuration path, not a verified automatic stage in every current production request.
- server/lx_ipc.py: missing/refused socket is a local observation for one invocation only. Send, receive, parse, congestion, and identity errors cannot establish authorization or the state of any previous request.
- server/lx_native_worker.mjs: the worker checks request identity and directOnly, calls getMusicUrl through authenticated local Any Listen RPC, and returns null both on exceptions and when a usable result is absent. The existing protocol does not communicate a trustworthy provider entitlement decision. The directOnly resource check is not an authorization check.
- server/studio_playback.py: null maps to NO_MATCH; URL validation and identity checking are not entitlement validation. HTTP 404 or 503 is not evidence authorizing another provider or engine.
- server/native_engine.py and server/playback.py: legacy NetEase adapter has a separate path and conservative failure handling; its response must not be repurposed as independent permission evidence for Coda.

## Activation gate

Keep Coda isolated and production routing unchanged. No production fallback adapter is added. Do not interpret a null response, an exception, a playable URL, a header check, or absence of a local socket as permission. No independent provider-approved entitlement interface has been verified for the current Coda integration. This is an external prerequisite, not an unresolved unit test. A future integration requires documented authorization and verified request-chain provenance, including expiry, exact identity, and permitted use. Synthetic tests are not a substitute.

## Operational recommendation

Preserve the reconciled release branch, the independently tested diagnostic branch, and the Coda pilot branch separately. The diagnostics patch is optional; do not deploy it solely to claim dual-engine activation. With the current evidence, accept the existing single production resolver and isolated standby as the stable scope. Verify ordinary authorized playback and UI behavior in the existing client. Reopen integration only when the missing authorization contract is available. No change to source priority, provider selection, permissions, client, or live services is made by this audit.
