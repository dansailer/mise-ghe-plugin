# mise-ghe-plugin

[![CI](https://github.com/dansailer/mise-ghe-plugin/actions/workflows/ci.yml/badge.svg)](https://github.com/dansailer/mise-ghe-plugin/actions/workflows/ci.yml)

A [mise](https://mise.jdx.dev) backend plugin that installs tools from **GitHub Enterprise** release assets.

Configure your GitHub Enterprise host **once**, centrally, and every tool released on it works as `ghe:org/repo`. Nobody has to register tools in a shared list first:

```sh
mise use ghe:platform-team/deploy-cli
mise use ghe:data-team/schema-lint@2.1
```

Teams publish releases on GHE as they already do, and developers install them like any public tool.

---

## Why `ghe:` instead of `github:` with `api_url`?

mise's built-in [`github:` backend](https://mise.jdx.dev/dev-tools/backends/github.html) can also install from GitHub Enterprise, but only per tool: there is no global API URL setting. Every tool needs its own `api_url`, written into every project that uses it or kept in a centrally maintained and synced `[tool_alias]` list:

```toml
# github: backend — one entry per tool, maintained and distributed by someone
[tool_alias]
deploy-cli  = "github:platform-team/deploy-cli[api_url=https://github.mycompany.com/api/v3]"
schema-lint = "github:data-team/schema-lint[api_url=https://github.mycompany.com/api/v3]"
# ... and a new line for every new internal tool
```

```toml
# ghe: backend — once, for every tool on the host
[plugins]
ghe = "https://github.com/dansailer/mise-ghe-plugin#v2.1.0"

[env]
MISE_GHE_API_URL = "https://github.mycompany.com/api/v3"
```

| | `ghe:` (this plugin) | `github:` + `api_url` |
|---|---|---|
| Configuration for a new internal tool | none | `api_url` per tool, or a new `[tool_alias]` entry everyone must receive |
| Tool names in `mise.toml` | `ghe:org/repo` | `github:org/repo[api_url=...]` or an alias |
| Several instances, e.g. GHES and ghe.com | the plugin installed once per instance: `ghe:org/repo`, `ghec:org/repo` ([how](#several-github-instances)) | `api_url` per tool |
| gh login stored in the macOS Keychain or Windows Credential Manager | works (runs `gh auth token`) | needs a [`credential_command`](https://mise.jdx.dev/dev-tools/github-tokens.html#credential-command) |
| `GITHUB_TOKEN` / `MISE_GITHUB_TOKEN` | only sent to github.com unless allowed | also sent to Enterprise hosts |
| Wrong org or repo name | says which part is wrong and suggests the right repository | `404 Not Found` with the URL |
| [`mise.lock`](https://mise.jdx.dev/dev-tools/mise-lock.html) with URLs and checksums | **no**: mise does not record them for backend plugins yet | yes |
| `filter_bins`, `bin_path`, `version_prefix`, per-platform options, `matching_regex`, `checksum` | no | yes |

Use `ghe:` when the point is that any team can publish a tool on GHE and anyone can install it without central bookkeeping. Use `github:` when you need lockfiles with recorded checksums, or one of the options only it has.

The common options (`asset_pattern` with its templates, `matching`, `bin`, `rename_exe` as a string, `strip_components`, `prerelease`, `api_url`) mean the same in both, so a tool entry can usually move from one backend to the other by changing its prefix. Differences: `matching` is case-insensitive here, a single binary is named after the repository unless `bin` is set, and `rename_exe` has no table form.

---

## Requirements

- [mise](https://mise.jdx.dev) 2026.11.0 or newer. CI tests 2026.11.0 and the latest release.
- GitHub Enterprise Server (`https://<host>/api/v3`), GitHub Enterprise Cloud with data residency (`https://api.<subdomain>.ghe.com`) or github.com (`https://api.github.com`).
- Linux, macOS or Windows on x86-64 or Arm64.
- Optional: the [GitHub CLI](https://cli.github.com) (`gh`) for authentication.
- External programs, only when an asset needs them: `gzip`, `xz`, `bzip2` or `zstd` for single compressed binaries; `chmod` to mark installed binaries executable (not on Windows). With mise older than 2026.12.0, `sha256sum` or `shasum` (Linux, macOS) or `certutil` (Windows) for download verification.

---

## Install

Put this in a config file every developer gets: the global `~/.config/mise/config.toml`, the system config `/etc/mise/config.toml` that your device management distributes, or your dotfiles. mise installs the plugin from the `[plugins]` URL on first use:

```toml
[plugins]
ghe = "https://github.com/dansailer/mise-ghe-plugin#v2.1.0"

[tools]
github-cli = "latest"           # provides gh for authentication

[env]
MISE_GHE_API_URL = "https://ghe.example.com/api/v3"
```

`#v2.1.0` pins that release. Omit the tag to follow the default branch. Tags are listed in the [releases](https://github.com/dansailer/mise-ghe-plugin/releases).

For GitHub Enterprise Cloud with data residency, set `MISE_GHE_API_URL` to `https://api.<subdomain>.ghe.com`.

Then each developer logs in once and uses any tool on the host:

```sh
gh auth login --hostname ghe.example.com
mise use ghe:myorg/mytool
```

### Several GitHub instances

Install the plugin once per instance, under a different name. Each copy reads the variables of the name it was installed under: `MISE_<NAME>_API_URL`, `MISE_<NAME>_TOKEN` and so on, with the name in upper case and other characters than letters and digits replaced by `_` (`ghe-eu` → `MISE_GHE_EU_*`). For example, GitHub Enterprise Server and GitHub Enterprise Cloud with data residency:

```toml
[plugins]
ghe  = "https://github.com/dansailer/mise-ghe-plugin#v2.1.0"   # GitHub Enterprise Server
ghec = "https://github.com/dansailer/mise-ghe-plugin#v2.1.0"   # GitHub Enterprise Cloud (ghe.com)

[env]
MISE_GHE_API_URL  = "https://github.example.com/api/v3"
MISE_GHEC_API_URL = "https://api.example.ghe.com"   # ghe.com: api.<subdomain>.ghe.com, no /api/v3
```

```sh
gh auth login --hostname github.example.com
gh auth login --hostname example.ghe.com
mise use ghe:platform-team/deploy-cli      # from github.example.com
mise use ghec:data-team/schema-lint        # from example.ghe.com
```

Each instance's token is only sent to its own host, so `MISE_GHE_TOKEN` never reaches the `ghec` host and the other way round. Tools of the two instances are separate installs, even with the same `org/repo`.

---

## Authentication

The plugin resolves credentials in this order. Each token is sent only to the host and port in [Security](#security). A download URL on another port is refused.

| Priority | Source | Sent to |
|----------|--------|---------|
| 1 | Tool option `token` (avoid: never commit a token in `mise.toml`) | that tool's `api_url` ([Security](#security)) |
| 2 | `MISE_GHE_TOKEN` (`MISE_<NAME>_TOKEN` for an instance installed under another [name](#several-github-instances)) | the host of `MISE_GHE_API_URL`, and hosts listed in `MISE_GHE_TOKEN_HOSTS` ([Security](#security)) |
| 3 | `gh auth token` for the API hostname (recommended) | the host gh issued it for ([Security](#security)) |
| 4 | `MISE_GITHUB_TOKEN`, then `GITHUB_TOKEN`, then `GITHUB_API_TOKEN` | `github.com`, the GitHub Actions server (`GITHUB_SERVER_URL`, so a GHES runner's `GITHUB_TOKEN` works), or the hosts from row 2 when `MISE_GHE_ALLOW_GITHUB_TOKEN=1` ([Security](#security)) |

When no source supplies a token and a token variable was withheld from the host, mise prints a warning naming the variable (never its value) and how to allow it.

**Per-tool `api_url` on another host:** a tool whose `api_url` points at a different host does not receive `MISE_GHE_TOKEN`. For a second instance on its own host, [install the plugin under another name](#several-github-instances) instead. Log in with `gh auth login --hostname <host>`, or list the host explicitly:

```toml
[env]
MISE_GHE_API_URL     = "https://ghe.example.com/api/v3"
MISE_GHE_TOKEN_HOSTS = "ghe.other.example"   # comma-separated hostnames or URLs
```

**Recommended:** use `gh auth login`. The plugin calls `gh auth token` automatically, so no token env var is needed, and logins kept in the system keyring work too.

```sh
gh auth login --hostname ghe.example.com
# Requires: Contents: read (for private release assets)
```

> **If you get a 401 error:** Verify that the configured token or `gh` login is valid for the API host. If `gh` or its config cannot be found, check the [gh not found](#gh-not-found) section below.

### gh not found

If `github-cli` is in your mise config (as in [Install](#install)), the plugin declares it as a dependency: mise installs it first and puts its real `gh` binary on `PATH` for the plugin. Otherwise the plugin uses the `gh` on your `PATH`. mise's shims are never used, because they re-enter mise.

gh finds its own login in its standard config directory (`$XDG_CONFIG_HOME/gh` or `~/.config/gh` on Linux and macOS, `%APPDATA%\GitHub CLI` on Windows). Only if the hook environment has none of `HOME`, `USERPROFILE`, `XDG_CONFIG_HOME` or `APPDATA` does the plugin look for those directories above the mise data directory. `gh auth token` is given 15 seconds.

If your `gh` config is elsewhere, set `GH_CONFIG_DIR` in your global mise config:

```toml
[env]
GH_CONFIG_DIR = "/custom/path/to/gh-config"
```

---

## Environment variables

The names below are for the plugin installed as `ghe`. Installed under another name, it reads `MISE_<NAME>_...` instead (see [Several GitHub instances](#several-github-instances)).

| Variable | When required | Purpose |
|----------|--------------|---------|
| `MISE_GHE_API_URL` | Always (unless `api_url` set per tool) | GHE API root, e.g. `https://ghe.example.com/api/v3` |
| `MISE_GHE_TOKEN` | Private repos, no `gh` login | Token for the `MISE_GHE_API_URL` host |
| `MISE_GHE_TOKEN_HOSTS` | Token for a per-tool `api_url` host | Extra hosts (comma-separated) that may receive `MISE_GHE_TOKEN` |
| `MISE_GHE_VERIFY` | Optional | Download verification mode for all tools: `auto` (default), `required` or `off` (see [Download verification](#download-verification)) |
| `MISE_GHE_ALLOW_GITHUB_TOKEN` | Generic token for GHE | Set to `1` to also send the generic tokens to the `MISE_GHE_API_URL` host and `MISE_GHE_TOKEN_HOSTS` |
| `MISE_GITHUB_TOKEN` / `GITHUB_TOKEN` / `GITHUB_API_TOKEN` | Last resort | Generic token fallback, shared by all instances; sent only to `github.com` or the Actions server unless `MISE_GHE_ALLOW_GITHUB_TOKEN=1` |
| `GH_CONFIG_DIR` | Non-standard gh setup | Directory containing `hosts.yml` |

`MISE_GHE_API_URL` must use HTTPS. Trailing slashes are stripped. Userinfo (`user:pass@`) is rejected — use a token env var instead.

---

## Tool options

Supported release assets: archives (`.tar.gz`/`.tgz`, `.tar.xz`/`.txz`, `.tar.bz2`/`.tbz`/`.tbz2`, `.zip`), single compressed binaries (`.gz`, `.xz`, `.bz2`, `.zst`; not on Windows), and raw binaries. A single binary is installed as `bin` (default: the repo name).

| Option | Purpose |
|--------|---------|
| `api_url` | Override the GHE API root for one tool (use global `MISE_GHE_API_URL` instead when possible) |
| `asset_pattern` | Glob for the whole asset name (`*`, `?`, case-sensitive), e.g. `tool_*_linux_amd64.tar.gz`. Replaces platform detection; the shortest matching name wins. Accepts `{{ version }}`, `{{ os() }}` and `{{ arch() }}` (see below) |
| `matching` | Keep only assets whose name contains this text (case-insensitive), then pick the asset for the current platform |
| `bin` | Name of a single-file binary (default: repo name) |
| `rename_exe` | Rename the main executable after extracting an archive: the one named after the repo, else one whose name contains the repo name, else the first executable. For a single file it works like `bin` |
| `strip_components` | `1` always removes the archive's top-level directory, `0` never does. By default it is removed only when it is the archive's only entry |
| `prerelease` | `true` to list prereleases in `mise ls-remote` / `latest` (they can always be installed by exact version) |
| `token` | Per-tool token (use env vars instead) |
| `verify` | `auto`, `required` or `off`; overrides `MISE_GHE_VERIFY` for this tool |

Versions are the release tags with one leading `v`/`V` removed when a digit follows (`v1.2.3` → `1.2.3`; `jq-1.7.1` stays). `mise ls-remote` lists non-draft versions oldest → newest. Prereleases appear only with `prerelease = true`. `latest` is the release GitHub marks as *Latest*.

### Examples

Most tools only need a version:

```toml
[tools]
"ghe:myorg/mytool" = "1.2.3"
"ghe:myorg/suite"  = { version = "latest", matching = "cli", rename_exe = "suite" }
"ghe:myorg/other"  = { version = "latest", asset_pattern = "other_{{ version }}_{{ os() }}_{{ arch(x64='amd64') }}.tar.gz" }
```

`asset_pattern` templates, as in mise's `github:` backend:

- `{{ version }}`: the release version without its leading `v`
- `{{ os() }}`: `linux`, `macos` or `windows`
- `{{ arch() }}`: `x64` or `arm64`

`os` and `arch` take keyword arguments that rename a value: `{{ os(macos="darwin") }}`, `{{ arch(x64="x86_64", arm64="aarch64") }}`.

If one tool lives on a different GHE host, override `api_url` for that tool only:

```toml
[tools]
"ghe:myorg/mytool"   = "1.2.3"
"ghe:other/external" = { version = "latest", api_url = "https://ghe.other.example/api/v3" }
```

The same override works inline:

```text
ghe:org/repo[api_url=https://ghe.other.example/api/v3]@latest
```

All other tools continue to use the global `MISE_GHE_API_URL`.

### How the release asset is chosen

With `asset_pattern`, the shortest asset name that matches the glob is installed, whatever platform it names. Otherwise asset names are split into tokens (`tool_2.0_linux_amd64.tar.gz` → `tool`, `2.0`, `linux`, `amd64`), and the plugin picks the best-scoring asset for the current platform among those that pass `matching`:

- Checksum and signature files (`.sha256`, `.sha512`, `.sig`, `.pem`, `.intoto.jsonl`, `checksums.txt`, `SHA256SUMS`, …) and OS packages (`.deb`, `.rpm`, `.msi`, `.pkg`, `.dmg`, …) are never installed.
- Assets labelled for another OS or another architecture are rejected, so a missing build fails with the list of available assets instead of installing the wrong binary.
- One asset whose name has neither an OS nor an architecture is installed when it is the only such asset. Several unlabelled assets are ambiguous; set `asset_pattern` or `matching`. If such an archive turns out to hold only Windows programs on Linux or macOS, mise prints a warning.
- A native architecture beats a universal macOS binary (`universal`, `darwin_all`), which beats an emulated one: `amd64` on Apple Silicon (Rosetta 2) and `amd64`/`x86` on Windows on Arm.
- Archives are preferred over bare binaries, `msvc` over `gnu` on Windows, and glibc over `musl` builds. Names with `debug`/`test` tokens score lower.

### How an archive is installed

An archive whose only entry is one directory (`tool-1.2.3/…`) is installed without that directory. Any other archive, such as one with files at its root or several top-level directories (`tool`, `completions/`, `manpages/`), is installed as it is. `strip_components` overrides this. mise puts `bin/` and the install directory on `PATH`.

On Linux and macOS, programs whose execute bit the archive lost, as happens with zip files made on Windows, get it back. Only files that start like a program (ELF, Mach-O or a `#!` script) in the install directory and `bin/` are changed.

---

## Download verification

After downloading a release asset, the plugin checks its SHA-256 against the first of these that the release publishes:

1. the asset's `digest`, which GitHub computes for assets uploaded since mid-2025 and returns in the API (GHE versions that support it do the same)
2. a sidecar asset named `<asset>.sha256`, `<asset>.sha256sum` or `<asset>.sha256.txt` (e.g. ripgrep)
3. a release-wide list such as `checksums.txt`, `*_checksums.txt`, `SHA256SUMS` or `sha256sum.txt` that has a line for the asset (e.g. GitHub CLI)

A mismatch always fails the install. When nothing is published:

| Mode | Behaviour |
|------|-----------|
| `auto` (default) | warn and install unverified |
| `required` | fail the install |
| `off` | skip verification (no checksum downloads) |

Set the mode globally with `MISE_GHE_VERIFY` or per tool with the `verify` option. Hashing uses mise's checksum module (mise 2026.12.0 and newer), or `sha256sum`/`shasum` (Linux, macOS) or `certutil` (Windows) on older mise.

A checksum from the same release protects against corrupted or swapped downloads, not against a compromised release. For that, check the project's signatures or attestations (e.g. `gh attestation verify`).

mise does not record download URLs or checksums in `mise.lock` for backend plugins, so `mise install --locked` re-resolves `ghe:` tools from the API. If you need checksums pinned in a lockfile, use the `github:` backend for that tool (see [Why `ghe:`](#why-ghe-instead-of-github-with-api_url)).

---

## Upgrading from 1.x

2.0.0 aligns the options shared with mise's `github:` backend and removes two variable names. Check tool entries and environment variables that set these:

| Setting | 1.x | 2.0.0 | What to change |
|--------|-----|-------|----------------|
| `asset_pattern` | substring of the name, any platform | glob for the whole name, with templates | `asset_pattern = "linux-amd64"` becomes `matching = "linux-amd64"` (platform detection stays on) or `asset_pattern = "*linux-amd64*"` (exactly that asset). The error message for a pattern without wildcards says so |
| `matching` | same as `asset_pattern`, any platform | filter, then platform detection | an asset for another platform now needs `asset_pattern` |
| `rename_exe` | deprecated synonym of `bin` | renames the main executable of an archive; still names a single file | nothing for single binaries |
| `MISE_GITHUB_ENTERPRISE_TOKEN` | token for the GHE host | removed | use `MISE_GHE_TOKEN` (or `gh auth login`). The name meant something else in mise's `github:` backend, and one token cannot serve [several instances](#several-github-instances) |
| `GHE_API_URL` | older name of `MISE_GHE_API_URL` | removed | use `MISE_GHE_API_URL` |
| archive layout | top-level directory always removed, and every top-level directory flattened | top-level directory removed only when it is the only entry | archives with files at the root or several directories keep their layout; set `strip_components = "1"` for the old behaviour |

---

## Troubleshooting

Run the command again with `MISE_DEBUG=1` to see the API URL, the chosen release and the chosen asset. Tokens are never logged, but check the output before you share it.

| Symptom | Likely cause |
|---------|--------------|
| `Repository org/repo not found` | The message says whether the owner exists and suggests repositories with the same name. GitHub also answers 404 when the token cannot see a private repository: check `gh auth status --hostname <host>` and that the token has Contents: read on the repository. |
| `404` for every repository | `api_url` is not the API root. GHES needs `https://<host>/api/v3`. github.com needs `https://api.github.com`. GitHub Enterprise Cloud with data residency needs `https://api.<subdomain>.ghe.com`. |
| `401` | The token is missing, invalid or expired, or it was withheld from that host (mise prints a warning; see [Authentication](#authentication)). |
| `403` | The token lacks access (fine-grained token without the repository, or SAML SSO not authorized), or the API rate limit was hit. Anonymous requests have a much lower limit. |
| `No matching release asset for this platform` | The release has no build for your OS/architecture, or names it unusually. Set `asset_pattern` or `matching` (see [How the release asset is chosen](#how-the-release-asset-is-chosen)). |
| `contains only Windows programs` | The release's only asset is a Windows build whose name does not say so. Ask the tool's maintainers to publish per-platform assets with the OS in the name. |
| `Unknown version` | The version does not match a release tag (`v` is optional) or name. `mise ls-remote ghe:org/repo` lists them. |
| gh is not used | See [gh not found](#gh-not-found). |

---

## Security

- A token is sent only over HTTPS, and only to the API host and port. A download must use that same host and port. `api.github.com` is paired with `github.com`, and `api.<tenant>.ghe.com` is paired with `<tenant>.ghe.com`. Other `api.` names are different hosts. Which credential is used is in [Authentication](#authentication).
- The tool option `token` ends up in `mise.toml`. Prefer `gh auth login` or an environment variable, and never commit a token.
- Release assets are installed as published. Only install from repositories you trust.

To report a vulnerability, see [SECURITY.md](SECURITY.md).

---

## Updating the plugin from an internal mirror

Internal users install the plugin from the internal repository, whose tags `mise run sync-internal` creates with the same names as the public releases. Pin the plugin to a tag in `[plugins]`:

```toml
[plugins]
ghe = "https://ghe.example.com/org/mise-ghe-plugin.git#v2.1.0"
```

The same pin works on the command line: `mise plugins install ghe 'https://ghe.example.com/org/mise-ghe-plugin.git#v2.1.0'`.

mise does not move a tag pin by itself:

- `mise plugins update [name]` (alias `mise plugins upgrade`) updates the ref the plugin is checked out at. A tag or commit is detached, so it stays where it is. Only a plugin that follows a branch moves to newer commits.
- `mise plugins update ghe#v2.1.0` checks out that tag, but does not change `mise.toml`.
- `mise upgrade --bump`, with or without `--global`, only updates tool versions in `[tools]`. It never touches plugin refs.
- Changing the tag in `[plugins]` does not move an installed plugin. `mise install` only warns that the installed plugin no longer matches; `mise plugins install --force ghe` reinstalls it from `[plugins]`.

Neither Renovate's mise manager nor Dependabot updates `[plugins]` entries. To pick up new releases, update the pin in the shared config and reinstall:

```sh
git ls-remote --tags --refs https://ghe.example.com/org/mise-ghe-plugin.git   # list the internal tags
mise plugins install --force ghe                                            # after changing #v2.1.0 to the new tag
```

Commit the new pin so every developer gets it. Tracking the internal `main` instead (no `#ref`) makes `mise plugins update` pick up each merged sync, but gives up the reviewed, pinned release.

Verified with mise 2026.11.9.

## Development

With mise installed, `mise install && mise run check` runs what CI runs, and `mise tasks` lists every task. Tests, lint, and checks against a real GitHub Enterprise host are in [CONTRIBUTING.md](CONTRIBUTING.md).

To keep a copy on an internal GitHub, put its URL in `.internal-remote` (gitignored) and run `mise run sync-internal`. It proposes one signed snapshot commit of `main` from `origin`, without `.github/workflows`, through the branch `sync/public-main` and a pull request into the internal `main`, and, once that is merged, adds signed tags on the internal `main` for the public tags on that commit. No public commit is pushed, so it works where the internal `main` is protected, needs a review and requires signed commits. See [Syncing to an internal mirror](CONTRIBUTING.md#syncing-to-an-internal-mirror).

---

## Uninstall

```sh
# Remove each ghe: tool from the global config, then remove the plugin and its installs
mise unuse --global 'ghe:myorg/mytool'       # repeat for each ghe: tool
mise plugins uninstall --purge ghe

# Remove the env vars from the global config
mise unset --global MISE_GHE_API_URL

# Remove the github-cli tool if it was added for this plugin
mise unuse --global github-cli
```

The `[plugins]` entry (`ghe = "..."`) has no CLI removal command — delete that line from `~/.config/mise/config.toml` manually.

---

## License

[MIT](LICENSE)
