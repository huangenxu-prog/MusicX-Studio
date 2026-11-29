# Standalone album catalog

Metadata-only executable based on [music-lib](https://github.com/guohuiyuan/music-lib), pinned to `7c384c2e7e2deafbb75d2e38711a931f50689903`. This separate executable and its adapter source are AGPL-3.0; see LICENSE and the upstream repository for corresponding source. It does not implement or call audio download or URL resolution. Build in an isolated Go module with `go get github.com/guohuiyuan/music-lib@7c384c2e7e2deafbb75d2e38711a931f50689903`, `go mod tidy`, `go build -trimpath .`.

The legacy Studio API returns a flattened list of songs from actual matching albums. The upstream catalog returns a bounded first set of albums, not an exhaustive platform-wide catalog. Missing source-specific playback fields are never synthesized. The production install retains the pinned source and Go module metadata for reproducibility. Review AGPL obligations before any network service distribution.
