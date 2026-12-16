-- Shared helpers for the ghe backend plugin. Lua 5.1 only.
--
-- The module keeps policy in one place so the list-versions and install hooks
-- resolve URLs, credentials, releases, and assets identically.

local M = {}

-- Release asset names are matched by whole tokens (see name_tokens), never by
-- raw substrings: a substring match lets "win" hit "darwin" or "386" hit a
-- version number. Each OS group lists the tokens that identify it.
local OS_TOKENS = {
    darwin = { "darwin", "macos", "macosx", "osx", "apple", "mac" },
    linux = { "linux" },
    windows = { "windows", "win", "win32", "win64", "exe" },
    -- Recognised only so their assets are rejected as foreign.
    freebsd = { "freebsd" },
    openbsd = { "openbsd" },
    netbsd = { "netbsd" },
    android = { "android" },
    illumos = { "illumos" },
    solaris = { "solaris" },
    aix = { "aix" },
}

-- Architecture groups by token. Groups other than the current one are foreign.
local ARCH_TOKENS = {
    amd64 = { "amd64", "x64", "x86_64" },
    arm64 = { "arm64", "aarch64", "armv8", "arm64e" },
    x86 = { "x86", "386", "i386", "i586", "i686", "ia32" },
    arm = { "arm", "armv5", "armv6", "armv6l", "armv7", "armv7l", "armv7a", "armhf", "armel", "arm32" },
    riscv64 = { "riscv64" },
    ppc64le = { "ppc64le", "ppc64el", "powerpc64le" },
    ppc64 = { "ppc64", "powerpc64", "powerpc" },
    s390x = { "s390x" },
    mips = { "mips", "mipsel", "mipsle", "mipsr6", "mipsr6el" },
    mips64 = { "mips64", "mips64el", "mips64le", "mips64r6", "mips64r6el" },
    loong64 = { "loong64", "loongarch64" },
}

-- Maps RUNTIME.archType values mise reports to an ARCH_TOKENS group.
local RUNTIME_ARCH = {
    x64 = "amd64",
    amd64 = "amd64",
    x86_64 = "amd64",
    arm64 = "arm64",
    aarch64 = "arm64",
    x86 = "x86",
    ["386"] = "x86",
    i386 = "x86",
    i686 = "x86",
    arm = "arm",
    armv7 = "arm",
    riscv64 = "riscv64",
    ppc64le = "ppc64le",
    s390x = "s390x",
    loong64 = "loong64",
}

-- Foreign architectures the OS runs through emulation (Rosetta 2, Windows on
-- Arm x64 emulation). Values are architecture scores, below native (50) and
-- universal (45), so emulation is used only when no better asset exists.
local EMULATED_ARCH = {
    darwin = { arm64 = { amd64 = 20 } },
    windows = { arm64 = { amd64 = 20, x86 = 15 } },
}

-- Tokens marking a binary that runs on every architecture of its OS.
local UNIVERSAL_TOKENS = { "universal", "universal2" }

-- Suffixes identifying metadata sidecars. These are never installed.
-- stylua: ignore
local SIDECAR_SUFFIXES = {
    ".sha256", ".sha256sum", ".sha512", ".sha512sum", ".sha1", ".md5", ".b3",
    ".asc", ".sig", ".minisig", ".pem", ".crt", ".cert", ".pub", ".sigstore", ".intoto.jsonl",
    ".json", ".txt", ".sbom", ".spdx", ".cdx",
}

-- OS installer packages; this plugin cannot install them, so they are never selected.
-- stylua: ignore
local PACKAGE_SUFFIXES = {
    ".deb", ".rpm", ".apk", ".pkg", ".dmg", ".msi", ".msix", ".appx", ".snap", ".flatpak", ".nupkg",
}

-- How the installer handles each asset suffix, longest suffixes first.
-- mise's archiver only extracts names ending (case-sensitively) in .tar.gz,
-- .tar.xz, .tar.bz2 or .zip, so aliases such as .tgz are renamed to the
-- canonical suffix first. Single compressed binaries use the matching
-- decompressor. Plain .tar, .tar.zst and .tzst stay in this table so they
-- fail as an unsupported format instead of being installed as raw binaries.
local ASSET_FORMATS = {
    { suffix = ".tar.gz", kind = "archiver", ext = ".tar.gz" },
    { suffix = ".tar.xz", kind = "archiver", ext = ".tar.xz" },
    { suffix = ".tar.bz2", kind = "archiver", ext = ".tar.bz2" },
    { suffix = ".tar.zst", kind = "unsupported" },
    { suffix = ".tgz", kind = "archiver", ext = ".tar.gz" },
    { suffix = ".txz", kind = "archiver", ext = ".tar.xz" },
    { suffix = ".tbz2", kind = "archiver", ext = ".tar.bz2" },
    { suffix = ".tbz", kind = "archiver", ext = ".tar.bz2" },
    { suffix = ".tzst", kind = "unsupported" },
    { suffix = ".zip", kind = "archiver", ext = ".zip" },
    { suffix = ".tar", kind = "unsupported" },
    { suffix = ".gz", kind = "compressed", tool = "gzip" },
    { suffix = ".xz", kind = "compressed", tool = "xz" },
    { suffix = ".bz2", kind = "compressed", tool = "bzip2" },
    { suffix = ".zst", kind = "compressed", tool = "zstd" },
    { suffix = ".7z", kind = "unsupported" },
    { suffix = ".rar", kind = "unsupported" },
}

-- Suffixes removed before tokenizing, longest first, so ".tar.gz" is removed
-- before ".gz". Every known format, plus ".exe" and the inner pieces of a
-- compound archive name.
local STRIP_SUFFIXES
do
    local seen = {}
    local list = {}
    local function add(suffix)
        if not seen[suffix] then
            seen[suffix] = true
            table.insert(list, suffix)
        end
    end
    for _, format in ipairs(ASSET_FORMATS) do
        add(format.suffix)
    end
    add(".exe")
    add(".tar")
    add(".gz")
    add(".xz")
    add(".bz2")
    add(".zst")
    table.sort(list, function(a, b)
        return #a > #b
    end)
    STRIP_SUFFIXES = list
end

-- Name tokens that mark an asset as unlikely to be the wanted binary.
local PENALIZED_TOKENS = { "debug", "dbg", "test", "tests", "symbols" }

-- Write to mise's log at the given level ("debug", "warn", ...) when the log
-- module is available (it is not in the offline tests). Never log tokens.
local function log_at(level, msg)
    local ok, log = pcall(require, "log")
    if ok and type(log) == "table" and type(log[level]) == "function" then
        log[level](msg)
    end
end

local function log_debug(msg)
    log_at("debug", msg)
end

-- Report a non-fatal problem through mise's log when it is available.
local function log_warn(msg)
    log_at("warn", msg)
end

-- Trim optional configuration values before they are validated or compared.
local function trim(s)
    if type(s) ~= "string" then
        return s
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Return a normalized string, or nil for missing/blank values.
local function nonempty(s)
    s = trim(s)
    if type(s) ~= "string" or s == "" then
        return nil
    end
    return s
end

-- Read a string-valued tool option without treating arbitrary values as text.
local function option_string(options, key)
    if type(options) ~= "table" then
        return nil
    end
    return nonempty(options[key])
end

-- Perform literal substring matching; asset patterns are not Lua patterns.
local function contains(haystack, needle)
    return haystack:find(needle, 1, true) ~= nil
end

