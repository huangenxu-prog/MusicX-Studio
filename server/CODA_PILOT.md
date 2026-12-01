# Coda resolver pilot (not production)
Upstream: https://github.com/Wow-CaiCai/Coda/tree/6bcc56c13a02091a90ef7bd1dc4d9104855700cd
Upstream license: AGPL-3.0-or-later. See upstream LICENSE and file-level notices.
The experimental Python implementation is an independently written, narrowly scoped adaptation of the QQ public playback request sequence; it is not a port of the entire CodaCore. Retain upstream attribution and complete corresponding source/license obligations before distribution or network use.

Scope: QQ anonymous 128k MP3 only; exact song ID, explicit free-play metadata, upstream authorization result, HTTPS CDN allowlist, matching expected content length and MIME. Size/MIME checks are conservative heuristics, not a decoded audio-quality measurement or proof of rights independent of upstream. No alternate filename attempts, credentials, membership bypass, proxying or audio downloads. NetEase and other tiers/platforms are not yet implemented. No production integration. No remote activation.

Offline verification: python -m unittest -v server.test_coda_engine server.test_coda_worker
Local development only: python -m server.coda_worker --socket /path/to/private/runtime/resolve.sock
Socket directory must be owned by dedicated service account with restricted access. Use a separate service account and private directory before deployment; do not run as root. Existing socket is never overwritten. Worker is serial and intended only for low-volume pilot traffic. DNS/network hard deadline and production resource limits require further validation.
The adapter defaults disabled; do not set STUDIO_CODA_ENABLED in production. Existing app.py and studio_playback.py are untouched.

## Second pilot revision
NetEase anonymous standard MP3 EAPI is now an additional candidate; uses system OpenSSL, no platform credentials, no retry with alternate profiles. Its strict response requirements and anonymous compatibility are not live verified. Earlier scope statements above describe the first revision. The supplied systemd unit is a staging template only, not installed automatically. Create a separate unprivileged musicxcoda account and copy the exact reviewed revision to /opt/musicxstudio-coda before manual staging. Existing production services and accounts are untouched. Use root-owned application files, restrict the runtime socket, and keep STUDIO_CODA_ENABLED unset. A dedicated pilot client can run under musicxcoda. Do not enable or start in production until reviewed. Rollback of a staged pilot: stop and disable only musicxstudio-coda; remove its unit and private directory only if no other service uses them. No changes to the current application route.
