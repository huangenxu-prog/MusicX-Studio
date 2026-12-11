# YouTube MusicX: Musify-based iOS experiment

This supersedes the earlier Swift metadata-only preview on the youtube branch.
Base: Musify 10.7.2, e9e4b094d9e057bd2bf62114f55d9dc4ec6653f7, GPL-3.0-or-later upstream headers retained.
Source: https://github.com/gokadzev/Musify

The build checks out upstream, generates its missing iOS scaffold using Flutter, then changes only presentation/default settings and the independent bundle identifier. It checks that upstream audio, catalog and proxy service files and the two upstream YouTube libraries remain unchanged. The Flutter theme is an approximation of the MusicX shell, not a port of SwiftUI Liquid Glass. Existing Musify pages and player remain in use. No provider access-control changes are introduced. Playback availability and platform permissions are not established by a build. This is an experimental unsigned build, not an official YouTube product. A corresponding-source archive and GPL license are included for distribution.

Only youtube branch. No changes to main, test, other MusicX branches or servers.