-- Test a suffix without Lua pattern semantics.
local function ends_with(s, suffix)
    return suffix == "" or s:sub(-#suffix) == suffix
end

-- Test an already lowercased name against a suffix list.
local function any_suffix(name, suffixes)
    for _, suffix in ipairs(suffixes) do
        if ends_with(name, suffix) then
            return true
        end
    end
    return false
end

-- API and download URLs are deliberately restricted to HTTPS.
local function is_https(url)
    return type(url) == "string" and url:sub(1, 8):lower() == "https://"
end

-- Sidecar files are metadata, not installable release binaries. Besides the
-- suffix list this catches extension-less checksum files such as SHA256SUMS.
local function is_sidecar(name)
    local lower = name:lower()
    if any_suffix(lower, SIDECAR_SUFFIXES) then
        return true
    end
    local base = lower:match("([^/]*)$")
    return base:match("^sha%d*sums?$") ~= nil or base:match("^md5sums?$") ~= nil or base:match("checksums?$") ~= nil
end

-- OS installer packages (.deb, .msi, ...) are not installable by this plugin.
local function is_package(name)
    return any_suffix(name:lower(), PACKAGE_SUFFIXES)
end

-- Escape an owner or repository component for a URL path.
local function path_escape(s)
    return (s:gsub("([^%w%-%._])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

-- Keep remote error messages bounded so an API response cannot flood output.
local function truncate(s, max_len)
    if type(s) ~= "string" then
        return ""
    end
    if #s <= max_len then
        return s
    end
    return s:sub(1, max_len) .. "..."
end

-- Render a bounded, comma-separated list of candidates for an error message.
local function list_for_error(items, max)
    local n = #items
    if n == 0 then
        return "(none)"
    end
    local shown = (max and n > max) and max or n
    local parts = {}
    for i = 1, shown do
        parts[i] = items[i]
    end
    local listed = table.concat(parts, ", ")
    if n > shown then
        listed = listed .. ", ..."
    end
    return listed
end

-- Return the first usable environment variable in a fallback chain.
local function env_first(names)
    for _, name in ipairs(names) do
        local value = nonempty(os.getenv(name))
        if value then
            return value
        end
    end
    return nil
end

-- RUNTIME.pluginDirPath is the stable mise-provided path available to hooks.
local function plugin_dir_path()
    local path = RUNTIME and RUNTIME.pluginDirPath
    if type(path) ~= "string" or path == "" then
        return nil
    end
    return path
end

-- Return one parent path component, or nil when there is no useful parent.
local function parent_dir(path)
    local parent = path:gsub("[/\\][^/\\]+$", "")
    if parent == "" then
        return nil
    end
    return parent
end

-- Find a standard gh configuration directory, only for hook environments in
-- which gh could not find its own: none of HOME, USERPROFILE, XDG_CONFIG_HOME
-- or APPDATA is set. pluginDirPath is <MISE_DATA_DIR>/plugins/ghe and
-- MISE_DATA_DIR usually lives below the home directory, so the ancestors of the
-- plugin directory are searched for gh's standard locations
-- (<home>/.config/gh on Linux and macOS, %APPDATA%\GitHub CLI on Windows).
-- The walk stops below the filesystem root so it never picks up /.config/gh.
local function gh_config_dir_from_plugin_path()
    for _, name in ipairs({ "HOME", "USERPROFILE", "XDG_CONFIG_HOME", "APPDATA" }) do
        if nonempty(os.getenv(name)) then
            return nil
        end
    end
    local path = plugin_dir_path()
    if not path then
        return nil
    end
    local file = require("file")
    local current = path
    for _ = 1, 8 do
        current = parent_dir(current)
        if not current or not parent_dir(current) then
            return nil
        end
        for _, candidate in ipairs({
            file.join_path(current, ".config", "gh"),
            file.join_path(current, "AppData", "Roaming", "GitHub CLI"),
        }) do
            if file.exists(file.join_path(candidate, "hosts.yml")) then
                return candidate
            end
        end
    end
    return nil
end

-- Report whether the target runtime is Windows.
local function is_windows()
    return (RUNTIME.osType or ""):lower() == "windows"
end

--- Return the name this copy of the plugin was installed under ("ghe" when
-- unknown). The same plugin can be installed under several names, one per
-- GitHub instance (e.g. ghe and ghec), and mise keeps each copy in
-- <MISE_DATA_DIR>/plugins/<name>.
function M.instance_name()
    local path = plugin_dir_path()
    return nonempty(path and path:match("([^/\\]+)[/\\]*$")) or "ghe"
end

--- Return the name of this instance's environment variable for `suffix`:
-- MISE_GHE_API_URL for the plugin installed as ghe, MISE_GHEC_API_URL for
-- ghec. Characters other than letters and digits become "_".
function M.env_name(suffix)
    local prefix = M.instance_name():upper():gsub("[^%w]", "_")
    return "MISE_" .. prefix .. "_" .. suffix
end

-- Read this instance's environment variable for `suffix`.
local function instance_env(suffix)
    return nonempty(os.getenv(M.env_name(suffix)))
end

--- Resolve and validate the GHE API root: the tool option api_url, else
-- this instance's MISE_<NAME>_API_URL.
function M.api_url(options)
    local var = M.env_name("API_URL")
    local url = option_string(options, "api_url") or instance_env("API_URL")
    if url then
        url = url:gsub("/+$", "")
    end
    if not url or url == "" then
        error(
            "GitHub Enterprise API URL is not set. Set tool option api_url, or environment variable "
                .. var
                .. ". Example: https://github.mycompany.com/api/v3"
        )
    end
    if not is_https(url) then
        error(
            "GitHub Enterprise API URL must be HTTPS. Set tool option api_url, or "
                .. var
                .. ". Example: https://github.mycompany.com/api/v3"
        )
    end
    -- is_https accepts any letter case. Match the scheme the same way, or
    -- HTTPS://user:pass@host would skip this check and then be logged.
    local authority = url:match("^[Hh][Tt][Tt][Pp][Ss]?://([^/?#]*)") or ""
    if authority:find("@", 1, true) then
        error("GitHub Enterprise API URL must not include userinfo (user:password@). Use a token env var instead.")
    end
    log_debug("Using API URL " .. url)
    return url
end

--- Extract the hostname from an API or asset URL.
-- Split a URL's authority into a lowercase host and a port (nil when absent).
-- IPv6 literals keep their brackets ("[::1]").
local function host_and_port(url)
    if type(url) ~= "string" then
        return nil, nil
    end
    local authority = url:gsub("^%a[%w+.-]*://", ""):match("^([^/?#]*)") or ""
    authority = authority:gsub("^.*@", "")
    local host, port
    if authority:sub(1, 1) == "[" then
        host, port = authority:match("^(%[[^%]]*%])(.*)$")
        port = port and port:match("^:(%d+)$")
    else
        host, port = authority:match("^([^:]*):?(%d*)$")
    end
    host = nonempty(host and host:lower())
    return host, nonempty(port)
end

function M.host_from_api_url(api_url)
    local host = host_and_port(api_url)
    return host
end

-- Return the effective port of an http(s) URL (default 443 / 80).
-- A non-string has no port, so same_http_host fails closed instead of erroring.
local function effective_port(url)
    if type(url) ~= "string" then
        return nil
    end
    local _, port = host_and_port(url)
    if port then
        return tonumber(port)
    end
    return url:match("^[Hh][Tt][Tt][Pp]://") and 80 or 443
end

-- Bare web host that shares a GitHub tenancy with an api.* API host.
-- github.com release downloads use github.com while the API is api.github.com.
-- GitHub Enterprise Cloud with data residency uses api.<tenant>.ghe.com and
-- <tenant>.ghe.com. GHES is https://<host>/api/v3, so any other api.* name is
-- a different host.
local function paired_web_host(host)
    if host == "api.github.com" then
        return "github.com"
    end
    local tenant = host:match("^api%.([^%.]+)%.ghe%.com$")
    -- api.api.ghe.com is a doubled prefix, not a tenant named "api".
    if tenant and tenant ~= "api" then
        return tenant .. ".ghe.com"
    end
    return nil
end

--- Return host candidates used for gh authentication and token allowlists.
-- api.github.com and api.<tenant>.ghe.com also include their bare web host.
function M.gh_hosts_for_api_url(api_url)
    local host = M.host_from_api_url(api_url)
    if not host then
        return {}
    end
    local hosts = { host }
    local paired = paired_web_host(host)
    if paired then
        table.insert(hosts, paired)
    end
    return hosts
end

--- Check whether a download URL is on an accepted host for api_url.
-- The download hostname must equal the API host, or the bare web host paired
-- with api.github.com or api.<tenant>.ghe.com. The download URL itself is not
-- rewritten, so api.<ghes-host> stays a different host from <ghes-host>.
function M.same_http_host(url, api_url)
    if effective_port(url) ~= effective_port(api_url) then
        return false
    end
    local host = M.host_from_api_url(url)
    if not host then
        return false
    end
    for _, api_host in ipairs(M.gh_hosts_for_api_url(api_url)) do
        if host == api_host then
            return true
        end
    end
    return false
end

-- Set while `gh auth token` runs. mise removes its shims from the hook PATH,
-- and the plugin finds a mise-managed gh through PLUGIN.depends instead. If gh
-- still resolves to a mise shim (e.g. a shims dir listed twice in PATH), the
-- shim re-enters mise, which may call this plugin again; that nested call must
-- not invoke gh again or it recurses forever.
local GH_LOOKUP_GUARD = "MISE_GHE_IN_GH_LOOKUP"
local GH_TIMEOUT_SECONDS = 15

-- Ask gh for a token without interpolating the host into shell source.
-- The explicit environment repairs the sanitized environment used by mise hooks.
local function gh_auth_token(host)
    if nonempty(os.getenv(GH_LOOKUP_GUARD)) then
        return nil
    end
    local cmd = require("cmd")
    -- Host goes through GH_HOST so it is never interpolated into the shell string.
    local gh_env = {
        [GH_LOOKUP_GUARD] = "1",
        GH_HOST = host,
        GH_PROMPT_DISABLED = "1",
        GIT_TERMINAL_PROMPT = "0",
        -- Prefer the environment value; discovery only runs when gh would have no
        -- home directory to find its own config in.
        GH_CONFIG_DIR = nonempty(os.getenv("GH_CONFIG_DIR")) or gh_config_dir_from_plugin_path(),
    }
    for _, name in ipairs({ "PATH", "HOME", "USERPROFILE", "XDG_CONFIG_HOME", "APPDATA", "LOCALAPPDATA" }) do
        local value = nonempty(os.getenv(name))
        if value then
            gh_env[name] = value
        end
    end
    -- A hanging gh (e.g. a credential helper waiting for input) must not block mise.
    local ok, output = pcall(cmd.exec, "gh auth token", { env = gh_env, timeout = GH_TIMEOUT_SECONDS })
    if not ok then
        return nil
    end
    return nonempty(output)
end

--- Try gh authentication for each hostname derived from the API URL.
function M.token_from_gh(api_url)
    local hosts = M.gh_hosts_for_api_url(api_url)
    for _, host in ipairs(hosts) do
        local token = gh_auth_token(host)
        if token then
            return token
        end
    end
    return nil
end

local GENERIC_TOKEN_VARS = { "MISE_GITHUB_TOKEN", "GITHUB_TOKEN", "GITHUB_API_TOKEN" }

-- Add a URL's or bare hostname's accepted hosts (see gh_hosts_for_api_url) to a set.
local function add_hosts(set, value)
    value = nonempty(value)
    if not value then
        return
    end
    if not value:find("://", 1, true) then
        value = "https://" .. value
    end
    for _, host in ipairs(M.gh_hosts_for_api_url(value)) do
        set[host] = true
    end
end

-- Add every host from a comma- or space-separated environment variable.
local function add_hosts_from_list(set, name)
    for entry in (os.getenv(name) or ""):gmatch("[^,%s]+") do
        add_hosts(set, entry)
    end
end

--- Hosts that this instance's MISE_<NAME>_TOKEN may be sent to: the host of
-- MISE_<NAME>_API_URL plus MISE_<NAME>_TOKEN_HOSTS. Another instance's
-- variables never count, so a token for one GitHub host is not sent to the
-- host of another instance.
function M.ghe_token_hosts()
    local set = {}
    add_hosts(set, instance_env("API_URL"))
    add_hosts_from_list(set, M.env_name("TOKEN_HOSTS"))
    return set
end

--- Hosts that generic GitHub token variables (GITHUB_TOKEN, ...) may be sent
-- to: github.com, the GitHub Actions server the token was issued by
-- (GITHUB_SERVER_URL/GITHUB_API_URL, which is the GHES host on GHES runners),
-- and, when MISE_<NAME>_ALLOW_GITHUB_TOKEN=1, this instance's token hosts.
function M.generic_token_hosts()
    local set = { ["github.com"] = true, ["api.github.com"] = true }
    add_hosts(set, os.getenv("GITHUB_SERVER_URL"))
    add_hosts(set, os.getenv("GITHUB_API_URL"))
    if instance_env("ALLOW_GITHUB_TOKEN") == "1" then
        for host in pairs(M.ghe_token_hosts()) do
            set[host] = true
        end
    end
    return set
end

-- Explain why a configured token variable was not used for this host, or
-- return nil when none of the variables is set. Never includes the value.
local function withheld_message(names, host, hint)
    for _, name in ipairs(names) do
        if nonempty(os.getenv(name)) then
            return name .. " is set but not sent to " .. tostring(host) .. ": " .. hint
        end
    end
    return nil
end

--- Resolve credentials in the documented precedence order.
-- Environment tokens are bound to hosts: a GHE token is only sent to the
-- configured GHE host(s) and a generic GitHub token only to github.com or an
-- explicitly allowed host. gh returns host-scoped tokens on its own.
-- Withheld variables are reported only when no source supplied a token, so a
-- working gh login does not print warnings about unrelated variables.
function M.token(options, api_url)
    local explicit = option_string(options, "token")
    if explicit then
        log_debug("Using the token from the tool option")
        return explicit
    end
    local host = M.host_from_api_url(api_url)
    local withheld = {}
    local token_var = M.env_name("TOKEN")
    if host and M.ghe_token_hosts()[host] then
        local token = instance_env("TOKEN")
        if token then
            log_debug("Using the token from " .. token_var .. " for " .. host)
            return token
        end
    elseif host then
        table.insert(
            withheld,
            withheld_message(
                { token_var },
                host,
                "it is not the "
                    .. M.env_name("API_URL")
                    .. " host; add it to "
                    .. M.env_name("TOKEN_HOSTS")
                    .. " to allow it"
            )
        )
    end
    local from_gh = M.token_from_gh(api_url)
    if from_gh then
        log_debug("Using the gh CLI token for " .. tostring(host))
        return from_gh
    end
    if host and M.generic_token_hosts()[host] then
        local generic = env_first(GENERIC_TOKEN_VARS)
        if generic then
            log_debug("Using a generic GitHub token env var for " .. host)
            return generic
        end
    elseif host then
        table.insert(
            withheld,
            withheld_message(
                GENERIC_TOKEN_VARS,
                host,
                "generic GitHub tokens are only sent to github.com unless " .. M.env_name("ALLOW_GITHUB_TOKEN") .. "=1"
            )
        )
    end
    for _, msg in ipairs(withheld) do
        log_warn(msg)
    end
    log_debug("No token found for " .. tostring(host))
    return nil
end

--- Normalize a backend tool name and return its owner and repository.
-- Anything other than exactly owner/repo is an error, so typos surface.
function M.parse_tool(tool)
    if type(tool) ~= "string" then
        error("Tool name must be owner/repo")
    end
    tool = trim(tool):gsub("^/+", ""):gsub("/+$", "")
    local owner, repo = tool:match("^([^/]+)/([^/]+)$")
    if not owner or not repo then
        error("Tool name must be owner/repo, got: " .. tool)
    end
    return owner, repo
end

--- Build common GitHub API headers for JSON requests or asset downloads.
-- Authorization is only added when a credential was successfully resolved.
function M.headers(token, accept)
    local headers = {
        ["User-Agent"] = "mise-ghe-backend",
        ["Accept"] = accept or "application/vnd.github+json",
        ["X-GitHub-Api-Version"] = "2022-11-28",
    }
    if token then
        headers["Authorization"] = "Bearer " .. token
    end
    return headers
end

-- Read a response header case-insensitively.
local function header(headers, name)
    if type(headers) ~= "table" then
        return nil
    end
    local value = headers[name]
    if value == nil then
        for k, v in pairs(headers) do
            if type(k) == "string" and k:lower() == name then
                value = v
                break
            end
        end
    end
    return value and tostring(value)
end

-- Where the API URL comes from, for error messages.
local function api_url_hint()
    return " Check api_url (tool option api_url, or " .. M.env_name("API_URL") .. ")."
end

-- Hint for an api_url that is not an API root, judged from a request URL, or
-- nil when the URL looks like one. github.com and GHE Cloud with data
-- residency are https://api.<host>; GHES is https://<host>/api/v3.
local function api_root_hint(url)
    local api_root = url:match("^([Hh][Tt][Tt][Pp][Ss]?://[^/]+)/repos/")
        or url:match("^([Hh][Tt][Tt][Pp][Ss]?://[^/]+)/users/")
        or url:match("^([Hh][Tt][Tt][Pp][Ss]?://[^/]+)/?$")
    local url_host = M.host_from_api_url(url)
    if not api_root or not url_host or url_host:sub(1, 4) == "api." then
        return nil
    end
    if url_host == "github.com" or ends_with(url_host, ".ghe.com") then
        return "api_url should be the API host: did you mean https://api." .. url_host .. "?"
    end
    return "api_url has no API path: did you mean " .. api_root .. "/api/v3?"
end

-- The part of a 404 message that explains authentication.
local function not_found_token_hint(url, sent_token)
    local hosts = M.gh_hosts_for_api_url(url)
    local host = hosts[#hosts]
    if sent_token then
        local gh_status = host and ("gh auth status --hostname " .. host) or "gh auth status"
        return "If the repository is private, make sure your token can read it (" .. gh_status .. ")."
    end
    local gh_login = host and ("gh auth login --hostname " .. host) or "gh auth login"
    return "No token was sent: if the repository is private, authenticate with gh ("
        .. gh_login
        .. ") or set "
        .. M.env_name("TOKEN")
        .. "."
end

--- Build the error message for a non-2xx GitHub API response.
-- Distinguishes rate limiting, failed authentication, missing permissions
-- and "not found" (which GitHub also returns for private repositories the
-- caller cannot see, and for an api_url without /api/v3).
function M.http_error_message(url, status, headers, body, sent_token)
    local hosts = M.gh_hosts_for_api_url(url)
    local host = hosts[#hosts]
    local gh_login = host and ("gh auth login --hostname " .. host) or "gh auth login"
    local gh_status = host and ("gh auth status --hostname " .. host) or "gh auth status"
    local remaining = header(headers, "x-ratelimit-remaining")
    if status == 429 or (status == 403 and remaining == "0") then
        local msg = "GitHub API rate limit exceeded (" .. tostring(status) .. ")"
        local reset = tonumber(header(headers, "x-ratelimit-reset") or "")
        if reset then
            msg = msg .. "; it resets at " .. os.date("!%Y-%m-%d %H:%M:%S UTC", reset)
        end
        if not sent_token then
            msg = msg .. ". Requests without a token have a much lower limit: authenticate with " .. gh_login
        end
        return msg .. "."
    end
    if status == 401 then
        return "GitHub API returned 401: authentication failed for "
            .. tostring(M.host_from_api_url(url))
            .. ". The token is missing, invalid or expired. Authenticate with gh ("
            .. gh_login
            .. "), or set "
            .. M.env_name("TOKEN")
            .. " (Contents: read). "
            .. M.env_name("TOKEN")
            .. " is only sent to the "
            .. M.env_name("API_URL")
            .. " host or hosts in "
            .. M.env_name("TOKEN_HOSTS")
            .. " (see the README)."
    end
    if status == 403 then
        return "GitHub API returned 403 (forbidden) for "
            .. url
            .. ". The token lacks access: it needs Contents: read on the repository, and SSO authorization"
            .. " if the organization uses SAML SSO. Check with "
            .. gh_status
            .. ". Response: "
            .. truncate(body, 200)
    end
    if status == 404 then
        local msg = "GitHub API returned 404 for "
            .. url
            .. ". Check the org/repo name. "
            .. not_found_token_hint(url, sent_token)
        local hint = api_root_hint(url)
        if hint then
            return msg .. " " .. hint
        end
        return msg .. api_url_hint()
    end
    return "GitHub API returned " .. tostring(status) .. " for " .. url .. ": " .. truncate(body, 500)
end

--- Fetch and decode a JSON API response with useful status-specific errors.
function M.get_json(url, token)
    local http = require("http")
    local json = require("json")
    log_debug("GET " .. url .. (token and " (with token)" or " (no token)"))
    -- http.get raises on network errors itself.
    local resp = http.get({
        url = url,
        headers = M.headers(token),
    })
    if not resp then
        error("HTTP request failed: empty response from " .. url)
    end
    local status = resp.status_code
    if status < 200 or status >= 300 then
        error(M.http_error_message(url, status, resp.headers, resp.body, token ~= nil))
    end
    local ok, data = pcall(json.decode, resp.body or "")
    if not ok then
        error("Failed to parse JSON from " .. url)
    end
    return data
end

--- Fetch a JSON API resource that may not exist: nil on 404, data otherwise.
-- Other errors are raised with the same messages as get_json.
function M.try_get_json(url, token)
    local http = require("http")
    local json = require("json")
    local resp = http.get({ url = url, headers = M.headers(token) })
    if resp and resp.status_code == 404 then
        return nil
    end
    if resp and resp.status_code >= 200 and resp.status_code < 300 then
        local ok, data = pcall(json.decode, resp.body or "")
        if ok then
            return data
        end
    end
    -- Let get_json produce its status-specific error message.
    return M.get_json(url, token)
end

-- Maximum number of release pages (100 releases each) that are listed.
local MAX_RELEASE_PAGES = 10

-- Repositories named `repo` that the caller can see, as owner/repo strings,
-- from the search API. Best effort: any failure gives an empty list.
local function find_repos_named(api_url, repo, token)
    local url = string.format("%s/search/repositories?q=%s+in:name&per_page=20", api_url, path_escape(repo))
    local ok, data = pcall(M.try_get_json, url, token)
    local found = {}
    if not ok or type(data) ~= "table" or type(data.items) ~= "table" then
        return found
    end
    for _, item in ipairs(data.items) do
        if type(item) == "table" and type(item.name) == "string" and item.name:lower() == repo:lower() then
            table.insert(found, tostring(item.full_name))
        end
    end
    return found
end

--- Explain a 404 for a repository's releases. GitHub answers 404 both for a
-- missing repository and for a private one the token cannot see, so this
-- checks whether the owner exists and searches for repositories with the
-- same name to suggest the right owner.
function M.repo_not_found_message(api_url, owner, repo, url, token)
    local generic = M.http_error_message(url, 404, {}, "", token ~= nil)
    if api_root_hint(url) then
        -- Every request fails when api_url is not the API root; asking more
        -- questions would only produce misleading answers.
        return generic
    end
    local host = tostring(M.host_from_api_url(api_url))
    local ok, user = pcall(M.try_get_json, api_url .. "/users/" .. path_escape(owner), token)
    local msg
    if ok and user == nil then
        msg = "No user or organization named '" .. owner .. "' exists on " .. host .. "."
    elseif ok then
        msg = "'"
            .. owner
            .. "' exists on "
            .. host
            .. ", but it has no repository named '"
            .. repo
            .. "' that you can see. "
            .. not_found_token_hint(url, token ~= nil)
    else
        return generic
    end
    local suggestions = {}
    for _, full_name in ipairs(find_repos_named(api_url, repo, token)) do
        if full_name:lower() ~= (owner .. "/" .. repo):lower() then
            table.insert(suggestions, full_name)
        end
    end
    if #suggestions > 0 then
        msg = msg .. " Did you mean " .. list_for_error(suggestions, 5) .. "?"
    end
    return "Repository "
        .. owner
        .. "/"
        .. repo
        .. " not found: "
        .. msg
        .. " (GitHub API returned 404 for "
        .. url
        .. ")"
end

--- Fetch all published releases for a repository, up to MAX_RELEASE_PAGES
-- API pages (drafts are included and filtered by the callers). The API's
-- newest-first order is preserved.
function M.list_releases(api_url, owner, repo, token)
    local all = {}
    local page = 1
    local owner_esc = path_escape(owner)
    local repo_esc = path_escape(repo)
    while page <= MAX_RELEASE_PAGES do
        local url = string.format("%s/repos/%s/%s/releases?per_page=100&page=%d", api_url, owner_esc, repo_esc, page)
        local data = M.try_get_json(url, token)
        if data == nil then
            error(M.repo_not_found_message(api_url, owner, repo, url, token))
        end
        if type(data) ~= "table" then
            error("Unexpected JSON listing releases for " .. owner .. "/" .. repo)
        end
        if data.message and data[1] == nil then
            error(
                "GitHub Enterprise API error listing releases for "
                    .. owner
                    .. "/"
                    .. repo
                    .. ": "
                    .. tostring(data.message)
            )
        end
        for _, rel in ipairs(data) do
            table.insert(all, rel)
        end
        if #data < 100 then
            break
        end
        if page == MAX_RELEASE_PAGES then
            log_warn(
                owner
                    .. "/"
                    .. repo
                    .. " has more than "
                    .. (MAX_RELEASE_PAGES * 100)
                    .. " releases; only the newest "
                    .. (MAX_RELEASE_PAGES * 100)
                    .. " are listed"
            )
        end
        page = page + 1
    end
    return all
end

--- Return the tag of the release GitHub marks as "Latest", or nil.
-- That release is never a draft or prerelease.
function M.latest_release_tag(api_url, owner, repo, token)
    local url = string.format("%s/repos/%s/%s/releases/latest", api_url, path_escape(owner), path_escape(repo))
    local data = M.try_get_json(url, token)
    if type(data) ~= "table" then
        return nil
    end
    return nonempty(data.tag_name)
end

--- Remove one conventional leading v from a release tag: only a "v" or "V"
-- directly followed by a digit (v1.2.3 -> 1.2.3, but version-1 stays).
function M.normalize_tag(tag)
    if type(tag) ~= "string" then
        return tag
    end
    return (tag:gsub("^[vV](%d)", "%1"))
end

-- Match a requested version while accepting either v1.2.3 or 1.2.3.
local function version_matches(field, version)
    if type(field) ~= "string" or field == "" then
        return false
    end
    local nf = M.normalize_tag(field)
    return field == version or nf == version or nf == M.normalize_tag(version)
end

-- Split a release asset name into a set of lowercased tokens. Spellings that
-- contain separators are normalized first (x86_64 -> amd64, linux64 ->
-- linux amd64), packaging suffixes are dropped, and dotted parts such as
-- "darwin.arm64" are split unless they are purely numeric (version numbers).
function M.name_tokens(name)
    local lower = name:lower()
    local set = {}
    if ends_with(lower, ".exe") then
        set.exe = true
    end
    local stripped = true
    while stripped do
        stripped = false
        for _, suffix in ipairs(STRIP_SUFFIXES) do
            if #lower > #suffix and ends_with(lower, suffix) then
                lower = lower:sub(1, -#suffix - 1)
                stripped = true
                break
            end
        end
    end
    -- %f frontiers keep these to whole words ("darwin64" is not "win64").
    lower = lower
        :gsub("%f[%w]x86[_%-]64%f[%W]", "amd64")
        :gsub("%f[%w]linux64%f[%W]", "linux-amd64")
        :gsub("%f[%w]linux32%f[%W]", "linux-x86")
        :gsub("%f[%w]win64%f[%W]", "windows-amd64")
    for token in lower:gmatch("[%w%.]+") do
        set[token] = true
        if token:find(".", 1, true) then
            for part in token:gmatch("[%w]+") do
                if part:find("%a") then
                    set[part] = true
                end
            end
        end
    end
    return set
end

-- Test whether a token set contains any token from a list.
local function has_token(tokens, list)
    for _, token in ipairs(list) do
        if tokens[token] then
            return true
        end
    end
    return false
end

-- Return the current OS name and architecture group from RUNTIME.
local function platform()
    local os_type = (RUNTIME.osType or ""):lower()
    local arch_type = (RUNTIME.archType or ""):lower()
    return os_type, RUNTIME_ARCH[arch_type] or arch_type
end

-- Classify an asset's OS tokens: "foreign" when any other OS is named,
-- otherwise "native" when the current OS is named, otherwise "none".
local function os_match(tokens, os_type)
    for name, list in pairs(OS_TOKENS) do
        if name ~= os_type and has_token(tokens, list) then
            return "foreign"
        end
    end
    local native = OS_TOKENS[os_type] or { os_type }
    if has_token(tokens, native) then
        return "native"
    end
    return "none"
end

-- Classify an asset's architecture tokens: "native", "universal", "emulated",
-- "foreign", or "none". The second result is the architecture score.
local function arch_match(tokens, os_type, arch_group)
    if has_token(tokens, ARCH_TOKENS[arch_group] or { arch_group }) then
        return "native", 50
    end
    local foreign_group = nil
    for name, list in pairs(ARCH_TOKENS) do
        if name ~= arch_group and has_token(tokens, list) then
            foreign_group = name
            break
        end
    end
    if foreign_group then
        local emulated = EMULATED_ARCH[os_type] and EMULATED_ARCH[os_type][arch_group]
        if emulated and emulated[foreign_group] then
            return "emulated", emulated[foreign_group]
        end
        return "foreign", -100
    end
    if has_token(tokens, UNIVERSAL_TOKENS) or (os_type == "darwin" and tokens.all) then
        return "universal", 45
    end
    return "none", 0
end

local OS_SCORE = { native = 100, none = 0, foreign = -100 }

-- Score an asset name for the current platform. Returns the score, whether
-- the asset is acceptable without an explicit asset_pattern, and whether the
-- name has neither an OS nor an architecture token. Acceptable means it is
-- not labelled for another OS or architecture and it matches the OS or the
-- architecture (natively, universally, or via emulation). An unlabelled name
-- is not acceptable on its own; pick_asset may still use the only one.
local function score_asset(name, os_type, arch_group)
    local tokens = M.name_tokens(name)
    local os_kind = os_match(tokens, os_type)
    local arch_kind, arch_score = arch_match(tokens, os_type, arch_group)
    local score = OS_SCORE[os_kind] + arch_score
    if tokens.musl then
        score = score - 5
    end
    if os_type == "windows" and tokens.msvc then
        score = score + 3
    end
    if has_token(tokens, PENALIZED_TOKENS) then
        score = score - 40
    end
    local lower_name = name:lower()
    for _, format in ipairs(ASSET_FORMATS) do
        if format.kind == "archiver" and #lower_name > #format.suffix and ends_with(lower_name, format.suffix) then
            score = score + 10
            break
        end
    end
    local unlabelled = os_kind == "none" and arch_kind == "none"
    local acceptable = os_kind ~= "foreign" and arch_kind ~= "foreign" and (os_kind == "native" or arch_kind ~= "none")
    return score, acceptable, unlabelled
end

-- mise's names for the platform, as {{ os() }} and {{ arch() }} return them.
local TEMPLATE_OS = { linux = "linux", darwin = "macos", windows = "windows" }
local TEMPLATE_ARCH = { amd64 = "x64", arm64 = "arm64" }

--- Expand the templates mise's github backend accepts in asset_pattern:
-- {{ version }}, {{ os() }} and {{ arch() }}. os and arch take keyword
-- arguments that rename a value, e.g. {{ os(macos="darwin") }} or
-- {{ arch(x64="x86_64", arm64="aarch64") }}.
function M.expand_template(text, version)
    local os_type, arch_group = platform()
    return (
        text:gsub("{{%s*(.-)%s*}}", function(expr)
            if expr == "version" then
                if type(version) ~= "string" or version == "" then
                    error("{{ version }} is not known here")
                end
                return version
            end
            local fn, args = expr:match("^(%a+)%s*%((.*)%)$")
            local value
            if fn == "os" then
                value = TEMPLATE_OS[os_type] or os_type
            elseif fn == "arch" then
                value = TEMPLATE_ARCH[arch_group] or arch_group
            else
                error("Unsupported template {{ " .. expr .. " }}: use {{ version }}, {{ os() }} or {{ arch() }}")
            end
            for key, _, renamed in args:gmatch("([%w_]+)%s*=%s*([\"'])(.-)%2") do
                if key == value then
                    value = renamed
                end
            end
            return value
        end)
    )
end

--- Convert a glob (* matches any run of characters, ? one character) into an
-- anchored Lua pattern that matches the whole string.
function M.glob_pattern(glob)
    local parts = { "^" }
    for i = 1, #glob do
        local c = glob:sub(i, i)
        if c == "*" then
            table.insert(parts, ".*")
        elseif c == "?" then
            table.insert(parts, ".")
        elseif c:find("[%^%$%(%)%%%.%[%]%+%-]") then
            table.insert(parts, "%" .. c)
        else
            table.insert(parts, c)
        end
    end
    table.insert(parts, "$")
    return table.concat(parts)
end

-- Error for a release without a usable asset, listing what it has.
local function no_asset_error(names, skipped_package, filter)
    local msg = "No matching release asset for this platform ("
        .. tostring(RUNTIME.osType)
        .. "/"
        .. tostring(RUNTIME.archType)
        .. ")"
    if filter then
        msg = msg .. " with " .. filter
    end
    msg = msg .. ". Available assets: " .. list_for_error(names)
    if skipped_package then
        msg = msg .. ". OS packages (.deb, .rpm, .msi, .pkg, ...) cannot be installed by this plugin"
    end
    error(msg)
end

--- Select the release asset to install, as mise's github backend does.
-- asset_pattern is a glob for the whole asset name ({{ version }}, {{ os() }}
-- and {{ arch() }} are expanded). It replaces platform detection, and the
-- shortest matching name wins. Otherwise the asset is chosen for the current
-- platform, among the assets whose names contain `matching` when it is set.
-- Checksum/signature sidecars and OS packages are never selected, and assets
-- labelled for another OS or architecture are rejected. One asset with
-- neither label is selected when it is the only unlabelled candidate.
function M.pick_asset(assets, options, version)
    options = options or {}
    local names = {}
    for _, asset in ipairs(assets or {}) do
        if type(asset.name) == "string" and asset.name ~= "" then
            table.insert(names, asset.name)
        end
    end
    local glob = option_string(options, "asset_pattern")
    if glob then
        glob = M.expand_template(glob, version)
        local lua_pattern = M.glob_pattern(glob)
        local best, skipped_package = nil, false
        for _, asset in ipairs(assets or {}) do
            local name = asset.name
            if type(name) == "string" and name:match(lua_pattern) then
                if is_package(name) then
                    skipped_package = true
                elseif not is_sidecar(name) and (best == nil or #name < #best.name) then
                    best = asset
                end
            end
        end
        if not best then
            local filter = "asset_pattern = " .. glob
            if not glob:find("[%*%?]") then
                -- 1.x matched asset_pattern as a substring.
                filter = filter
                    .. " (asset_pattern must match the whole name: add * wildcards, or use matching for a substring)"
            end
            no_asset_error(names, skipped_package, filter)
        end
        log_debug("Selected asset " .. best.name .. " (asset_pattern " .. glob .. ")")
        return best
    end
    local os_type, arch_group = platform()
    local filter = option_string(options, "matching")
    if filter ~= nil then
        filter = filter:lower()
    end
    local skipped_package = false
    local candidates = {}
    local unlabelled_count = 0
    for _, asset in ipairs(assets or {}) do
        local name = asset.name
        if type(name) == "string" and name ~= "" then
            local lower = name:lower()
            if filter == nil or contains(lower, filter) then
                if is_package(lower) then
                    skipped_package = true
                elseif not is_sidecar(lower) then
                    local score, acceptable, unlabelled = score_asset(lower, os_type, arch_group)
                    if unlabelled then
                        unlabelled_count = unlabelled_count + 1
                    end
                    table.insert(candidates, {
                        asset = asset,
                        score = score,
                        acceptable = acceptable,
                        unlabelled = unlabelled,
                    })
                end
            end
        end
    end
    local best, best_score = nil, nil
    for _, item in ipairs(candidates) do
        local fallback = item.unlabelled and unlabelled_count == 1
        if (item.acceptable or fallback) and (best_score == nil or item.score > best_score) then
            best = item.asset
            best_score = item.score
        end
    end
    if not best then
        no_asset_error(names, skipped_package, filter and ("matching = " .. filter))
    end
    log_debug("Selected asset " .. best.name .. " (score " .. tostring(best_score) .. ")")
    return best
end

-- Use tag_name when available and fall back to the release display name.
local function release_tag(rel)
    return nonempty(rel.tag_name) or nonempty(rel.name)
end

--- Find a non-draft release matching a requested version.
-- Matching accepts both the normalized and v-prefixed forms.
function M.find_release(releases, version)
    local available = {}
    for _, rel in ipairs(releases or {}) do
        if rel.draft ~= true then
            local tag = release_tag(rel)
            if tag then
                table.insert(available, M.normalize_tag(tag))
            end
            if version_matches(rel.tag_name, version) or version_matches(rel.name, version) then
                log_debug("Selected release " .. tostring(tag) .. " for version " .. tostring(version))
                return rel
            end
        end
    end
    error("Unknown version '" .. tostring(version) .. "'. Available: " .. list_for_error(available, 20))
end

--- Report whether the tool option `prerelease` asks for prereleases.
function M.include_prereleases(options)
    local value = type(options) == "table" and options.prerelease
    if type(value) == "string" then
        value = trim(value):lower()
        return value == "true" or value == "1" or value == "yes"
    end
    return value == true
end

--- Convert non-draft releases into unique versions, oldest first.
-- The API returns releases newest-first; iterating in reverse gives oldest-first.
-- Prereleases are skipped unless include_prereleases is true. mise treats the
-- last version as `latest`, so the release GitHub marks as "Latest"
-- (latest_tag) is moved to the end: a backport published after a newer
-- major release then does not become `latest`.
function M.versions_from_releases(releases, include_prereleases, latest_tag)
    local seen = {}
    local result = {}
    local list = releases or {}
    for i = #list, 1, -1 do
        local rel = list[i]
        if rel.draft ~= true and (include_prereleases or rel.prerelease ~= true) then
            local tag = release_tag(rel)
            if tag then
                local v = M.normalize_tag(tag)
                if v ~= "" and not seen[v] then
                    seen[v] = true
                    table.insert(result, v)
                end
            end
        end
    end
    local latest = latest_tag and M.normalize_tag(latest_tag)
    if latest and seen[latest] and result[#result] ~= latest then
        for i, v in ipairs(result) do
            if v == latest then
                table.remove(result, i)
                break
            end
        end
        table.insert(result, latest)
    end
    return result
end

--- Fetch the non-draft release for one version, trying the tags endpoint
-- for the version as given and with/without a leading "v" before falling
-- back to the full release list (for releases found only by display name).
function M.get_release(api_url, owner, repo, version, token)
    local candidates = { version }
    local normalized = M.normalize_tag(version)
    if normalized ~= version then
        table.insert(candidates, normalized)
    elseif version:match("^%d") then
        table.insert(candidates, "v" .. version)
    end
    for _, tag in ipairs(candidates) do
        local url = string.format(
            "%s/repos/%s/%s/releases/tags/%s",
            api_url,
            path_escape(owner),
            path_escape(repo),
            path_escape(tag)
        )
        local rel = M.try_get_json(url, token)
        if type(rel) == "table" and rel.draft ~= true and type(rel.assets) == "table" then
            return rel
        end
    end
    return M.find_release(M.list_releases(api_url, owner, repo, token), version)
end

--- Return how an asset is installed: a table with `suffix` and `kind`
-- ("archiver", "compressed" or "unsupported"), or nil for a raw binary.
function M.asset_format(name)
    if type(name) ~= "string" then
        return nil
    end
    local lower = name:lower()
    for _, format in ipairs(ASSET_FORMATS) do
        if #lower > #format.suffix and ends_with(lower, format.suffix) then
            return format
        end
    end
    return nil
end

--- Strip path components from an asset name and reject unusable filenames.
function M.safe_filename(name)
    if type(name) ~= "string" then
        return nil
    end
    local base = name:gsub("\\", "/"):match("([^/]*)$")
    if base == "" or base == "." or base == ".." then
        return nil
    end
    return base
end

--- Download one release asset after enforcing HTTPS and same-host policy.
-- API asset URLs receive the token; browser URLs never receive it.
function M.download_asset(asset, dest, token, api_url)
    local http = require("http")
    local file = require("file")
    local url = asset.url
    local from_api = type(url) == "string" and url ~= ""
    if not from_api then
        url = asset.browser_download_url
    end
    if type(url) ~= "string" or url == "" then
        error("Release asset has no download URL: " .. tostring(asset.name))
    end
    if not is_https(url) then
        error("Download URL must be HTTPS")
    end
    if not M.same_http_host(url, api_url) then
        local function authority(u)
            local host, port = host_and_port(u)
            return tostring(host) .. (port and (":" .. port) or "")
        end
        error(
            "Download URL host "
                .. authority(url)
                .. " does not match the api_url host "
                .. authority(api_url)
                .. "; downloads are only accepted from the API host and port (see Security in the README)"
        )
    end
    local headers = M.headers(from_api and token or nil, "application/octet-stream")
    log_debug("Downloading " .. tostring(asset.name) .. " from " .. url)
    -- http.download_file raises on network and HTTP errors itself.
    http.download_file({ url = url, headers = headers }, dest)
    if not file.exists(dest) then
        error("Download failed: file was not written")
    end
end

-- Verification modes for downloaded assets (tool option `verify`, env MISE_<NAME>_VERIFY).
local VERIFY_MODES = { auto = true, required = true, off = true }

--- Return the download verification mode: "auto" (default), "required" or "off".
function M.verify_mode(options)
    local value = option_string(options, "verify") or instance_env("VERIFY") or "auto"
    value = trim(value):lower()
    if not VERIFY_MODES[value] then
        error("Invalid verify mode '" .. value .. "': use auto, required or off")
    end
    return value
end

-- Release assets that list checksums for several files, matched case-insensitively.
local CHECKSUM_LIST_NAMES = {
    "checksums.txt",
    "checksums.sha256",
    "sha256sums",
    "sha256sums.txt",
    "sha256sum.txt",
}

local function is_checksum_list(name)
    local lower = name:lower()
    for _, n in ipairs(CHECKSUM_LIST_NAMES) do
        if lower == n then
            return true
        end
    end
    -- e.g. tool_1.2.3_checksums.txt, tool-1.2.3-SHA256SUMS
    return ends_with(lower, "checksums.txt") or ends_with(lower, "sha256sums") or ends_with(lower, "sha256sums.txt")
end

--- Return the lowercase hex SHA-256 from a GitHub asset `digest` ("sha256:<hex>"), or nil.
function M.digest_sha256(asset)
    local digest = type(asset) == "table" and asset.digest
    if type(digest) ~= "string" then
        return nil
    end
    local hex = digest:match("^[Ss][Hh][Aa]256:(%x+)$")
    if hex and #hex == 64 then
        return hex:lower()
    end
    return nil
end

--- Find the SHA-256 for `name` in checksum file text.
-- Accepts "<hex>  name", "<hex> *name", "<hex>  ./name" and BSD
-- "SHA256 (name) = <hex>" lines, and a file that
-- holds a single hash (a per-asset sidecar) when single_ok is true.
function M.parse_checksums(text, name, single_ok)
    if type(text) ~= "string" then
        return nil
    end
    local hashes = {}
    for line in text:gmatch("[^\r\n]+") do
        local hex, rest = line:match("^%s*(%x+)%s+%*?(.-)%s*$")
        if not hex then
            -- BSD style: "SHA256 (name) = <hex>"
            rest, hex = line:match("^%s*SHA256 %((.-)%) = (%x+)%s*$")
        end
        if hex and #hex == 64 then
            rest = rest:gsub("^%./", "")
            if rest == name then
                return hex:lower()
            end
            table.insert(hashes, { hex = hex:lower(), rest = rest })
        else
            local only = line:match("^%s*(%x+)%s*$")
            if only and #only == 64 then
                table.insert(hashes, { hex = only:lower(), rest = "" })
            end
        end
    end
    if single_ok and #hashes == 1 then
        return hashes[1].hex
    end
    return nil
end

-- Download a small checksum asset next to the downloads and return its text.
local function fetch_text_asset(asset, dir, token, api_url)
    local file = require("file")
    local name = M.safe_filename(asset.name)
    if not name then
        return nil
    end
    local path = file.join_path(dir, name)
    M.download_asset(asset, path, token, api_url)
    local f = io.open(path, "rb")
    if not f then
        return nil
    end
    local text = f:read("*a")
    f:close()
    return text
end

--- Find the expected SHA-256 for `asset` in release `assets`.
-- Prefers the asset's API `digest`, then a "<name>.sha256" / ".sha256sum"
-- sidecar, then a release-wide checksums file. Returns hex, source (or nil).
function M.expected_sha256(asset, assets, dir, token, api_url)
    local hex = M.digest_sha256(asset)
    if hex then
        return hex, "GitHub asset digest"
    end
    local by_name = {}
    for _, a in ipairs(assets or {}) do
        if type(a) == "table" and type(a.name) == "string" then
            by_name[a.name] = a
        end
    end
    for _, suffix in ipairs({ ".sha256", ".sha256sum", ".sha256.txt" }) do
        local sidecar = by_name[asset.name .. suffix]
        if sidecar then
            hex = M.parse_checksums(fetch_text_asset(sidecar, dir, token, api_url), asset.name, true)
            if hex then
                return hex, sidecar.name
            end
        end
    end
    for _, a in ipairs(assets or {}) do
        if type(a) == "table" and type(a.name) == "string" and a ~= asset and is_checksum_list(a.name) then
            hex = M.parse_checksums(fetch_text_asset(a, dir, token, api_url), asset.name, false)
            if hex then
                return hex, a.name
            end
        end
    end
    return nil
end

--- Compute the lowercase hex SHA-256 of a file. Uses mise's checksum module
-- (mise 2026.12.0 and newer); older mise falls back to certutil on Windows
-- and sha256sum or shasum elsewhere.
function M.sha256_file(path)
    local has_checksum, checksum = pcall(require, "checksum")
    if has_checksum and type(checksum) == "table" and type(checksum.digest) == "function" then
        local ok, hex = pcall(checksum.digest, path, "sha256")
        if not ok then
            error("Could not compute SHA-256 of " .. path .. ": " .. tostring(hex))
        end
        return tostring(hex):lower()
    end
    local cmd = require("cmd")
    local ok, out
    if is_windows() then
        if path:find('"', 1, true) then
            error("Cannot hash a path containing a double quote: " .. path)
        end
        ok, out = pcall(cmd.exec, 'certutil -hashfile "' .. path .. '" SHA256', { timeout = 300 })
    else
        ok, out = pcall(
            cmd.exec,
            'if command -v sha256sum >/dev/null 2>&1; then sha256sum "$MISE_GHE_HASH_FILE"; '
                .. 'else shasum -a 256 "$MISE_GHE_HASH_FILE"; fi',
            { env = { MISE_GHE_HASH_FILE = path }, timeout = 300 }
        )
    end
    if not ok then
        error("Could not compute SHA-256 of " .. path .. ": " .. tostring(out))
    end
    for line in tostring(out):gmatch("[^\r\n]+") do
        -- sha256sum/shasum print "<hex>  <path>"; certutil prints the hash on
        -- its own line, with spaces between the bytes in older versions.
        local hex = line:match("^(%x+)%s")
        if not hex or #hex ~= 64 then
            hex = line:gsub("%s", ""):match("^(%x+)$")
        end
        if hex and #hex == 64 then
            return hex:lower()
        end
    end
    error("Could not parse SHA-256 output for " .. path)
end

--- Verify a downloaded asset against its published SHA-256.
-- mode "off" skips; "auto" warns when no checksum is published; "required"
-- fails then. A mismatch always fails. Returns the checksum source or nil.
function M.verify_asset(path, asset, assets, mode, dir, token, api_url)
    if mode == "off" then
        return nil
    end
    local expected, source = M.expected_sha256(asset, assets, dir, token, api_url)
    if not expected then
        local msg = "No SHA-256 published for release asset " .. tostring(asset.name)
        if mode == "required" then
            error(msg .. ' (verify = required). Set verify = "auto" or "off" to install it unverified.')
        end
        log_warn(msg .. "; installing it unverified")
        return nil
    end
    local actual = M.sha256_file(path)
    if actual ~= expected then
        error(
            "SHA-256 mismatch for "
                .. tostring(asset.name)
                .. ": expected "
                .. expected
                .. " ("
                .. source
                .. "), got "
                .. actual
        )
    end
    log_debug("Verified SHA-256 of " .. tostring(asset.name) .. " against " .. source)
    return source
end

-- Decompress a single compressed binary (.gz, .xz, .bz2, .zst) to dest.
local function decompress_single(format, source, dest)
    if is_windows() then
        error(
            "Single-file "
                .. format.suffix
                .. " assets are not supported on Windows. Set asset_pattern to select a .zip or .exe asset."
        )
    end
    local cmd = require("cmd")
    local command = format.tool .. ' -dc "$MISE_GHE_SOURCE" > "$MISE_GHE_DEST"'
    local ok, err = pcall(cmd.exec, command, { env = { MISE_GHE_SOURCE = source, MISE_GHE_DEST = dest } })
    if not ok then
        error("Failed to decompress " .. source .. " (is " .. format.tool .. " installed?): " .. tostring(err))
    end
end

-- File extensions Windows runs through PATHEXT.
local WINDOWS_EXEC_SUFFIXES = { ".exe", ".cmd", ".bat", ".ps1", ".com" }
-- Of those, the ones Linux and macOS cannot run (PowerShell scripts can).
local WINDOWS_ONLY_SUFFIXES = { ".exe", ".cmd", ".bat", ".com" }

-- Last path component of a file path (either separator).
local function basename(path)
    return path:match("([^/\\]+)[/\\]*$") or path
end

-- Remove a directory left empty by install_asset. file.remove exists from
-- mise 2026.12.0; older mise uses os.remove (POSIX) or rmdir (Windows). A
-- leftover empty directory is harmless, so failures are ignored.
local function remove_empty_dir(path)
    local file = require("file")
    if type(file.remove) == "function" and pcall(file.remove, path, { recursive = true }) then
        return
    end
    if is_windows() then
        pcall(require("cmd").exec, 'rmdir "%MISE_GHE_DIR%"', { env = { MISE_GHE_DIR = path } })
    else
        os.remove(path)
    end
end

-- Directory name for extraction inside install_path, so every move stays on
-- one filesystem.
local EXTRACT_DIR = ".mise-ghe-extract"

--- Extract an archive into install_path.
-- strip_components (tool option) "1" always removes one leading directory and
-- "0" never does. By default one directory is removed only when the archive
-- holds a single top-level directory and nothing else, as mise's own github
-- backend does; archives with files or several directories at the top level
-- are installed as they are.
function M.extract_archive(archive, install_path, options)
    local file = require("file")
    local archiver = require("archiver")
    local strip = option_string(options, "strip_components")
    if strip ~= nil and strip ~= "0" and strip ~= "1" then
        error("strip_components must be 0 or 1, got: " .. strip)
    end
    if strip == "1" then
        archiver.decompress(archive, install_path, { strip_components = 1 })
        return
    end
    local staging = file.join_path(install_path, EXTRACT_DIR)
    archiver.decompress(archive, staging)
    local entries = file.list(staging)
    local root = staging
    if strip == nil and #entries == 1 then
        local st = file.stat(entries[1])
        if st and st.is_dir and not st.is_symlink then
            root = entries[1]
            log_debug("Removing the archive's top-level directory " .. basename(root))
        end
    end
    for _, entry in ipairs(file.list(root)) do
        file.move(entry, file.join_path(install_path, basename(entry)))
    end
    if root ~= staging then
        remove_empty_dir(root)
    end
    remove_empty_dir(staging)
end

-- Magic numbers of native executables (ELF, Mach-O thin and fat) and scripts.
-- Fat Mach-O shares 0xCAFEBABE with Java class files, which are excluded by name.
local EXEC_MAGIC = { "\127ELF", "\207\250\237\254", "\206\250\237\254", "\254\237\250\207", "\254\237\250\206" }
local FAT_MACHO_MAGIC = "\202\254\186\190"

-- Report whether a file starts like a program: a native binary or a #! script.
local function looks_executable(path)
    local f = io.open(path, "rb")
    if not f then
        return false
    end
    local head = f:read(4) or ""
    f:close()
    if head:sub(1, 2) == "#!" then
        return true
    end
    for _, magic in ipairs(EXEC_MAGIC) do
        if head == magic then
            return true
        end
    end
    return head == FAT_MACHO_MAGIC and not ends_with(path:lower(), ".class")
end

-- Report whether a Unix permission string such as "755" grants any execute bit.
local function mode_is_executable(mode)
    if type(mode) ~= "string" then
        return false
    end
    for digit in mode:sub(-3):gmatch("%d") do
        if tonumber(digit) % 2 == 1 then
            return true
        end
    end
    return false
end

-- Regular files directly in install_path and in install_path/bin.
local function installed_files(install_path)
    local file = require("file")
    local list = {}
    for _, dir in ipairs({ install_path, file.join_path(install_path, "bin") }) do
        local st = file.stat(dir)
        if st and st.is_dir then
            for _, entry in ipairs(file.list(dir)) do
                local est = file.stat(entry)
                if est and est.is_file and basename(entry) ~= EXTRACT_DIR then
                    table.insert(list, { path = entry, mode = est.mode })
                end
            end
        end
    end
    return list
end

--- Return the executables that mise puts on PATH (install_path and its bin/)
-- after an archive was extracted. On Unix, programs whose execute bit the
-- archive dropped (zip files made on Windows often have none) get it back,
-- and Windows programs (.exe, .bat, ...) do not count even when their
-- execute bit is set.
function M.archive_executables(install_path)
    local result = {}
    for _, f in ipairs(installed_files(install_path)) do
        local windows_program = any_suffix(f.path:lower(), WINDOWS_ONLY_SUFFIXES)
        if is_windows() then
            if any_suffix(f.path:lower(), WINDOWS_EXEC_SUFFIXES) then
                table.insert(result, f.path)
            end
        elseif windows_program then
            log_debug("Ignoring Windows program " .. basename(f.path))
        elseif mode_is_executable(f.mode) then
            table.insert(result, f.path)
        elseif looks_executable(f.path) then
            log_debug("Restoring the execute bit of " .. basename(f.path))
            M.chmod_x(f.path)
            table.insert(result, f.path)
        end
    end
    return result
end

-- Warn when an archive installed on Linux or macOS holds only Windows
-- programs: an asset without an OS in its name can be a Windows build.
local function warn_if_windows_only(install_path, executables, asset_name)
    if is_windows() or #executables > 0 then
        return
    end
    local exes = {}
    for _, f in ipairs(installed_files(install_path)) do
        if any_suffix(f.path:lower(), WINDOWS_ONLY_SUFFIXES) then
            table.insert(exes, basename(f.path))
        end
    end
    if #exes > 0 then
        log_warn(
            tostring(asset_name)
                .. " contains only Windows programs ("
                .. list_for_error(exes, 5)
                .. "), which do not run on "
                .. tostring(RUNTIME.osType)
                .. ". The release may have no build for this platform; set asset_pattern to choose another asset."
        )
    end
end

-- Add the Windows executable extension a name needs to run, unless it has one.
-- `like` is a file name whose extension is reused (default .exe).
local function windows_exec_name(name, like)
    if not is_windows() or any_suffix(name:lower(), WINDOWS_EXEC_SUFFIXES) then
        return name
    end
    local ext = ".exe"
    if type(like) == "string" then
        for _, suffix in ipairs(WINDOWS_EXEC_SUFFIXES) do
            if ends_with(like:lower(), suffix) then
                ext = suffix
            end
        end
    end
    return name .. ext
end

-- Name without a Windows executable extension, lowercased, for comparisons.
local function exec_stem(path)
    local name = basename(path):lower()
    for _, suffix in ipairs(WINDOWS_EXEC_SUFFIXES) do
        if ends_with(name, suffix) then
            return name:sub(1, -#suffix - 1)
        end
    end
    return name
end

--- Choose the executable rename_exe renames, as mise's github backend does:
-- the one named after the repository, else the first whose name contains the
-- repository name, else the first one.
function M.main_executable(executables, repo)
    local lower_repo = repo:lower()
    for _, path in ipairs(executables) do
        if exec_stem(path) == lower_repo then
            return path
        end
    end
    for _, path in ipairs(executables) do
        if contains(exec_stem(path), lower_repo) then
            return path
        end
    end
    return executables[1]
end

-- Rename the main executable of an extracted archive to rename_exe.
local function rename_main_executable(executables, new_name, repo)
    local file = require("file")
    local safe = M.safe_filename(new_name)
    if not safe then
        error("Invalid rename_exe: " .. tostring(new_name))
    end
    local target = M.main_executable(executables, repo)
    if not target then
        error("rename_exe = " .. safe .. ": the archive contains no executable to rename")
    end
    local dest_name = windows_exec_name(safe, basename(target))
    local dest = file.join_path(parent_dir(target) or ".", dest_name)
    if dest == target then
        return
    end
    if file.exists(dest) then
        error("rename_exe = " .. safe .. ": " .. dest_name .. " already exists in the archive")
    end
    log_debug("Renaming " .. basename(target) .. " to " .. dest_name)
    file.move(target, dest)
end

--- Install a downloaded asset into install_path according to its format.
-- Archives are extracted (see extract_archive), programs that lost their
-- execute bit get it back, and rename_exe renames the main executable.
-- Single compressed binaries are decompressed and raw binaries moved, both
-- to the name from bin_name() and marked executable.
function M.install_asset(path, install_path, options, repo, asset_name)
    local file = require("file")
    local format = M.asset_format(path)
    if format and format.kind == "unsupported" then
        error(
            "Unsupported asset format "
                .. format.suffix
                .. ": "
                .. path
                .. ". Supported: .tar.gz/.tgz, .tar.xz/.txz, .tar.bz2/.tbz/.tbz2, .zip,"
                .. " single .gz/.xz/.bz2/.zst files and raw binaries. Set asset_pattern to choose another asset."
        )
    end
    if format and format.kind == "archiver" then
        local archive = path
        local canonical = file.join_path(parent_dir(path) or ".", "mise-ghe-asset" .. format.ext)
        if canonical ~= path then
            file.move(path, canonical)
            archive = canonical
        end
        M.extract_archive(archive, install_path, options)
        local executables = M.archive_executables(install_path)
        warn_if_windows_only(install_path, executables, asset_name or basename(path))
        local rename = option_string(options, "rename_exe")
        if rename then
            rename_main_executable(executables, rename, repo)
        end
        return
    end
    local dest = file.join_path(install_path, M.bin_name(options, repo, M.safe_filename(path)))
    if format and format.kind == "compressed" then
        decompress_single(format, path, dest)
    else
        file.move(path, dest)
    end
    M.chmod_x(dest)
end

--- Mark an installed non-Windows binary executable.
function M.chmod_x(path)
    if is_windows() then
        return
    end
    local cmd = require("cmd")
    cmd.exec('chmod +x "$MISE_GHE_BIN"', { env = { MISE_GHE_BIN = path } })
end

--- Resolve and validate the installed name of a single-file asset.
-- The bin option is preferred; rename_exe means the same for a single file.
-- On Windows the name gets the asset's executable extension (default .exe)
-- unless it already has one, because Windows only runs files with a PATHEXT
-- extension.
function M.bin_name(options, repo, asset_name)
    local name = option_string(options, "bin") or option_string(options, "rename_exe") or repo
    local safe = M.safe_filename(name)
    if not safe then
        error("Invalid binary name")
    end
    return windows_exec_name(safe, asset_name)
end

return M
