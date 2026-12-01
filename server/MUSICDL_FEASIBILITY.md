# MusicDL third-engine feasibility audit — 2026-12-01

Scope: domestic platforms wy, tx, kg, kw only; exclude Apple Music, Spotify and all other new platforms. Preserve client, content center, main playback path and isolated Coda. Audit only; no upstream package installation, copied resolver code, network playback probes, engine registration or routing changes.

Upstream pinned revision: https://github.com/CharlesPikachu/musicdl/tree/e204b2e2c3592d577b8e8443a407a2819dc07882 (committer date 2026-11-19). Reviewed LICENSE, README, setup.py, requirements.txt, requirements-optional.txt, sources/base.py and the four source modules. Source paths below are relative to musicdl/modules/sources.

| Module | Git blob | Third-party parser method count |
| --- | --- | ---: |
| netease.py | 6c9c574f0996506420d19706794222addc1c35d4 | 30 |
| qq.py | 7e55b3b629bf8edf4253f08c67eb44424396a75b | 17 |
| kugou.py | 560b01bc7f685bb57ad834f63c5c1a18ccbfc6a3 | 11 |
| kuwo.py | ec56a95f32d8be9bb43199f6686c0ef54eaa8a3c | 7 |

Counts describe source methods, not functioning services, authorizations, or independently operated upstreams. All four implement a platform-specific parser and a third-party parsing dispatcher. All four search methods invoke parsing routines; search is not established as a metadata-only operation. Audio checking, download and local media processing are shared concerns of the base/utils layer. Full package requirements include native multimedia/crypto packages and a Node runtime; actual memory/disk footprint has not been measured. Do not import or invoke the general-purpose search/download path as a production resolver. A different software implementation does not prove independent infrastructure or authorization.

## License and release gate

The pinned LICENSE is PolyForm Noncommercial 1.0.0, which grants permitted noncommercial and personal uses, includes notice conditions and a distribution grant. README additionally asserts restrictions on redistribution/bundling without express permission and requires authorized access to restricted content. Reconcile these terms with the author before bundling or distributing derivatives. No legal determination is made here. Software licensing does not confer music playback rights.

No provider-approved independent Linux direct-stream entitlement contract was established for any of the four modules in this audit. Methods named official are not proof of a public supported API. Do not use third-party parsing, alternate profiles, payment/DRM workarounds or denial-triggered routing as a substitute for authorization. No raw URLs, credentials, signing details or parser endpoints are recorded here.

Decision: keep MusicDL as a research candidate, not an active third engine. First establish applicable author permission and provider-approved interfaces for exact-track authorized direct playback. Only then consider a minimal isolated adapter with bounded resources and synthetic regression tests, no downloading or proxying, no credential sharing, and explicit refusal/unknown termination. If those prerequisites cannot be met, do not deploy. Current production remains unchanged. The existing Coda standby is a separately managed experiment, not an automatic playback fallback.

Validation: static source review only; no live media probes, runtime tests, or resource measurements. This documentation commit does not constitute playback acceptance.
