# MusicX LX Engine

Upstream: [Any Listen LX API Source Loader](https://github.com/any-listen/any-listen-extension-lx-api-source-loader), version 0.1.7, pinned commit 1d88ccad40e823e52e9255953a87939b9e0d4af3, Apache-2.0. Preserve upstream license and notices when redistributing.

## Scope

The offline smoke test compiles the original upstream preload and exercises a synthetic metadata-only source. It does not establish compatibility with real sources. No script inventory is bundled. No production service or client behavior is changed.

MusicX owns engine orchestration, configuration, health reports and URL delivery. Source authors retain source maintenance. Only authorized sources are eligible.

## Production gates

- Separate unprivileged process with OS-level filesystem, memory, CPU, timeout and outbound network isolation. Node vm alone is not a security boundary.
- Explicit administrator approval of each source and its allowed metadata endpoints. No automatic script updates.
- Bounded metadata-only request bridge; deny audio, arbitrary binary responses, private addresses, cloud metadata endpoints, redirects outside the approved list and access to production credentials.
- Return only authorized direct playback URLs and actual quality. No proxy, audio download, transcoding, audio cache or Range probe. HEAD is optional; client reports actual playback outcome.
- Distinguish entitlement denial, no match, timeout, source error and client playback failure in reports. Never log signed URLs or credentials.
- Preserve the existing native resolver and existing UI. Integrate only after isolated acceptance tests.
