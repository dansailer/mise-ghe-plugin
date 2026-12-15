# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org).

## [Unreleased]

## [1.0.0] - 2026-12-15

Install uses mise's archiver only ([#29](https://github.com/dansailer/mise-ghe-plugin/pull/29), [#30](https://github.com/dansailer/mise-ghe-plugin/pull/30)).

### Removed

- `.tar`, `.tar.zst`, and `.tzst` archives are no longer installed ([#30](https://github.com/dansailer/mise-ghe-plugin/pull/30)).

### Fixed

- A download on `api.<host>` is no longer treated as `<host>`. The `api.` alias is only `api.github.com` with `github.com`, and `api.<tenant>.ghe.com` with `<tenant>.ghe.com` ([#29](https://github.com/dansailer/mise-ghe-plugin/pull/29)).
- An archive suffix always outranks a raw binary with the same OS and architecture ([#30](https://github.com/dansailer/mise-ghe-plugin/pull/30)).
- A release whose only asset has no OS or architecture in its name is installed. Several unlabelled assets still require `asset_pattern` ([#29](https://github.com/dansailer/mise-ghe-plugin/pull/29)).

## [0.1.0] - 2026-12-15

First release. `ghe:org/repo` installs tools from GitHub Enterprise release assets ([#1](https://github.com/dansailer/mise-ghe-plugin/pull/1), [#2](https://github.com/dansailer/mise-ghe-plugin/pull/2)).

### Added

- `.tgz`, `.tar`, `.tar.zst` archives and single compressed binaries (`.gz`, `.xz`, `.bz2`, `.zst`) can be installed ([#18](https://github.com/dansailer/mise-ghe-plugin/pull/18)).
- SHA-256 verification of downloads against the asset digest, a sidecar, or a release checksum list. `MISE_GHE_VERIFY` and the `verify` option are `auto` (default), `required`, or `off` ([#24](https://github.com/dansailer/mise-ghe-plugin/pull/24)).
- Distinct API errors for rate limits, authentication, permissions, and a missing API root, plus `MISE_DEBUG=1` logs that never include the token ([#25](https://github.com/dansailer/mise-ghe-plugin/pull/25)).
- Contributing guide, security policy, changelog, and issue and pull request templates.

### Changed

- Assets are matched by name tokens per OS and architecture; builds for another platform are rejected instead of installed ([#17](https://github.com/dansailer/mise-ghe-plugin/pull/17)).
- Environment tokens are only sent to the host they belong to; `MISE_GHE_TOKEN_HOSTS` and `MISE_GHE_ALLOW_GITHUB_TOKEN` widen that ([#19](https://github.com/dansailer/mise-ghe-plugin/pull/19)).
- `latest` follows the release GitHub marks as Latest. Prereleases are hidden from `ls-remote` unless `prerelease = true`. A release can be installed by its tag ([#23](https://github.com/dansailer/mise-ghe-plugin/pull/23)).
- A download or API URL on a different port than `api_url` is refused, and the token is not sent there ([#25](https://github.com/dansailer/mise-ghe-plugin/pull/25)).
- Tool names must be exactly `owner/repo`. Extra path components are an error instead of being ignored ([#27](https://github.com/dansailer/mise-ghe-plugin/pull/27)).

### Fixed

- Infinite recursion when `gh` resolved to mise's own shim ([#3](https://github.com/dansailer/mise-ghe-plugin/pull/3)). When `github-cli` is configured, mise installs it first and puts the real `gh` on `PATH` ([#22](https://github.com/dansailer/mise-ghe-plugin/pull/22)).
- Raw binaries on Windows are installed with an executable extension ([#21](https://github.com/dansailer/mise-ghe-plugin/pull/21)).

[Unreleased]: https://github.com/dansailer/mise-ghe-plugin/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/dansailer/mise-ghe-plugin/compare/v0.1.0...v1.0.0
[0.1.0]: https://github.com/dansailer/mise-ghe-plugin/releases/tag/v0.1.0
