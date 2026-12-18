# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org).

## [Unreleased]

## [2.1.0] - 2026-12-18

### Added

- `mise run sync-internal` proposes `origin`'s `main` to an internal copy of the repository whose URL is in the gitignored `.internal-remote`. It commits one signed snapshot of `main` without `.github/workflows` on top of the internal `main`, pushes it to the branch `sync/public-main` (`SYNC_BRANCH` overrides it), and opens a pull request with `gh`, or prints the compare link. After the pull request is merged, rerunning the task adds signed annotated tags for public tags on the synced `main` commit, pointing at the internal `main`; tags on older commits are skipped. Existing internal tags are never moved. No public commit or tag is pushed and the URL is never printed, so it works where the internal `main` is protected, needs a review and requires signed commits. `mise run test-sync` tests it against local bare repositories ([#33](https://github.com/dansailer/mise-ghe-plugin/pull/33), [#34](https://github.com/dansailer/mise-ghe-plugin/pull/34)).
- README: section "Updating the plugin from an internal mirror" on how internal consumers pick up new plugin tags.

### Changed

- Development: tools are pinned to exact versions and locked in `mise.lock`. Tasks are renamed `lint-actions`, `lint-shell` and `fmt-check` (were `lint:actions`, `lint:shell`, `fmt:check`), and `lint-actions-online` runs jactionlint's online checks weekly and on workflow changes.
- CI: workflows start with no permissions and grant `contents: read` per job; Dependabot checks actions weekly and groups them into one PR; `.github/CODEOWNERS` added.

## [2.0.0] - 2026-12-16

The options shared with mise's `github:` backend now mean the same in both, so tool entries can move between the backends. See [Upgrading from 1.x](README.md#upgrading-from-1x).

### Breaking

- `asset_pattern` is a glob for the whole asset name (`*`, `?`, case-sensitive) with `{{ version }}`, `{{ os() }}` and `{{ arch() }}` templates. It replaces platform detection, and the shortest matching name wins. A 1.x substring such as `asset_pattern = "linux-amd64"` becomes `matching = "linux-amd64"`; the error for a pattern without wildcards says so.
- `matching` filters the assets and then selects the asset for the current platform. It no longer accepts assets for another platform; use `asset_pattern` for those.
- `MISE_GITHUB_ENTERPRISE_TOKEN` and `GHE_API_URL` are no longer read; use `MISE_GHE_TOKEN` and `MISE_GHE_API_URL`. One shared token cannot serve several instances, and `github:` sends `MISE_GITHUB_ENTERPRISE_TOKEN` to every Enterprise host.
- `rename_exe` renames the main executable of an extracted archive (the one named after the repository, else one whose name contains it, else the first). For a single-file asset it still works like `bin`.
- An archive's top-level directory is removed only when it is the archive's only entry. Archives with files at the root or several top-level directories (`completions/`, `manpages/`) keep their layout instead of being flattened. `strip_components = "1"` restores the old behaviour.

### Added

- Several GitHub instances: install the plugin once per instance under different names (e.g. `ghe` for GitHub Enterprise Server and `ghec` for GitHub Enterprise Cloud). Each copy reads the variables of its own name, `MISE_<NAME>_API_URL`, `MISE_<NAME>_TOKEN`, `MISE_<NAME>_TOKEN_HOSTS`, `MISE_<NAME>_VERIFY` and `MISE_<NAME>_ALLOW_GITHUB_TOKEN`, and a token is never sent to another instance's host. Installed as `ghe`, nothing changes.
- `strip_components` tool option (`0` or `1`).
- A missing repository is reported as such: the error says whether the owner exists and suggests repositories with the same name, e.g. `Did you mean platform-team/deploy-cli?`.
- On Linux and macOS, programs in an archive whose execute bit was lost (zip files made on Windows) get it back.
- A warning when an archive installed on Linux or macOS contains only Windows programs.
- `mise.toml` with the development tools and `check`, `test`, `lint`, `lint:actions` (jactionlint), `lint:shell` (shellcheck), `fmt` and `smoke` tasks. CI installs the same tools with `jdx/mise-action` and runs `mise run check`.
- CI tests the oldest supported mise (2026.11.0), and installs archives with files at the root (fzf), several top-level directories (goreleaser), a glob `asset_pattern` with templates and `rename_exe`. Actions are pinned to commit SHAs, and Dependabot waits 7 days before proposing a new release.

### Changed

- Downloads are verified with mise's checksum module on mise 2026.12.0 and newer; older mise still uses `sha256sum`, `shasum` or `certutil`.
- Warnings about a withheld token variable appear only when no other source supplied a token, so a working gh login no longer prints them.
- A refused download names the download host and the API host.
- `test/smoke.sh` ignores the state of a shell with `mise activate` and keeps mise shims off `PATH`.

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

[Unreleased]: https://github.com/dansailer/mise-ghe-plugin/compare/v2.1.0...HEAD
[2.1.0]: https://github.com/dansailer/mise-ghe-plugin/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/dansailer/mise-ghe-plugin/compare/v1.0.0...v2.0.0
[1.0.0]: https://github.com/dansailer/mise-ghe-plugin/compare/v0.1.0...v1.0.0
[0.1.0]: https://github.com/dansailer/mise-ghe-plugin/releases/tag/v0.1.0
