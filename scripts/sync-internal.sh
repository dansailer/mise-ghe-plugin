#!/usr/bin/env bash
# Propose origin's main to an internal copy of the repository as one signed
# snapshot commit in a pull request, and add signed snapshot tags.
#
#   mise run sync-internal
#   SYNC_BRANCH=sync/other mise run sync-internal
#
# The internal URL is read from .internal-remote in the repository root, a
# gitignored file, so the URL never reaches git history or .git/config.
#
# The internal main is protected, needs a review and requires signed commits,
# and the workflows do not run on the internal GitHub Enterprise Server. So no
# public commit or tag is pushed. Instead the task builds a tree equal to
# origin's main without .github/workflows, commits it as one new signed commit
# on top of the internal main, and pushes that commit to a sync branch
# (default sync/public-main). Public tags on origin's main become signed
# annotated tags on the internal main once the snapshot is merged.
set -euo pipefail

root="$(git rev-parse --show-toplevel)"
cd "$root"
config=".internal-remote"
branch="${SYNC_BRANCH:-sync/public-main}"

say() { printf 'sync-internal: %s\n' "$*"; }
warn() { printf 'sync-internal: warning: %s\n' "$*" >&2; }
die() {
    printf 'sync-internal: %s\n' "$*" >&2
    exit 1
}

case "$branch" in
main | refs/heads/main) die "SYNC_BRANCH must not be main; the internal main is only changed through a pull request" ;;
esac
git check-ref-format --branch "$branch" >/dev/null 2>&1 || die "SYNC_BRANCH is not a valid branch name"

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

# The internal main requires signed commits. Sign with the user's own git
# signing configuration (GPG or SSH), and stop before doing anything if no
# signing key is configured.
if [ -z "$(git config --get user.signingkey || true)" ]; then
    cat >&2 <<'EOF'
sync-internal: no signing key configured

The internal main requires signed commits, so the snapshot commit and tags are
signed with your git signing key. Configure one, for example:

  git config --global gpg.format ssh
  git config --global user.signingkey ~/.ssh/id_ed25519.pub

or for GPG:

  git config --global user.signingkey <key-id>
EOF
    exit 1
fi

# git names the remote in its errors, with or without credentials. Replace
# the URL, the URL without scheme and credentials, and the host.
rest="${url#*://}"
rest="${rest#*@}"
red_host="${rest%%[:/]*}"
redact() {
    local text="$1" secret
    for secret in "$url" "$rest" "$red_host"; do
        if [ -n "$secret" ]; then
            text="${text//"$secret"/<internal>}"
        fi
    done
    printf '%s\n' "$text" >&2
}

# Host and owner/repo of the internal GitHub, for gh and the compare link.
# Understands https://[user@]host[:port]/owner/repo[.git],
# ssh://[user@]host[:port]/owner/repo[.git] and [user@]host:owner/repo[.git].
host="" repo="" web="https" addr="" path=""
case "$url" in
http://*)
    web="http"
    addr="$rest"
    ;;
*://*)
    addr="$rest"
    ;;
*:*)
    addr="${rest%%:*}"
    path="${rest#*:}"
    ;;
esac
if [ -n "$addr" ] && [ -z "$path" ]; then
    path="${addr#*/}"
    addr="${addr%%/*}"
    [ "$path" != "$addr" ] || path=""
fi
path="${path%.git}"
path="${path%/}"
case "$path" in
*/*/* | /* | *..* | "") ;;
*/*)
    host="$addr"
    repo="$path"
    ;;
esac
# An ssh:// URL's port is the SSH port, not the web port.
case "$url" in
ssh://*) host="${host%%:*}" ;;
esac
# file:// URLs and local paths are not GitHub hosts.
case "$url" in
file://* | /* | ./* | ../*) host="" repo="" ;;
esac

# Temporary refs: origin's main and tags, the internal main and sync branch,
# and the snapshot commits and tags created here.
ns="refs/sync-internal"
body=""
index=""
tagdir=""
cleanup() {
    git for-each-ref --format='delete %(refname)' "$ns/" | git update-ref --stdin
    if [ -n "$body" ]; then rm -f "$body"; fi
    if [ -n "$index" ]; then rm -f "$index"; fi
    if [ -n "$tagdir" ]; then rm -rf "$tagdir"; fi
}
trap cleanup EXIT
git for-each-ref --format='delete %(refname)' "$ns/" | git update-ref --stdin

git fetch --quiet --no-tags --no-write-fetch-head origin \
    "+refs/heads/main:$ns/heads/main" "+refs/tags/*:$ns/tags/*"
public="$(git rev-parse "$ns/heads/main")"
short="$(git rev-parse --short "$ns/heads/main")"

