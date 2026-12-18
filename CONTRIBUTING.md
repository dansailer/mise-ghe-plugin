# Contributing

Thanks for helping. Bug reports, fixes and new asset formats are welcome.

## Before you start

- For a bug, open an issue with the [bug report form](https://github.com/dansailer/mise-ghe-plugin/issues/new/choose). Redact tokens from any output you paste.
- For a larger change, open an issue first so we can agree on the approach.
- For a security problem, follow [SECURITY.md](SECURITY.md) instead of opening an issue.

## Layout

| Path | Contents |
|------|----------|
| `metadata.lua` | Plugin name, version and dependencies |
| `hooks/` | The mise backend hooks: list versions, install, exec env |
| `lib/ghe.lua` | All logic: API URL, tokens, release and asset selection, download, install |
| `test/ghe_check.lua` | Offline unit tests; mise's Lua modules (`http`, `cmd`, `file`, ...) are stubbed |
| `test/smoke.sh` | End-to-end install with a real mise, used by CI |
| `test/sync_internal_test.sh` | Tests `scripts/sync-internal.sh` against local bare repositories |
| `scripts/sync-internal.sh` | `mise run sync-internal`: propose a signed snapshot of `main` as a pull request on an internal copy, and tag the merged `main` |
| `mise.toml`, `mise.lock` | Development tools (pinned and locked) and tasks |

The plugin runs in mise's embedded Lua 5.1. Only use the [mise Lua modules](https://mise.jdx.dev/plugin-lua-modules.html) and the Lua standard library.

## Checks

The repository's `mise.toml` pins the tools (LuaJIT, stylua, luacheck, jactionlint, shellcheck), `mise.lock` locks their downloads, and `mise.toml` defines the tasks. CI installs the same tools with [`jdx/mise-action`](https://github.com/jdx/mise-action) and runs the same tasks:

```sh
mise install                  # once
mise tasks                    # list the tasks
mise run check                # everything below except smoke, as CI runs it
mise run test                 # unit tests
mise run test-sync            # sync-internal against local bare repositories
mise run lint                 # luacheck
mise run lint-actions         # jactionlint: workflows and dependabot.yml (shellcheck checks their run: scripts)
mise run lint-shell           # shellcheck scripts/ and test/
mise run fmt                  # format with stylua (fmt-check only checks)
mise run smoke                # end-to-end installs from public github.com (see below)
mise run lint-actions-online  # jactionlint online checks; CI runs them weekly and on workflow changes
```

Actions in the workflows are pinned to commit SHAs with the version in a comment; Dependabot updates them after a 7-day cooldown. jactionlint reports an unpinned action.

luacheck publishes only a Linux binary. On macOS and Windows install it with `luarocks install luacheck` or `brew install luacheck`. The unit tests run on LuaJIT locally, which implements Lua 5.1; CI also runs them on PUC Lua 5.1 (`LUA=lua5.1 mise run test` does the same locally).

For behaviour changes, add a test to `test/ghe_check.lua` that fails without your change.

## Testing with mise

Link your checkout and use isolated mise directories so your own setup is untouched:

```sh
export MISE_DATA_DIR=$PWD/.tmp/data MISE_CACHE_DIR=$PWD/.tmp/cache MISE_STATE_DIR=$PWD/.tmp/state \
       MISE_CONFIG_DIR=$PWD/.tmp/config MISE_GLOBAL_CONFIG_FILE=$PWD/.tmp/config.toml
mise plugins link --force ghe .
```

Public github.com repositories work for most checks (`MISE_GHE_API_URL=https://api.github.com`). Set `MISE_GHE_TOKEN` (for example to `gh auth token --hostname github.com`) to avoid the anonymous rate limit:

```sh
test/smoke.sh 'ghe:BurntSushi/ripgrep@14.1.1=rg' 'ghe:jqlang/jq@jq-1.7.1=jq'
MISE_DEBUG=1 mise install ghe:BurntSushi/ripgrep@14.1.1
```

The plugin is linked under every name the arguments use, so `test/smoke.sh 'ghe:jqlang/jq@jq-1.7.1=jq' 'ghec:junegunn/fzf@0.56.3=fzf'` also tests a second instance; it defaults to the same API URL and token unless `MISE_GHEC_API_URL` / `MISE_GHEC_TOKEN` are set. `test/smoke.sh` uses its own mise directories and ignores the state of a shell with `mise activate`, so it does not touch your setup.

### Against a real GitHub Enterprise Server

```sh
export MISE_GHE_API_URL=https://ghe.example.com/api/v3
gh auth login --hostname ghe.example.com       # or export MISE_GHE_TOKEN
mise ls-remote ghe:org/known-tool
mise install ghe:org/known-tool@<version>
mise exec ghe:org/known-tool@<version> -- <binary> --version
```

Expect:

- `ls-remote` prints versions oldest → newest, without a leading `v` for `vX.Y.Z` tags.
- `install` downloads the asset from the API asset URL with `Accept: application/octet-stream`, and sends the token only to an accepted host for `api_url` (see the README security section).
- A private repository without a token fails with a 404 that says no token was sent.
- A wrong owner or repository name fails with a message that says which part is wrong and suggests repositories with the same name.

Never print or log a token, and never interpolate paths or tokens into `cmd.exec` command strings: pass them through `env`.

## Syncing to an internal mirror

Development happens on public GitHub, but the plugin is used internally, and mise downloads it from the internal repository's tags. `mise run sync-internal` updates that internal copy through a pull request. Put the internal URL in `.internal-remote` once; the file is gitignored, so the URL stays out of git history and `.git/config`:

```sh
echo 'git@ghe.example.com:org/mise-ghe-plugin.git' > .internal-remote
gh auth login --hostname ghe.example.com   # optional: lets the task open the pull request
mise run sync-internal
```

The internal `main` is protected, needs a review and requires signed commits, and the GitHub Actions workflows do not run on the internal server. So no public commit or tag is ever pushed. Instead:

- `main`: the task builds a tree equal to `origin`'s `main` without `.github/workflows`, and creates one new commit with that tree on top of the current internal `main`. The commit is signed with your git signing key (`git commit-tree -S`, GPG or SSH as configured), with the message `sync: public main <short-sha>` and a `Public-Commit: <sha>` trailer. It is pushed to the branch `sync/public-main` (`SYNC_BRANCH=<name>` changes it), never to the internal `main`. The task then opens a pull request into `main` with `gh`, reuses the open one, or prints the compare link if `gh` is missing or not logged in to the host. Any merge method works.
- If the internal `main` already has that tree, it prints `already in sync` and opens no pull request. If the sync branch already holds the same signed snapshot, it is reused.
- Tags: only public tags on the synced `main` commit are added; tags on older commits are skipped. While the pull request is open they are pending (the task and the pull request say so). Once the snapshot is merged, rerun the task: it creates a signed annotated tag with exactly the same name (`git tag -s`) on the internal `main`, so the tag points at the reviewed commit whatever merge method was used. Existing internal tags are never moved or overwritten; if one has different content, the task warns. A rejected tag push is a warning, and the task still exits 0.
- If the internal repository has no `main` yet, the first run pushes the snapshot to the sync branch only. Rename that branch to `main` once in the repository's branch settings, then rerun.
- The internal history therefore has one commit per sync, each signed, and no workflow files.

Prerequisites:

- A signing key configured in git, for example `git config --global gpg.format ssh` and `git config --global user.signingkey ~/.ssh/id_ed25519.pub`. Without one the task stops with a message.
- Permission to push the sync branch and tags on the internal repository.
- `gh` logged in to the internal host, if the task should open the pull request.

Other notes: blank lines and lines starting with `#` in `.internal-remote` are ignored, and exactly one URL is allowed. The URL is not printed; git errors show `<internal>` in its place. The pull request or compare link on the last line is the one exception, because it has to name the host. The task refuses to run if `.internal-remote` is tracked or not ignored.

## Commits and pull requests

- Use [Conventional Commits](https://www.conventionalcommits.org): `fix(install): ...`, `feat: ...`, `docs: ...`, `ci: ...`.
- Keep pull requests focused on one change and add a line to the `Unreleased` section of [CHANGELOG.md](CHANGELOG.md).
- CI (lint, unit tests, smoke installs on Linux, macOS and Windows) must pass.
