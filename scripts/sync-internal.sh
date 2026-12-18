#!/usr/bin/env bash
# Push main and the release tags of origin to an internal mirror.
#
#   mise run sync-internal
#
# The mirror's URL is read from .internal-remote in the repository root, a
# gitignored file, so the URL never reaches git history, .git/config or logs.
# It pushes what origin has (not local branches or tags) and never forces:
# a mirror whose main or tags diverged from origin is reported, not overwritten.
set -euo pipefail

root="$(git rev-parse --show-toplevel)"
cd "$root"
config=".internal-remote"

die() {
    printf 'sync-internal: %s\n' "$*" >&2
    exit 1
}

# Refuse a file git would commit: the URL is meant to stay private.
if [ -e "$config" ] && ! git check-ignore -q "$config"; then
    die "$config is tracked or not gitignored; add it to .gitignore (and git rm --cached it) first"
fi

url=""
if [ -f "$config" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        case "$line" in
        "" | "#"*) continue ;;
        esac
        [ -z "$url" ] || die "$config has more than one URL; keep exactly one"
        url="$line"
    done <"$config"
fi
if [ -z "$url" ]; then
    cat >&2 <<'EOF'
sync-internal: no URL in .internal-remote

Put the internal repository's URL in .internal-remote (gitignored), e.g.:

  echo 'git@ghe.example.com:org/mise-ghe-plugin.git' > .internal-remote
  echo 'https://ghe.example.com/org/mise-ghe-plugin.git' > .internal-remote

Blank lines and lines starting with # are ignored.
EOF
    exit 1
fi

# git names the remote in its errors, with or without credentials. Replace
# the URL, the URL without scheme and credentials, and the host.
rest="${url#*://}"
rest="${rest#*@}"
host="${rest%%[:/]*}"
redact() {
    local text="$1" secret
    for secret in "$url" "$rest" "$host"; do
        if [ -n "$secret" ]; then
            text="${text//"$secret"/<internal>}"
        fi
    done
    printf '%s\n' "$text" >&2
}

# Fetch origin's main and tags into a private namespace, so local branches,
# local tags and the remote-tracking refs stay untouched.
ns="refs/sync-internal"
clear_ns() {
    git for-each-ref --format='delete %(refname)' "$ns/" | git update-ref --stdin
}
trap clear_ns EXIT
clear_ns
git fetch --quiet --no-tags --no-write-fetch-head origin \
    "+refs/heads/main:$ns/heads/main" "+refs/tags/*:$ns/tags/*"

tags="$(git for-each-ref --format=x "$ns/tags/" | wc -l | tr -d ' ')"
main="$(git rev-parse --short "$ns/heads/main")"

if ! out="$(git push --quiet --porcelain "$url" \
    "$ns/heads/main:refs/heads/main" "$ns/tags/*:refs/tags/*" 2>&1)"; then
    redact "$out"
    die "push failed; nothing is forced, so a mirror that diverged from origin needs fixing by hand"
fi
printf 'sync-internal: pushed main (%s) and %s tags from origin to the internal mirror\n' "$main" "$tags"
