# Server reconciliation and release checklist — 2026-12-01

## Scope
This branch is based on test 64094a844f13db70354c810687a2f32fc2ce75b8, not a merge into main. Main, test, Coda and iOS sources remain unchanged. Do not deploy the entire branch over the running server or run an installer merely to synchronize source. Do not publish credentials, signed media addresses, account state, or inventory scripts.

## Production observations (operator-provided, 2026-12-01)
Git blob SHA-1 values obtained with git hash-object on the running host:
| Path under /opt/musicxstudio | Expected Git blob |
| --- | --- |
| server/app.py | d5d87e0d53e53b9abca5a916d7b8e2096cbe5384 |
| server/studio_content.py | c8e0ae337d072d0371ae8087462b192236a02fed |
| server/official_metadata.py | d2984381c0871bb9b59b61d5e93140db7464adb5 |
| server/providers.py | 177f949a33e7c824db625f5c719c21ca34f24ed5 |
| server/studio_playback.py | 6ebe7a7ca688a4eb950d5b2cebf4778407c3e913 |
| server/lx_ipc.py | aab8700e17e8e8cc6e01db6564d2071e10e73f85 |
| server/engine_contract.py | 867486102063a0e66269ed8a6e18e19638d9f17e |

All seven above are represented on this branch; the two metadata files were reconciled byte-for-byte at fb3ea929e63c0d484ee6b83c13bac9aae5cbcf26. This is a selected file manifest, not a complete deployment fingerprint. Runtime processes, other files, dependency versions and service unit overrides have not been comprehensively matched.

Observed active services: musicxstudio, musicxstudio-native-lx, musicxstudio-metadata-bridge, musicxstudio-metadata-host (Any Listen v0.12.1), musicxstudio-reference-anylisten, musicxstudio-coda. Content uses STUDIO_OFFICIAL_METADATA=1 and /run/musicxstudio-metadata/query.sock. Keep all current runtime settings unchanged. Coda runtime remains 0d599397567fd899e6f1f4f54462bcb31069edfa; independent source branch d608b0f8790d1dbbbb7ccabef1932fd9f11eb3db. Do not merge or enable automatic fallback: provider authorization and end-to-end production fault handling are not established.

## Audit logging
The operator applied a narrow patch to /opt/musicxstudio-lx-audit/run.py capturing child stderr and reporting only fixed error markers and exit status. This branch records the same change in the installer template. Do not rerun install_lx_audit.sh to apply it: installation has unrelated service and nginx side effects. Successful subsequent run: 2026-12-01 15:43:50–16:01:51 China time, exit 0, 139/246 audio-header checks, no logged error markers. The earlier zero-attempt failure is not root-caused. No raw stderr or playback URLs should be emitted.

## Acceptance evidence and limits
- Metadata smoke: wy/tx/kg/kw passed search, playlist lookup, one complete playlist each (300/423/100/809 songs), chart list and sample detail.
- 24-hour playback IPC sample: 298 ok, no recorded timeouts; 11 QQ URL rejections (literal IP). Logs may include audit requests. Not a measure of end-user playback success or entitlement.
- Independent Coda: 69 offline tests and 18 successful selected URL comparisons; not incremental coverage or device playback evidence.
- This reconciliation has no new iOS build or full device acceptance. Do not describe the system as a fully deployed dual engine.

## Safe freeze and rollback
1. Verify known file hashes and service health on the host. Compare remaining server code/unit artifacts separately before any future deployment. Do not copy entire release branch into production.
2. Use current installed client for a small test of discovery, search, playlist navigation, and ordinary authorized playback, next/previous and background playback. Preserve API/UI contracts. Do not use denied content as a fallback test.
3. No production restart needed for this source-only reconciliation. A failed verification is a stop condition, not a reason to modify permissions or change source priorities.
4. If a future patch is necessary, record exact before/after file hashes, retain timestamped private backups, validate syntax and behavior in isolation, and roll back only affected files with verified backups and appropriate service health checks. The audit logging patch backup is under /opt/musicxstudio-lx-audit/run.py.bak.*; identify and verify the correct prepatch backup rather than selecting an arbitrary latest file. Restore only when audit is idle. No automatic rollback is executed by this document.
5. Final freeze requires operator acceptance; do not merge main or rebuild IPA as part of this server-only task.
