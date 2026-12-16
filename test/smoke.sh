#!/usr/bin/env bash
# End-to-end smoke test: install tools through this plugin with an isolated mise.
#
#   test/smoke.sh 'ghe:BurntSushi/ripgrep@14.1.1=rg' 'ghe:cli/cli@2.63.0=gh'
#   test/smoke.sh 'ghe:jqlang/jq@jq-1.7.1=jq' 'ghec:junegunn/fzf@0.56.3=fzf'
#
# Each argument is <tool@version>=<binary>; the binary must answer --version.
# The plugin is linked under each name the arguments use (ghe, ghec, ...).
# The API defaults to public github.com, so no GitHub Enterprise is needed.
# Another instance defaults to MISE_GHE_API_URL and MISE_GHE_TOKEN unless its
# MISE_<NAME>_API_URL / MISE_<NAME>_TOKEN is set. Set MISE_GHE_TOKEN (e.g. to
# the Actions token) to avoid anonymous rate limits.
set -euo pipefail

if [ "$#" -eq 0 ]; then
    echo "usage: $0 'ghe:org/repo@version=binary' ..." >&2
    exit 2
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# A shell with `mise activate` records the variables its config exported in
# __MISE_DIFF, and mise reverts them when it runs with another config, as it
# does here. Forget that state, and keep its shims off PATH so a gh shim
# cannot re-enter the user's own mise.
unset __MISE_DIFF __MISE_SESSION __MISE_ORIG_PATH __MISE_WATCH
PATH="$(printf '%s' "$PATH" | tr ':' '\n' | grep -v '/mise/shims$' | paste -sd: -)"
export PATH

# mise on Windows is a native program; hand it Windows paths under Git Bash.
native_path() {
    if command -v cygpath >/dev/null 2>&1; then
        cygpath -w "$1"
    else
        printf '%s\n' "$1"
    fi
}

for dir in config system data cache state project; do
    mkdir -p "$tmp/$dir"
done
MISE_CONFIG_DIR="$(native_path "$tmp/config")"
MISE_SYSTEM_CONFIG_DIR="$(native_path "$tmp/system")"
MISE_GLOBAL_CONFIG_FILE="$(native_path "$tmp/config/config.toml")"
MISE_DATA_DIR="$(native_path "$tmp/data")"
MISE_CACHE_DIR="$(native_path "$tmp/cache")"
MISE_STATE_DIR="$(native_path "$tmp/state")"
MISE_GHE_API_URL="${MISE_GHE_API_URL:-https://api.github.com}"
MISE_YES=1
export MISE_CONFIG_DIR MISE_SYSTEM_CONFIG_DIR MISE_GLOBAL_CONFIG_FILE MISE_DATA_DIR
export MISE_CACHE_DIR MISE_STATE_DIR MISE_GHE_API_URL MISE_YES

cd "$tmp/project"
mise --version
# Link the plugin under every name the arguments use (ghe:..., ghec:...), as a
# user with several GitHub instances installs it more than once.
linked=" "
for spec in "$@"; do
    name="${spec%%:*}"
    case "$linked" in
    *" $name "*) ;;
    *)
        mise plugins link "$name" "$(native_path "$root")"
        linked="$linked$name "
        # Each instance reads MISE_<NAME>_API_URL and MISE_<NAME>_TOKEN.
        prefix="MISE_$(printf '%s' "$name" | tr '[:lower:]' '[:upper:]' | tr -c '[:alnum:]\n' '_')"
        url_var="${prefix}_API_URL"
        token_var="${prefix}_TOKEN"
        export "$url_var=${!url_var:-$MISE_GHE_API_URL}"
        if [ -n "${MISE_GHE_TOKEN:-}" ]; then
            export "$token_var=${!token_var:-$MISE_GHE_TOKEN}"
        fi
        ;;
    esac
done

for spec in "$@"; do
    tool="${spec%=*}"
    bin="${spec##*=}"
    echo "::group::$tool"
    mise install "$tool"
    if command -v cygpath >/dev/null 2>&1; then
        # Windows: the installed binary must keep an executable extension.
        install_dir="$(cygpath -u "$(mise where "$tool")")"
        exe="$(find "$install_dir" -type f -iname "$bin.exe" | head -n 1)"
        if [ -z "$exe" ]; then
            echo "smoke: no $bin.exe under $install_dir" >&2
            find "$install_dir" -type f >&2
            exit 1
        fi
        echo "found $exe"
    fi
    mise exec "$tool" -- "$bin" --version
    echo "::endgroup::"
done
echo "smoke: ok"
