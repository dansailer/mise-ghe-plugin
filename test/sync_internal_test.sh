#!/usr/bin/env bash
# Tests scripts/sync-internal.sh against local bare repositories: an "origin"
# and an "internal" copy, both in a temporary directory. The internal copy
# rejects pushes to main, like a protected branch. Commits and tags are signed
# with a throwaway SSH key, and gh is stubbed through PATH.
set -euo pipefail

script="$(cd "$(dirname "$0")/.." && pwd)/scripts/sync-internal.sh"
plugin_src="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Ignore the user's git configuration (signing, hooks, default branch).
export GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
: >"$GIT_CONFIG_GLOBAL"

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}
# run_sync <expected exit: 0 or 1> [VAR=value ...]; output in $tmp/out
run_sync() {
    local want="$1" status=0
    shift
    (cd "$tmp/work" && env "$@" "$script") >"$tmp/out" 2>&1 || status=$?
    if [ "$status" -ne "$want" ]; then
        cat "$tmp/out" >&2
        fail "exit $status, want $want"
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
I() { git -C "$tmp/internal.git" "$@"; }
iref() { I rev-parse -q --verify "$1" 2>/dev/null || true; }
origin_main() { git -C "$tmp/origin.git" rev-parse main; }
# Expected internal tree: a public commit's tree without .github/workflows.
stripped_tree() {
    local idx="$tmp/expect-index"
    rm -f "$idx"
    GIT_INDEX_FILE="$idx" git -C "$tmp/origin.git" read-tree "$1"
    GIT_INDEX_FILE="$idx" git -C "$tmp/origin.git" rm -r -q -f --cached --ignore-unmatch .github/workflows >/dev/null
    GIT_INDEX_FILE="$idx" git -C "$tmp/origin.git" write-tree
}
has_workflows() { grep -q '^\.github/workflows/' <<<"$(I ls-tree -r --name-only "$1")"; }
commit_signed() { grep -q '^gpgsig' <<<"$(I cat-file -p "$1")"; }
# No commit reachable from the internal refs may be a public commit.
no_public_commits() {
    local c
    for c in $(I rev-list --all); do
        if git -C "$tmp/origin.git" cat-file -e "$c^{commit}" 2>/dev/null; then
            fail "public commit $c reached the internal repository"
        fi
    done
}

ssh-keygen -q -t ed25519 -N '' -C test -f "$tmp/signing-key"
git config --file "$GIT_CONFIG_GLOBAL" gpg.format ssh
git config --file "$GIT_CONFIG_GLOBAL" user.signingkey "$tmp/signing-key.pub"

git init --quiet --bare -b main "$tmp/origin.git"
git init --quiet --bare -b main "$tmp/internal.git"
cat >"$tmp/internal.git/hooks/pre-receive" <<'EOF'
#!/bin/sh
while read -r _ _ ref; do
    if [ "$ref" = refs/heads/main ]; then
        echo "protected branch" >&2
        exit 1
    fi
    if [ -f reject-tags ]; then
        case "$ref" in refs/tags/*) echo "tags are protected" >&2; exit 1 ;; esac
    fi
done
EOF
chmod +x "$tmp/internal.git/hooks/pre-receive"

git init --quiet -b main "$tmp/work"
cd "$tmp/work"
printf '.internal-remote\n' >.gitignore
mkdir -p .github/workflows
printf 'name: CI\n' >.github/workflows/ci.yml
printf 'one\n' >file.txt
cp -R "$plugin_src/metadata.lua" "$plugin_src/hooks" "$plugin_src/lib" .
git add .
git commit --quiet -m one
git tag v1.0.0 # lightweight, on the first commit
git remote add origin "$tmp/origin.git"
git push --quiet origin main v1.0.0
printf 'two\n' >file.txt
git commit --quiet -am two
printf 'name: Other\n' >.github/workflows/other.yml
# ci.yml differs between v1.0.0 and main, so stripping v1.0.0 in the work
# tree must not trip git rm's up-to-date check.
printf 'name: CI\non: push\n' >.github/workflows/ci.yml
git add . && git commit --quiet -m workflows
git tag -a v2.0.0 -m v2 # annotated, on main
git push --quiet origin main v2.0.0
# Local work that is not on origin must not reach the internal copy.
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

printf '%s\n' "$url" >"$tmp/work/.internal-remote"
run_sync 1 SYNC_BRANCH=main
expect_out "must not be main"
run_sync 1 "SYNC_BRANCH=bad..name"
expect_out "not a valid branch name"

# No signing key: fail clearly before pushing anything.
cp "$GIT_CONFIG_GLOBAL" "$tmp/gitconfig.signed"
git config --file "$GIT_CONFIG_GLOBAL" --unset user.signingkey
run_sync 1
expect_out "no signing key configured"
[ -z "$(I for-each-ref)" ] || fail "pushed without a signing key"
cp "$tmp/gitconfig.signed" "$GIT_CONFIG_GLOBAL"

# First sync into an empty internal repository.
printf '# internal mirror\n\n  %s  \n' "$url" >"$tmp/work/.internal-remote"
run_sync 0
expect_out "pushed signed snapshot of main"
not_leaked "$tmp/internal.git"
snap="$(iref refs/heads/sync/public-main)"
[ -n "$snap" ] || fail "sync branch not pushed"
[ -z "$(iref refs/heads/main)" ] || fail "internal main was pushed"
[ "$(I rev-parse "$snap^{tree}")" = "$(stripped_tree "$(origin_main)")" ] || fail "snapshot tree is not main without workflows"
has_workflows "$snap" && fail "snapshot contains workflows"
grep -qx file.txt <<<"$(I ls-tree -r --name-only "$snap")" || fail "snapshot lost files"
commit_signed "$snap" || fail "snapshot commit is not signed"
[ -z "$(I rev-parse "$snap^@" )" ] || fail "first snapshot should have no parent"
grep -qx "Public-Commit: $(origin_main)" <<<"$(I cat-file -p "$snap")" || fail "Public-Commit trailer missing"
grep -q "^sync: public main " <<<"$(I cat-file -p "$snap")" || fail "snapshot subject"
no_public_commits

# Tags: none before the merge. v2.0.0 is on public main and pending,
# v1.0.0 is on an older commit and skipped.
[ -z "$(I for-each-ref refs/tags/)" ] || fail "tags pushed before the merge"
expect_out "tags v2.0.0 are added once the pull request is merged"
[ -z "$(iref refs/tags/local-only)" ] || fail "local tag pushed"
! grep -qF "$tmp/internal.git" <<<"$(git -C "$tmp/work" config --list)" || fail "URL stored in .git/config"
[ -z "$(git -C "$tmp/work" for-each-ref refs/sync-internal/)" ] || fail "temporary refs left behind"
[ -z "$(git -C "$tmp/work" tag -l | grep -vx -e v1.0.0 -e v2.0.0 -e local-only || true)" ] || fail "local tags changed"
expect_out "not a GitHub URL"
expect_out "has no main branch, so no pull request can be opened"
grep -q "staged content different" "$tmp/out" && fail "git rm failed while stripping a tag"

# Rerun before the merge: same snapshot reused, nothing new.
run_sync 0
expect_out "already has the signed snapshot"
[ "$(iref refs/heads/sync/public-main)" = "$snap" ] || fail "rerun replaced the snapshot"

# Merge the snapshot into internal main (squash, to show any method works)
# and delete the sync branch.
I fetch --quiet "$tmp/internal.git" sync/public-main:refs/heads/main 2>/dev/null || true
[ "$(iref refs/heads/main)" = "$snap" ] || fail "could not set internal main"
I update-ref -d refs/heads/sync/public-main

run_sync 0
expect_out "already in sync"
[ -z "$(iref refs/heads/sync/public-main)" ] || fail "sync branch created although already in sync"
expect_out "pushed 1 signed tag(s) on the internal main"
[ "$(I cat-file -t refs/tags/v2.0.0)" = tag ] || fail "v2.0.0 is not an annotated tag"
grep -q 'BEGIN SSH SIGNATURE' <<<"$(I cat-file -p refs/tags/v2.0.0)" || fail "v2.0.0 is not signed"
[ "$(iref 'refs/tags/v2.0.0^{commit}')" = "$snap" ] || fail "v2.0.0 should point at the internal main"
[ -z "$(iref refs/tags/v1.0.0)" ] || fail "tag on an older public commit pushed"
no_public_commits
run_sync 0
expect_out "no missing tags on main"

# New public commit: new snapshot, parented on the internal main.
echo three >>"$tmp/work/file.txt"; git -C "$tmp/work" commit --quiet -am three
git -C "$tmp/work" push --quiet origin main
run_sync 0
snap2="$(iref refs/heads/sync/public-main)"
[ "$(I rev-parse "$snap2^")" = "$snap" ] || fail "snapshot not parented on internal main"
[ "$(I rev-parse "$snap2^@")" = "$snap" ] || fail "snapshot has more than one parent"
[ "$(I rev-parse "$snap2^{tree}")" = "$(stripped_tree "$(origin_main)")" ] || fail "second snapshot tree"
commit_signed "$snap2" || fail "second snapshot not signed"
[ "$(iref refs/heads/main)" = "$snap" ] || fail "internal main changed"
no_public_commits

# Public main moves again before the merge: the sync branch is replaced.
echo four >>"$tmp/work/file.txt"; git -C "$tmp/work" commit --quiet -am four
git -C "$tmp/work" push --quiet origin main
run_sync 0
snap3="$(iref refs/heads/sync/public-main)"
[ "$snap3" != "$snap2" ] || fail "sync branch not replaced"
[ "$(I rev-parse "$snap3^")" = "$snap" ] || fail "replaced snapshot not parented on internal main"
[ "$(I rev-parse "$snap3^{tree}")" = "$(stripped_tree "$(origin_main)")" ] || fail "replaced snapshot tree"

# SYNC_BRANCH override.
run_sync 0 SYNC_BRANCH=sync/other
[ -n "$(iref refs/heads/sync/other)" ] || fail "SYNC_BRANCH not used"

# Tag push rejected: warning, exit 0.
I fetch --quiet . sync/public-main:main 2>/dev/null || I update-ref refs/heads/main "$snap3"
touch "$tmp/internal.git/reject-tags"
git -C "$tmp/work" tag v3.0.0
git -C "$tmp/work" push --quiet origin v3.0.0
run_sync 0
expect_out "pushing tag v3.0.0 failed"
not_leaked "$tmp/internal.git"
[ -z "$(iref refs/tags/v3.0.0)" ] || fail "rejected tag exists"
rm "$tmp/internal.git/reject-tags"
run_sync 0
expect_out "already in sync"
[ "$(I cat-file -t refs/tags/v3.0.0)" = tag ] || fail "tag pushed after rejection lifted"
[ "$(iref 'refs/tags/v3.0.0^{commit}')" = "$snap3" ] || fail "v3.0.0 should point at the merged snapshot of main"
no_public_commits

# An existing internal tag is never moved; a differing one gets a warning.
I tag v9.0.0 "$snap"
git -C "$tmp/work" tag v9.0.0 "$(origin_main)"
git -C "$tmp/work" push --quiet origin v9.0.0
run_sync 0
expect_out "tag v9.0.0 already exists on the internal repository with different content; left unchanged"
[ "$(iref refs/tags/v9.0.0)" = "$snap" ] || fail "existing internal tag was moved"

# Consumers install the plugin from the internal tags: a fresh clone at a
# synced tag has the plugin files and no workflows.
git clone --quiet --branch v2.0.0 "$tmp/internal.git" "$tmp/consumer"
for f in metadata.lua hooks lib; do [ -e "$tmp/consumer/$f" ] || fail "clone at v2.0.0 lacks $f"; done
[ ! -e "$tmp/consumer/.github/workflows" ] || fail "clone at v2.0.0 has workflows"

gh_url="https://ghe.example.test/org/mise-ghe-plugin.git"
ssh_url="git@ghe.example.test:org/mise-ghe-plugin.git"
git config --file "$GIT_CONFIG_GLOBAL" "url.$url.insteadOf" "$gh_url"
git config --file "$GIT_CONFIG_GLOBAL" --add "url.$url.insteadOf" "$ssh_url"
git config --file "$GIT_CONFIG_GLOBAL" --add "url.$url.insteadOf" "ssh://git@ghe.example.test:2222/org/mise-ghe-plugin.git"
link="https://ghe.example.test/org/mise-ghe-plugin/compare/main...sync/public-main?expand=1"

# A PATH without gh.
mkdir -p "$tmp/nogh"
for c in bash git awk sed wc tr mktemp rm cat grep env dirname cp ssh-keygen; do
    ln -sf "$(command -v "$c")" "$tmp/nogh/$c"
done
echo five >>"$tmp/work/file.txt"; git -C "$tmp/work" commit --quiet -am five
git -C "$tmp/work" push --quiet origin main
for u in "$gh_url" "$ssh_url" "ssh://git@ghe.example.test:2222/org/mise-ghe-plugin.git"; do
    printf '%s\n' "$u" >"$tmp/work/.internal-remote"
    run_sync 0 PATH="$tmp/nogh"
    expect_out "$link"
    [ "$(grep -c 'ghe.example.test' "$tmp/out")" -eq 1 ] || { cat "$tmp/out" >&2; fail "host printed outside the link"; }
    [ "$(tail -n 1 "$tmp/out")" = "$link" ] || fail "link is not the last line"
done
grep -qi 'merge commit' "$tmp/out" && fail "mentions merge commit"

# gh stub: logs calls, lists no PR first, then an open one.
mkdir -p "$tmp/ghbin"
cat >"$tmp/ghbin/gh" <<'EOF'
#!/bin/sh
printf '%s %s\n' "$GH_HOST" "$*" >>"$GH_LOG"
case "$1 $2" in
"auth status") [ -f "$GH_LOG.authed" ] ;;
"pr list") if [ -f "$GH_LOG.open" ]; then echo "https://ghe.example.test/org/mise-ghe-plugin/pull/7"; fi ;;
"pr create")
    while [ $# -gt 0 ]; do
        [ "$1" = --body-file ] && cp "$2" "$GH_LOG.body"
        shift
    done
    echo "https://ghe.example.test/org/mise-ghe-plugin/pull/8"
    ;;
esac
EOF
chmod +x "$tmp/ghbin/gh"
export GH_LOG="$tmp/gh.log"
printf '%s\n' "$gh_url" >"$tmp/work/.internal-remote"

: >"$GH_LOG"
run_sync 0 PATH="$tmp/ghbin:$tmp/nogh"
expect_out "$link"
grep -q "pr create" "$GH_LOG" && fail "created a PR without login"

touch "$GH_LOG.authed"
: >"$GH_LOG"
git -C "$tmp/work" tag v5.0.0 && git -C "$tmp/work" push --quiet origin v5.0.0
run_sync 0 PATH="$tmp/ghbin:$tmp/nogh"
expect_out "https://ghe.example.test/org/mise-ghe-plugin/pull/8"
grep -q "add the signed tag(s) v5.0.0 on main" "$GH_LOG.body" || fail "PR body lacks the pending tag"
[ -z "$(iref refs/tags/v5.0.0)" ] || fail "tag pushed before the merge"
grep -q "ghe.example.test pr create --repo org/mise-ghe-plugin --base main --head sync/public-main" "$GH_LOG" ||
    { cat "$GH_LOG" >&2; fail "unexpected gh pr create call"; }
grep -q "signed snapshot" "$GH_LOG.body" || fail "PR body lacks snapshot description"

touch "$GH_LOG.open"
: >"$GH_LOG"
run_sync 0 PATH="$tmp/ghbin:$tmp/nogh"
expect_out "pull/7"
grep -q "pr create" "$GH_LOG" && fail "created a duplicate PR"

# Unreachable internal repository: error without the URL.
printf '%s\n' "file://$tmp/missing.git" >"$tmp/work/.internal-remote"
run_sync 1
expect_out "cannot read the internal repository"
not_leaked "missing.git"

# A tracked .internal-remote is refused.
printf '%s\n' "$url" >"$tmp/work/.internal-remote"
git -C "$tmp/work" add -f .internal-remote
run_sync 1
expect_out "tracked or not gitignored"

echo "sync_internal_test: ok"
