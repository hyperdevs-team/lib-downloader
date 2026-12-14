# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-14

### Added

- `rake libs`: downloads the XCFrameworks a `Libfile` declares from a Google Artifact Registry
  generic repository, checks their SHA-256 and writes an XcodeGen target template that links them.
- Static frameworks are linked without being embedded, and their resource bundles are copied by a
  generated build phase.
- The framework inside an XCFramework is looked up, so one named differently from its
  XCFramework is linked correctly.

[1.0.0]: https://github.com/hyperdevs-team/lib-downloader/releases/tag/v1.0.0