if ! remote_refs="$(git ls-remote "$url" 2>&1)"; then
    redact "$remote_refs"
    die "cannot read the internal repository"
fi
remote_sha() { printf '%s\n' "$remote_refs" | awk -v r="$1" '$2 == r { print $1 }'; }

# Fetch the internal main and sync branch, so their commits can be inspected.
fetch_specs=()
internal_main="$(remote_sha refs/heads/main)"
sync_sha="$(remote_sha "refs/heads/$branch")"
if [ -n "$internal_main" ]; then fetch_specs+=("+refs/heads/main:$ns/internal/main"); fi
if [ -n "$sync_sha" ]; then fetch_specs+=("+refs/heads/$branch:$ns/internal/sync"); fi
fetch_specs+=("+refs/tags/*:$ns/internal/tags/*")
if [ "${#fetch_specs[@]}" -gt 0 ]; then
    if ! out="$(git fetch --quiet --no-tags --no-write-fetch-head "$url" "${fetch_specs[@]}" 2>&1)"; then
        redact "$out"
        die "cannot fetch the internal repository"
    fi
fi

# stripped_tree <commit>: the commit's tree without .github/workflows.
# --force: the temporary index holds another commit's tree, so git rm's
# up-to-date check against HEAD and the work tree does not apply. Errors are
# returned explicitly, as command substitution does not inherit set -e.
index="$(git rev-parse --git-dir)/sync-internal-index"
stripped_tree() {
    rm -f "$index"
    GIT_INDEX_FILE="$index" git read-tree "$1" || return 1
    GIT_INDEX_FILE="$index" git rm -r -q -f --cached --ignore-unmatch .github/workflows >/dev/null || return 1
    GIT_INDEX_FILE="$index" git write-tree
}

# signed_commit <tree> <subject> <trailer>: one signed commit whose parent is
# the internal main (none if the internal repository is empty).
signed_commit() {
    local out
    # Spelled out twice: bash 3.2 on macOS treats "${empty[@]}" as unbound with set -u.
    if [ -n "$internal_main" ]; then
        out="$(git commit-tree -S "$1" -p "$internal_main" -m "$2" -m "$3" 2>&1)" || out="error: $out"
    else
        out="$(git commit-tree -S "$1" -m "$2" -m "$3" 2>&1)" || out="error: $out"
    fi
    if [[ "$out" == error:* ]]; then
        out="${out#error: }"
        redact "$out"
        die "signing failed; check your git signing configuration (user.signingkey, gpg.format)"
    fi
    printf '%s\n' "$out"
}

is_signed() { [ "$(git cat-file -p "$1" | awk '$1 == "gpgsig" || $1 == "gpgsig-sha256" { print "signed"; exit }')" = signed ]; }

commit_tree_of() { git rev-parse "$1^{tree}"; }

main_tree="$(stripped_tree "$public")"

# Already in sync: the internal main already has the stripped tree.
main_synced=0
snapshot=""
if [ -n "$internal_main" ] && [ "$(commit_tree_of "$internal_main")" = "$main_tree" ]; then
    main_synced=1
    snapshot="$internal_main"
    say "main ($short) is already in sync: the internal main has the same content"
else
    # Reuse the sync branch if it already holds this snapshot on the current
    # internal main, so rerunning does not replace an open pull request's commit.
    if [ -n "$sync_sha" ] &&
        [ "$(commit_tree_of "$sync_sha")" = "$main_tree" ] &&
        [ "$(git rev-parse "$sync_sha^@" | tr '\n' ' ')" = "${internal_main:+$internal_main }" ] &&
        is_signed "$sync_sha" &&
        grep -qx "Public-Commit: $public" <<<"$(git cat-file -p "$sync_sha")"; then
        snapshot="$sync_sha"
        say "branch $branch already has the signed snapshot of main ($short)"
    else
        snapshot="$(signed_commit "$main_tree" "sync: public main $short" "Public-Commit: $public")"
        # Only the sync branch, which belongs to this task, is ever forced, and
        # only against the SHA just read, so a concurrent change is not lost.
        if [ -z "$sync_sha" ]; then
            push=(git push --quiet --porcelain "$url" "$snapshot:refs/heads/$branch")
        else
            push=(git push --quiet --porcelain "--force-with-lease=refs/heads/$branch:$sync_sha" "$url" "$snapshot:refs/heads/$branch")
        fi
        if ! out="$("${push[@]}" 2>&1)"; then
            redact "$out"
            die "pushing $branch failed"
        fi
        say "pushed signed snapshot of main ($short) to branch $branch"
    fi
fi

