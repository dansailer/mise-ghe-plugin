#!/usr/bin/env bash
# Tests scripts/sync-internal.sh against local bare repositories: an "origin"
# and an "internal" mirror, both in a temporary directory.
set -euo pipefail

script="$(cd "$(dirname "$0")/.." && pwd)/scripts/sync-internal.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Ignore the user's git configuration (signing, hooks, default branch).
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}
# run_sync <expected exit: 0 or 1>; output in $tmp/out
run_sync() {
    local status=0
    (cd "$tmp/work" && "$script") >"$tmp/out" 2>&1 || status=$?
    if [ "$status" -ne "$1" ]; then
        cat "$tmp/out" >&2
        fail "exit $status, want $1"
    fi
}
expect_out() {
    grep -qF -- "$1" "$tmp/out" || { cat "$tmp/out" >&2; fail "output lacks: $1"; }
}
not_leaked() {
    if grep -qF -- "$1" "$tmp/out"; then
        cat "$tmp/out" >&2
        fail "output leaks the internal URL"
    fi
}

git init --quiet --bare -b main "$tmp/origin.git"
git init --quiet --bare -b main "$tmp/internal.git"
git init --quiet -b main "$tmp/work"
cd "$tmp/work"
printf '.internal-remote\n' >.gitignore
git add .gitignore
git commit --quiet -m one
git tag v1.0.0
git remote add origin "$tmp/origin.git"
git push --quiet origin main v1.0.0
# Local work that is not on origin must not reach the mirror.
git tag local-only
git commit --quiet --allow-empty -m unpushed
cd - >/dev/null
url="file://$tmp/internal.git"

# Missing, then comment-only file: fail with setup help.
run_sync 1
expect_out "echo 'git@ghe.example.com:"
printf '# internal mirror\n\n   \n' >"$tmp/work/.internal-remote"
run_sync 1
expect_out "no URL in .internal-remote"

# Two URLs are ambiguous.
printf '%s\n%s\n' "$url" "$url" >"$tmp/work/.internal-remote"
run_sync 1
expect_out "more than one URL"

# Comments, blank lines and surrounding whitespace around the URL.
printf '# internal mirror\n\n  %s  \n' "$url" >"$tmp/work/.internal-remote"
run_sync 0
expect_out "pushed main"
not_leaked "$tmp/internal.git"
[ "$(git -C "$tmp/internal.git" rev-parse main)" = "$(git -C "$tmp/origin.git" rev-parse main)" ] ||
    fail "internal main differs from origin main"
git -C "$tmp/internal.git" rev-parse -q --verify refs/tags/v1.0.0 >/dev/null || fail "tag v1.0.0 not pushed"
! git -C "$tmp/internal.git" rev-parse -q --verify refs/tags/local-only >/dev/null || fail "local tag pushed"
! grep -qF "$tmp/internal.git" <<<"$(git -C "$tmp/work" config --list)" || fail "URL stored in .git/config"
[ -z "$(git -C "$tmp/work" for-each-ref refs/sync-internal/)" ] || fail "temporary refs left behind"

# A second run changes nothing and succeeds.
run_sync 0

# A diverged mirror is reported without forcing and without the URL.
git clone --quiet "$tmp/internal.git" "$tmp/other"
git -C "$tmp/other" commit --quiet --allow-empty -m diverged
git -C "$tmp/other" push --quiet origin main
diverged="$(git -C "$tmp/internal.git" rev-parse main)"
run_sync 1
expect_out "push failed"
not_leaked "$tmp/internal.git"
[ "$(git -C "$tmp/internal.git" rev-parse main)" = "$diverged" ] || fail "diverged main was overwritten"

# A tracked .internal-remote is refused.
git -C "$tmp/work" add -f .internal-remote
run_sync 1
expect_out "tracked or not gitignored"

echo "sync_internal_test: ok"