# Tags: only public tags on the synced public main are proposed. They are
# created once the snapshot is merged, as signed annotated tags on the
# internal main, so a tag always points at the reviewed commit on main,
# whatever merge method was used. Tags on older public commits are skipped,
# and public tag objects and commits are never pushed.
tagdir="$(mktemp -d)"
git init --quiet --bare "$tagdir"
printf '%s\n' "$(git rev-parse --path-format=absolute --git-common-dir)/objects" >"$tagdir/objects/info/alternates"
made=0
failed=0
pending=()
while read -r obj ref; do
    name="${ref#"$ns/tags/"}"
    [ "$(git rev-parse "$obj^{commit}")" = "$public" ] || continue
    if [ -n "$(remote_sha "refs/tags/$name")" ]; then
        # Never move or overwrite an existing internal tag; warn if it does
        # not hold the content of main.
        existing="$(git rev-parse -q --verify "$ns/internal/tags/$name^{commit}^{tree}" 2>/dev/null || true)"
        if [ "$existing" != "$main_tree" ]; then
            warn "tag $name already exists on the internal repository with different content; left unchanged"
        fi
        continue
    fi
    if [ "$main_synced" = 0 ]; then
        pending+=("$name")
        continue
    fi
    if ! out="$(GIT_DIR="$tagdir" git tag -s -m "sync: public tag $name ($short)" "$name" "$internal_main" 2>&1)"; then
        redact "$out"
        die "signing tag $name failed; check your git signing configuration"
    fi
    if out="$(GIT_DIR="$tagdir" git push --quiet --porcelain "$url" "refs/tags/$name" 2>&1)"; then
        made=$((made + 1))
    else
        redact "$out"
        failed=$((failed + 1))
        warn "pushing tag $name failed; continuing"
    fi
done < <(git for-each-ref --format='%(objectname) %(refname)' "$ns/tags/")
if [ "$failed" -gt 0 ]; then
    warn "$failed tag(s) not pushed (a tag ruleset may forbid it); pushed $made"
elif [ "$made" -gt 0 ]; then
    say "pushed $made signed tag(s) on the internal main"
elif [ "${#pending[@]}" -gt 0 ]; then
    say "tags ${pending[*]} are added once the pull request is merged; rerun then"
else
    say "tags: no missing tags on main"
fi

[ "$main_synced" = 0 ] || exit 0

# A pull request needs a base branch. In a repository without main (the
# first push made the sync branch its default branch), main has to be
# created from the sync branch once, by hand.
if [ -z "$internal_main" ]; then
    say "the internal repository has no main branch, so no pull request can be opened"
    say "create main from $branch once: rename $branch to main in the repository's"
    say "branch settings (this also makes it the default branch), then rerun"
    if [ -n "$host" ]; then
        printf '%s://%s/%s/branches\n' "$web" "$host" "$repo"
    else
        say "the internal URL is not a GitHub URL, so no link can be built"
    fi
    exit 0
fi

title="Sync public main ($short)"
pr_body="Adds a signed snapshot of the public MAINREF ($short) without .github/workflows, as one commit on top of MAINREF.

Any merge method works."
pr_body="${pr_body//MAINREF/main}"
if [ "${#pending[@]}" -gt 0 ]; then
    pr_body="$pr_body

After merging, rerun mise run sync-internal to add the signed tag(s) ${pending[*]} on main."
fi

if [ -n "$host" ] && command -v gh >/dev/null 2>&1 &&
    GH_HOST="$host" gh auth status --hostname "$host" >/dev/null 2>&1; then
    if ! existing="$(GH_HOST="$host" gh pr list --repo "$repo" --head "$branch" --base main --state open --json url --jq '.[0].url // empty' 2>&1)"; then
        redact "$existing"
        warn "gh could not list pull requests; open one with the link below"
    elif [ -n "$existing" ]; then
        say "pull request already open"
        printf '%s\n' "$existing"
        exit 0
    else
        body="$(mktemp)"
        printf '%s\n' "$pr_body" >"$body"
        if created="$(GH_HOST="$host" gh pr create --repo "$repo" --base main --head "$branch" --title "$title" --body-file "$body" 2>&1)"; then
            say "opened a pull request"
            printf '%s\n' "$created"
            exit 0
        fi
        redact "$created"
        warn "gh could not create the pull request; open one with the link below"
    fi
fi

say "open a pull request from $branch into main"
if [ -n "$host" ]; then
    # The only line that shows the internal host: it is needed to open the PR.
    printf '%s://%s/%s/compare/main...%s?expand=1\n' "$web" "$host" "$repo" "$branch"
else
    say "the internal URL is not a GitHub URL, so no link can be built"
fi
