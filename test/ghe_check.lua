-- Optional offline checks for lib/ghe.lua. No network.
--   lua test/ghe_check.lua

local script = arg and arg[0] or "./test/ghe_check.lua"
local dir = script:match("^(.*)[/\\]") or "."
package.path = dir .. "/../lib/?.lua;" .. package.path

RUNTIME = { osType = "linux", archType = "amd64" }

local ghe = require("ghe")

local function assert_eq(got, expected, msg)
    if got ~= expected then
        error((msg or "assert_eq") .. ": expected " .. tostring(expected) .. ", got " .. tostring(got), 2)
    end
end

local function assert_err(fn, needle, msg)
    local ok, err = pcall(fn)
    if ok then
        error((msg or "assert_err") .. ": expected error containing " .. needle, 2)
    end
    if tostring(err):find(needle, 1, true) == nil then
        error((msg or "assert_err") .. ": expected '" .. needle .. "' in " .. tostring(err), 2)
    end
end

assert_eq(ghe.normalize_tag("v1.2.3"), "1.2.3", "strip v")
assert_eq(ghe.normalize_tag("1.2.3-rc.1"), "1.2.3-rc.1", "keep prerelease")
assert_eq(ghe.normalize_tag("release-1.2"), "release-1.2", "keep other prefix")
assert_eq(ghe.normalize_tag("V2.0.0"), "2.0.0", "strip capital V")
assert_eq(ghe.normalize_tag("version-1"), "version-1", "keep v not followed by a digit")
assert_eq(ghe.normalize_tag("vnext"), "vnext", "keep v word")

local owner, repo = ghe.parse_tool("org/repo")
assert_eq(owner, "org", "parse owner")
assert_eq(repo, "repo", "parse repo")
assert_err(function()
    ghe.parse_tool("org/repo/unused")
end, "owner/repo", "extra path components are an error")
owner, repo = ghe.parse_tool(" /org/repo/ ")
assert_eq(owner .. "/" .. repo, "org/repo", "surrounding slashes and spaces are trimmed")
assert_err(function()
    ghe.parse_tool("org")
end, "owner/repo", "missing slash")

assert_eq(ghe.api_url({ api_url = "https://ghe.example/api/v3/" }), "https://ghe.example/api/v3", "strip slash")
assert_err(function()
    ghe.api_url({ api_url = "http://ghe.example/api/v3" })
end, "HTTPS", "reject http")
assert_err(function()
    ghe.api_url({ api_url = "https://user:pass@ghe.example/api/v3" })
end, "userinfo", "reject userinfo")
assert_eq(ghe.host_from_api_url("https://github.mycompany.com/api/v3"), "github.mycompany.com", "host")
assert_eq(
    ghe.host_from_api_url("https://user:pass@github.mycompany.com:443/api/v3"),
    "github.mycompany.com",
    "strip userinfo/port"
)
assert_eq(
    ghe.same_http_host("https://ghe.example/api/v3/repos/o/r/releases/assets/1", "https://ghe.example/api/v3"),
    true,
    "same host"
)
assert_eq(ghe.same_http_host("https://evil.example/x", "https://ghe.example/api/v3"), false, "other host")
assert_eq(
    ghe.same_http_host("https://company.ghe.com/o/r/releases/download/v1/x", "https://api.company.ghe.com/api/v3"),
    true,
    "api. prefix overlap"
)
assert_eq(
    ghe.same_http_host("https://api.ghe.example/repos/o/r/releases/assets/1", "https://ghe.example/api/v3"),
    false,
    "api. prefix of a GHES host is a different host"
)
assert_eq(
    ghe.same_http_host("https://api.api.company.ghe.com/x", "https://api.company.ghe.com"),
    false,
    "doubled api. prefix is a different host"
)
assert_eq(
    ghe.same_http_host("https://api.company.ghe.com/x", "https://company.ghe.com"),
    false,
    "bare ghe.com host does not accept its api. name"
)
assert_eq(
    ghe.same_http_host("https://github.com/o/r/releases/download/v1/a", "https://api.github.com"),
    true,
    "github.com downloads match api.github.com"
)
assert_eq(
    ghe.same_http_host("https://api.github.com/repos/o/r/releases/assets/1", "https://api.github.com"),
    true,
    "api.github.com exact"
)
assert_eq(
    ghe.same_http_host("https://evil.github.com/x", "https://api.github.com"),
    false,
    "other github.com subdomain"
)
assert_eq(
    ghe.same_http_host("https://notghe.example/x", "https://api.notghe.example"),
    false,
    "generic api. host does not accept the bare host"
)
assert_eq(ghe.safe_filename("tool.tar.gz"), "tool.tar.gz", "basename plain")
assert_eq(ghe.safe_filename("../evil"), "evil", "basename parent")
assert_eq(ghe.safe_filename("foo/../../../tmp/x"), "x", "basename traversal")
assert_eq(ghe.safe_filename(".."), nil, "reject ..")
assert_eq(ghe.safe_filename("."), nil, "reject .")
local gh_hosts = ghe.gh_hosts_for_api_url("https://api.company.ghe.com/api/v3")
assert_eq(gh_hosts[1], "api.company.ghe.com", "api host first")
assert_eq(gh_hosts[2], "company.ghe.com", "data residency web host")
gh_hosts = ghe.gh_hosts_for_api_url("https://github.mycompany.com/api/v3")
assert_eq(#gh_hosts, 1, "no extra host")
assert_eq(gh_hosts[1], "github.mycompany.com", "ghe host")
gh_hosts = ghe.gh_hosts_for_api_url("https://api.github.com")
assert_eq(gh_hosts[1], "api.github.com", "api.github.com first")
assert_eq(gh_hosts[2], "github.com", "github.com paired")
gh_hosts = ghe.gh_hosts_for_api_url("https://api.ghe.example/api/v3")
assert_eq(#gh_hosts, 1, "GHES api. prefix is not paired")
assert_eq(gh_hosts[1], "api.ghe.example", "GHES api host kept")
gh_hosts = ghe.gh_hosts_for_api_url("https://api.api.company.ghe.com")
assert_eq(#gh_hosts, 1, "doubled api. prefix adds no alias")
gh_hosts = ghe.gh_hosts_for_api_url("https://api.api.ghe.com")
assert_eq(#gh_hosts, 1, "api.api.ghe.com adds no alias")
gh_hosts = ghe.gh_hosts_for_api_url("https://api.notghe.example/api/v3")
assert_eq(#gh_hosts, 1, "generic api. host has no alias")
assert_eq(gh_hosts[1], "api.notghe.example", "generic api. host kept")

local prev_cmd = package.loaded.cmd
package.loaded.cmd = {
    exec = function()
        error("gh should not run when token option is set")
    end,
}
assert_eq(ghe.token({ token = "  abc  " }, "https://ghe.example/api/v3"), "abc", "trim token")
package.loaded.cmd = prev_cmd

local gh_calls = {}
package.loaded.cmd = {
    exec = function(command, opts)
        if command ~= "gh auth token" then
            error("unexpected command: " .. tostring(command))
        end
        if command:find("ghe.example", 1, true) then
            error("host must not be interpolated into the command")
        end
        if opts.env.GH_PROMPT_DISABLED ~= "1" then
            error("GH_PROMPT_DISABLED must be set")
        end
        table.insert(gh_calls, opts.env.GH_HOST)
        if opts.env.GH_HOST == "ghe.example" then
            return "  ghp_from_gh  \n"
        end
        error("no token for " .. tostring(opts.env.GH_HOST))
    end,
}
assert_eq(ghe.token_from_gh("https://ghe.example/api/v3"), "ghp_from_gh", "gh auth token")
assert_eq(gh_calls[1], "ghe.example", "GH_HOST")
if not os.getenv("MISE_GHE_TOKEN") then
    assert_eq(ghe.token({}, "https://ghe.example/api/v3"), "ghp_from_gh", "gh before generic GITHUB_TOKEN")
end
package.loaded.cmd = {
    exec = function()
        error("gh missing")
    end,
}
assert_eq(ghe.token_from_gh("https://ghe.example/api/v3"), nil, "gh missing is nil")
package.loaded.cmd = prev_cmd

local prev_runtime = RUNTIME
local prev_file = package.loaded.file
local prev_getenv = os.getenv
local seen_gh_env, seen_gh_opts
RUNTIME = {
    osType = "linux",
    archType = "amd64",
    pluginDirPath = "/home/test/.local/share/mise/plugins/ghe",
}
os.getenv = function(name)
    if name == "PATH" then
        return "/usr/bin"
    end
    return nil
end
package.loaded.file = {
    join_path = function(...)
        local parts = {}
        for i = 1, select("#", ...) do
            parts[i] = select(i, ...)
        end
        return table.concat(parts, "/")
    end,
    exists = function(path)
        return path == "/home/test/.config/gh/hosts.yml" or path == "/home/test/.local/share/mise/shims/gh"
    end,
}
package.loaded.cmd = {
    exec = function(command, opts)
        if command ~= "gh auth token" then
            error("unexpected command: " .. tostring(command))
        end
        seen_gh_env = opts.env
        seen_gh_opts = opts
        return "ghp_from_gh"
    end,
}
assert_eq(ghe.token_from_gh("https://ghe.example/api/v3"), "ghp_from_gh", "gh token with mise env")
assert_eq(seen_gh_env.GH_CONFIG_DIR, "/home/test/.config/gh", "gh config dir")
-- #10: mise removes its shims from the hook PATH on purpose; the plugin must not
-- add them back (a mise-managed gh comes from PLUGIN.depends instead).
assert_eq(seen_gh_env.PATH, "/usr/bin", "mise shims are not added to PATH")
assert_eq(seen_gh_env.MISE_GHE_IN_GH_LOOKUP, "1", "recursion guard set for gh")
assert_eq(seen_gh_opts.timeout, 15, "gh auth token has a timeout")

-- #10: GH_CONFIG_DIR is only discovered when gh has no home to resolve it from.
os.getenv = function(name)
    if name == "PATH" then
        return "/usr/bin"
    end
    if name == "HOME" then
        return "/home/test"
    end
    return nil
end
assert_eq(ghe.token_from_gh("https://ghe.example/api/v3"), "ghp_from_gh", "gh token with HOME")
assert_eq(seen_gh_env.GH_CONFIG_DIR, nil, "GH_CONFIG_DIR left to gh when HOME is set")
assert_eq(seen_gh_env.HOME, "/home/test", "HOME passed through")
os.getenv = function(name)
    if name == "GH_CONFIG_DIR" then
        return "/custom/gh"
    end
    return nil
end
ghe.token_from_gh("https://ghe.example/api/v3")
assert_eq(seen_gh_env.GH_CONFIG_DIR, "/custom/gh", "explicit GH_CONFIG_DIR wins")

-- #10: the walk neither reports macOS' Library path nor reaches the filesystem root.
os.getenv = function()
    return nil
end
local probed = {}
package.loaded.file.exists = function(path)
    table.insert(probed, path)
    return path == "/.config/gh/hosts.yml" or path == "/home/test/Library/Application Support/gh/hosts.yml"
end
ghe.token_from_gh("https://ghe.example/api/v3")
assert_eq(seen_gh_env.GH_CONFIG_DIR, nil, "root and Library locations are not used")
for _, path in ipairs(probed) do
    assert_eq(path:find("Library", 1, true), nil, "Library path not probed")
end

-- Nested invocation (gh shim re-entering mise -> this plugin) must not run gh.
os.getenv = function(name)
    if name == "MISE_GHE_IN_GH_LOOKUP" then
        return "1"
    end
    return nil
end
package.loaded.cmd = {
    exec = function()
        error("gh must not run inside a nested gh token lookup")
    end,
}
assert_eq(ghe.token_from_gh("https://ghe.example/api/v3"), nil, "recursion guard skips gh")
package.loaded.cmd = prev_cmd
package.loaded.file = prev_file
os.getenv = prev_getenv
RUNTIME = prev_runtime

-- Host-bound environment tokens (#7). gh is unavailable here, so only
-- environment variables can supply a token.
local function token_with_env(env, options, api_url)
    local saved_getenv, saved_cmd, saved_log = os.getenv, package.loaded.cmd, package.loaded.log
    local warnings = {}
    os.getenv = function(name) -- luacheck: ignore 122
        return env[name]
    end
    package.loaded.cmd = {
        exec = function()
            error("gh not installed")
        end,
    }
    package.loaded.log = {
        warn = function(msg)
            table.insert(warnings, msg)
        end,
    }
    local ok, res = pcall(ghe.token, options or {}, api_url)
    os.getenv = saved_getenv -- luacheck: ignore 122
    package.loaded.cmd, package.loaded.log = saved_cmd, saved_log
    if not ok then
        error(res, 0)
    end
    return res, warnings
end

local A_URL = "https://ghe.a.example/api/v3"
local B_URL = "https://ghe.b.example/api/v3"
local env_a = { MISE_GHE_API_URL = A_URL, MISE_GHE_TOKEN = "tok-a" }
assert_eq(token_with_env(env_a, {}, A_URL), "tok-a", "GHE token sent to configured host")
local withheld, warnings = token_with_env(env_a, {}, B_URL)
assert_eq(withheld, nil, "GHE token not sent to another api_url host")
assert_eq(#warnings, 1, "withheld token is reported")
assert_eq(warnings[1]:find("tok-a", 1, true), nil, "warning never contains the token")
assert_eq(warnings[1]:find("MISE_GHE_TOKEN_HOSTS", 1, true) ~= nil, true, "warning explains the opt-in")
-- 2.0.0 removed GHE_API_URL and MISE_GITHUB_ENTERPRISE_TOKEN.
assert_eq(
    token_with_env({ GHE_API_URL = A_URL, MISE_GITHUB_ENTERPRISE_TOKEN = "tok-e" }, {}, A_URL),
    nil,
    "GHE_API_URL and MISE_GITHUB_ENTERPRISE_TOKEN are no longer read"
)
assert_eq(
    token_with_env({ MISE_GHE_API_URL = A_URL, MISE_GITHUB_ENTERPRISE_TOKEN = "tok-e" }, {}, A_URL),
    nil,
    "MISE_GITHUB_ENTERPRISE_TOKEN is not sent even to the configured host"
)
assert_eq(
    token_with_env({ MISE_GHE_TOKEN = "tok-a" }, {}, A_URL),
    nil,
    "no configured host: GHE token is not sent to a per-tool api_url"
)
assert_eq(
    token_with_env({
        MISE_GHE_API_URL = A_URL,
        MISE_GHE_TOKEN = "tok-a",
        MISE_GHE_TOKEN_HOSTS = "ghe.c.example, ghe.b.example",
    }, {}, B_URL),
    "tok-a",
    "MISE_GHE_TOKEN_HOSTS allows another host"
)
assert_eq(
    token_with_env({ MISE_GHE_TOKEN = "tok-a", MISE_GHE_TOKEN_HOSTS = B_URL }, {}, B_URL),
    "tok-a",
    "MISE_GHE_TOKEN_HOSTS accepts URLs"
)
assert_eq(
    token_with_env(
        { MISE_GHE_API_URL = "https://api.acme.ghe.com", MISE_GHE_TOKEN = "tok" },
        {},
        "https://acme.ghe.com/api/v3"
    ),
    "tok",
    "api. host and its bare host are the same GHE host"
)
assert_eq(
    token_with_env({ MISE_GHE_API_URL = A_URL, MISE_GHE_TOKEN = "tok-a" }, {}, "https://api.ghe.a.example/api/v3"),
    nil,
    "a subdomain of the configured host is not trusted"
)
assert_eq(
    token_with_env(
        { MISE_GHE_API_URL = "https://api.notghe.example", MISE_GHE_TOKEN = "tok" },
        {},
        "https://notghe.example/api/v3"
    ),
    nil,
    "generic api. prefix does not authorize the bare host"
)
assert_eq(token_with_env(env_a, { token = "opt" }, B_URL), "opt", "explicit token option still wins")

-- Withheld variables are only reported when no source supplied a token.
do
    local saved_getenv, saved_cmd, saved_log = os.getenv, package.loaded.cmd, package.loaded.log
    local quiet = {}
    local env = { MISE_GHE_API_URL = A_URL, MISE_GHE_TOKEN = "tok-a", GITHUB_TOKEN = "gh-generic" }
    os.getenv = function(name) -- luacheck: ignore 122
        return env[name]
    end
    package.loaded.cmd = {
        exec = function()
            return "ghp_from_gh\n"
        end,
    }
    package.loaded.log = {
        warn = function(msg)
            table.insert(quiet, msg)
        end,
    }
    local tok = ghe.token({}, B_URL)
    os.getenv = saved_getenv -- luacheck: ignore 122
    package.loaded.cmd, package.loaded.log = saved_cmd, saved_log
    assert_eq(tok, "ghp_from_gh", "gh token for a per-tool api_url host")
    assert_eq(#quiet, 0, "no withheld-token warnings when gh supplied a token")
end
do
    local _, both = token_with_env({ MISE_GHE_API_URL = A_URL, MISE_GHE_TOKEN = "t", GITHUB_TOKEN = "g" }, {}, B_URL)
    assert_eq(#both, 2, "both withheld variables reported when no token was found")
end

-- Generic GitHub tokens.
local env_generic = { MISE_GHE_API_URL = A_URL, GITHUB_TOKEN = "gh-generic" }
local generic, generic_warnings = token_with_env(env_generic, {}, A_URL)
assert_eq(generic, nil, "GITHUB_TOKEN not sent to a GHE host by default")
assert_eq(#generic_warnings, 1, "withheld GITHUB_TOKEN is reported")
assert_eq(
    token_with_env({ GITHUB_TOKEN = "gh-generic" }, {}, "https://api.github.com"),
    "gh-generic",
    "GITHUB_TOKEN sent to api.github.com"
)
assert_eq(
    token_with_env(
        { MISE_GHE_API_URL = A_URL, GITHUB_TOKEN = "gh-generic", MISE_GHE_ALLOW_GITHUB_TOKEN = "1" },
        {},
        A_URL
    ),
    "gh-generic",
    "MISE_GHE_ALLOW_GITHUB_TOKEN=1 allows GITHUB_TOKEN for the GHE host"
)
assert_eq(
    token_with_env({ MISE_GHE_ALLOW_GITHUB_TOKEN = "1", GITHUB_TOKEN = "gh-generic" }, {}, B_URL),
    nil,
    "the opt-in only covers configured GHE hosts"
)
assert_eq(
    token_with_env({ GITHUB_SERVER_URL = "https://ghe.a.example", GITHUB_TOKEN = "actions" }, {}, A_URL),
    "actions",
    "GitHub Actions on GHES: GITHUB_TOKEN belongs to GITHUB_SERVER_URL"
)
assert_eq(
    token_with_env({ GITHUB_SERVER_URL = "https://github.com", GITHUB_TOKEN = "actions" }, {}, A_URL),
    nil,
    "github.com Actions token not sent to GHE"
)
assert_eq(
    token_with_env({ MISE_GHE_API_URL = A_URL, MISE_GHE_TOKEN = "tok-a", GITHUB_TOKEN = "gh" }, {}, A_URL),
    "tok-a",
    "GHE token preferred over generic"
)

-- Several instances: the same plugin installed as ghe and as ghec reads only
-- the variables of the name it was installed under.
do
    local function as_instance(name, fn)
        local saved, saved_file = RUNTIME, package.loaded.file
        RUNTIME = { osType = "linux", archType = "amd64", pluginDirPath = "/data/mise/plugins/" .. name }
        -- gh config discovery looks above the plugin directory when HOME is unset.
        package.loaded.file = {
            join_path = function(...)
                return table.concat({ ... }, "/")
            end,
            exists = function()
                return false
            end,
        }
        local ok, a, b = pcall(fn)
        RUNTIME, package.loaded.file = saved, saved_file
        if not ok then
            error(a, 0)
        end
        return a, b
    end
    local GHES = "https://github.corp.example/api/v3"
    local GHEC = "https://api.corp.ghe.com"
    local env = {
        MISE_GHE_API_URL = GHES,
        MISE_GHE_TOKEN = "tok-ghes",
        MISE_GHEC_API_URL = GHEC,
        MISE_GHEC_TOKEN = "tok-ghec",
        MISE_GHEC_VERIFY = "required",
    }
    local saved_getenv = os.getenv
    os.getenv = function(k) -- luacheck: ignore 122
        return env[k]
    end
    local ok, err = pcall(function()
        assert_eq(as_instance("ghe", ghe.instance_name), "ghe", "instance name from plugin dir")
        assert_eq(as_instance("ghec", ghe.instance_name), "ghec", "second instance name")
        assert_eq(ghe.instance_name(), "ghe", "unknown plugin dir falls back to ghe")
        assert_eq(
            as_instance("ghec", function()
                return ghe.env_name("API_URL")
            end),
            "MISE_GHEC_API_URL",
            "variable name per instance"
        )
        assert_eq(
            as_instance("ghe-cloud.eu", function()
                return ghe.env_name("TOKEN")
            end),
            "MISE_GHE_CLOUD_EU_TOKEN",
            "other characters become _"
        )
        assert_eq(
            as_instance("ghe", function()
                return ghe.api_url({})
            end),
            GHES,
            "ghe reads MISE_GHE_API_URL"
        )
        assert_eq(
            as_instance("ghec", function()
                return ghe.api_url({})
            end),
            GHEC,
            "ghec reads MISE_GHEC_API_URL"
        )
        assert_eq(
            as_instance("ghec", function()
                return ghe.verify_mode({})
            end),
            "required",
            "ghec reads MISE_GHEC_VERIFY"
        )
        assert_eq(
            as_instance("ghe", function()
                return ghe.verify_mode({})
            end),
            "auto",
            "ghe does not read MISE_GHEC_VERIFY"
        )
    end)
    os.getenv = saved_getenv -- luacheck: ignore 122
    if not ok then
        error(err, 0)
    end

    -- Tokens never cross instances, also when one instance's tool points at
    -- the other instance's host.
    local function token_as(name, api_url, tool_env)
        return as_instance(name, function()
            return token_with_env(tool_env or env, {}, api_url)
        end)
    end
    assert_eq(token_as("ghe", GHES), "tok-ghes", "ghe token for the ghe host")
    assert_eq(token_as("ghec", GHEC), "tok-ghec", "ghec token for the ghec host")
    assert_eq(token_as("ghec", "https://corp.ghe.com/api/v3"), "tok-ghec", "ghe.com web host is the same tenant")
    local crossed, crossed_warnings = token_as("ghe", GHEC)
    assert_eq(crossed, nil, "ghe token not sent to the ghec host")
    assert(crossed_warnings[1]:find("MISE_GHE_TOKEN is set but not sent to api.corp.ghe.com", 1, true))
    assert(crossed_warnings[1]:find("add it to MISE_GHE_TOKEN_HOSTS", 1, true), crossed_warnings[1])
    assert_eq(token_as("ghec", GHES), nil, "ghec token not sent to the ghe host")
    assert_eq(
        token_as("ghec", GHEC, { MISE_GHEC_API_URL = GHEC, MISE_GHE_TOKEN = "tok-ghes" }),
        nil,
        "ghec does not fall back to MISE_GHE_TOKEN"
    )
    assert_eq(
        token_as("ghec", GHEC, { MISE_GHEC_API_URL = GHEC, MISE_GHEC_ALLOW_GITHUB_TOKEN = "1", GITHUB_TOKEN = "g" }),
        "g",
        "MISE_GHEC_ALLOW_GITHUB_TOKEN is per instance"
    )
    assert_eq(
        token_as("ghec", GHEC, { MISE_GHEC_API_URL = GHEC, MISE_GHE_ALLOW_GITHUB_TOKEN = "1", GITHUB_TOKEN = "g" }),
        nil,
        "MISE_GHE_ALLOW_GITHUB_TOKEN does not apply to ghec"
    )

    -- Messages name the instance's own variables.
    local function message_as(name, fn)
        local saved = os.getenv
        os.getenv = function() -- luacheck: ignore 122
            return nil
        end
        local _, msg = pcall(as_instance, name, fn)
        os.getenv = saved -- luacheck: ignore 122
        return tostring(msg)
    end
    local m = message_as("ghec", function()
        return ghe.api_url({})
    end)
    assert(m:find("environment variable MISE_GHEC_API_URL.", 1, true), m)
    m = message_as("ghec", function()
        error(ghe.http_error_message(GHEC .. "/repos/o/r/releases", 401, {}, "", true))
    end)
    assert(m:find("or set MISE_GHEC_TOKEN (Contents: read)", 1, true), m)
    assert(not m:find("MISE_GHE_TOKEN", 1, true), "no other instance's variable: " .. m)
end

local h = ghe.headers(nil)
assert_eq(h["User-Agent"], "mise-ghe-backend", "ua")
assert_eq(h["Accept"], "application/vnd.github+json", "accept")
assert_eq(h["Authorization"], nil, "no auth")
h = ghe.headers("secret")
assert_eq(h["Authorization"], "Bearer secret", "bearer")

-- score_asset and os_arch are internal; verify their effects via pick_asset
local linux_asset = { name = "tool-linux-amd64.tar.gz", url = "https://ghe.example/x/1" }
local musl_asset = { name = "tool-linux-amd64-musl.tar.gz", url = "https://ghe.example/x/2" }
local win_asset = { name = "tool-windows-amd64.zip", url = "https://ghe.example/x/3" }
local sum_asset = { name = "tool-linux-amd64.tar.gz.sha256", url = "https://ghe.example/x/4" }
assert_eq(ghe.pick_asset({ linux_asset, musl_asset }, {}).name, "tool-linux-amd64.tar.gz", "prefer gnu over musl")
assert_eq(ghe.pick_asset({ linux_asset, win_asset }, {}).name, "tool-linux-amd64.tar.gz", "prefer native OS")
assert_eq(
    ghe.pick_asset({ linux_asset, sum_asset }, {}).name,
    "tool-linux-amd64.tar.gz",
    "prefer archive over checksum"
)

-- Platform-aware asset selection (#4, #5). pick_asset reads RUNTIME on each call.
local function names_to_assets(text)
    local list = {}
    for name in text:gmatch("%S+") do
        list[#list + 1] = { name = name }
    end
    return list
end

local function pick_on(os_type, arch_type, assets, opts)
    local saved = RUNTIME
    RUNTIME = { osType = os_type, archType = arch_type }
    local ok, res = pcall(ghe.pick_asset, assets, opts or {})
    RUNTIME = saved
    if not ok then
        error(res, 0)
    end
    return res.name
end

local RIPGREP = names_to_assets([[
ripgrep-14.1.1-aarch64-apple-darwin.tar.gz ripgrep-14.1.1-aarch64-apple-darwin.tar.gz.sha256
ripgrep-14.1.1-aarch64-unknown-linux-gnu.tar.gz ripgrep-14.1.1-aarch64-unknown-linux-gnu.tar.gz.sha256
ripgrep-14.1.1-armv7-unknown-linux-gnueabihf.tar.gz ripgrep-14.1.1-armv7-unknown-linux-musleabi.tar.gz
ripgrep-14.1.1-i686-pc-windows-msvc.zip ripgrep-14.1.1-i686-unknown-linux-gnu.tar.gz
ripgrep-14.1.1-powerpc64-unknown-linux-gnu.tar.gz ripgrep-14.1.1-s390x-unknown-linux-gnu.tar.gz
ripgrep-14.1.1-x86_64-apple-darwin.tar.gz ripgrep-14.1.1-x86_64-pc-windows-gnu.zip
ripgrep-14.1.1-x86_64-pc-windows-msvc.zip ripgrep-14.1.1-x86_64-unknown-linux-musl.tar.gz
ripgrep-14.1.1-x86_64-unknown-linux-musl.tar.gz.sha256 ripgrep_14.1.1-1_amd64.deb ripgrep_14.1.1-1_amd64.deb.sha256
]])
local GH = names_to_assets([[
gh_2.63.0_checksums.txt gh_2.63.0_linux_386.deb gh_2.63.0_linux_386.rpm gh_2.63.0_linux_386.tar.gz
gh_2.63.0_linux_amd64.deb gh_2.63.0_linux_amd64.rpm gh_2.63.0_linux_amd64.tar.gz gh_2.63.0_linux_arm64.deb
gh_2.63.0_linux_arm64.rpm gh_2.63.0_linux_arm64.tar.gz gh_2.63.0_linux_armv6.deb gh_2.63.0_linux_armv6.rpm
gh_2.63.0_linux_armv6.tar.gz gh_2.63.0_macOS_amd64.zip gh_2.63.0_macOS_arm64.zip gh_2.63.0_macOS_universal.pkg
gh_2.63.0_windows_386.msi gh_2.63.0_windows_386.zip gh_2.63.0_windows_amd64.msi gh_2.63.0_windows_amd64.zip
gh_2.63.0_windows_arm64.zip
]])
local JQ = names_to_assets([[
jq-1.7.1.tar.gz jq-1.7.1.zip jq-linux-amd64 jq-linux-arm64 jq-linux-armel jq-linux-armhf jq-linux-i386
jq-linux-mips jq-linux-mips64 jq-linux-mips64el jq-linux-mips64r6 jq-linux-mips64r6el jq-linux-mipsel
jq-linux-mipsr6 jq-linux-mipsr6el jq-linux-powerpc jq-linux-ppc64el jq-linux-riscv64 jq-linux-s390x jq-linux64
jq-macos-amd64 jq-macos-arm64 jq-osx-amd64 jq-win64.exe jq-windows-amd64.exe jq-windows-i386.exe sha256sum.txt
]])
local FZF = names_to_assets([[
fzf-0.56.3-darwin_amd64.tar.gz fzf-0.56.3-darwin_arm64.tar.gz fzf-0.56.3-freebsd_amd64.tar.gz
fzf-0.56.3-linux_amd64.tar.gz fzf-0.56.3-linux_arm64.tar.gz fzf-0.56.3-linux_armv5.tar.gz
fzf-0.56.3-linux_armv6.tar.gz fzf-0.56.3-linux_armv7.tar.gz fzf-0.56.3-linux_loong64.tar.gz
fzf-0.56.3-linux_ppc64le.tar.gz fzf-0.56.3-linux_s390x.tar.gz fzf-0.56.3-openbsd_amd64.tar.gz
fzf-0.56.3-windows_amd64.zip fzf-0.56.3-windows_arm64.zip fzf-0.56.3-windows_armv5.zip
fzf-0.56.3-windows_armv6.zip fzf-0.56.3-windows_armv7.zip fzf_0.56.3_checksums.txt
]])

-- { assets, os, arch, expected asset (or false for "no match") }
local PLATFORM_CASES = {
    { RIPGREP, "linux", "amd64", "ripgrep-14.1.1-x86_64-unknown-linux-musl.tar.gz" },
    { RIPGREP, "linux", "arm64", "ripgrep-14.1.1-aarch64-unknown-linux-gnu.tar.gz" },
    { RIPGREP, "linux", "386", "ripgrep-14.1.1-i686-unknown-linux-gnu.tar.gz" },
    { RIPGREP, "darwin", "arm64", "ripgrep-14.1.1-aarch64-apple-darwin.tar.gz" },
    { RIPGREP, "darwin", "amd64", "ripgrep-14.1.1-x86_64-apple-darwin.tar.gz" },
    { RIPGREP, "windows", "amd64", "ripgrep-14.1.1-x86_64-pc-windows-msvc.zip" },
    { RIPGREP, "windows", "arm64", "ripgrep-14.1.1-x86_64-pc-windows-msvc.zip" },
    { GH, "linux", "amd64", "gh_2.63.0_linux_amd64.tar.gz" },
    { GH, "linux", "arm64", "gh_2.63.0_linux_arm64.tar.gz" },
    { GH, "linux", "386", "gh_2.63.0_linux_386.tar.gz" },
    { GH, "darwin", "arm64", "gh_2.63.0_macOS_arm64.zip" },
    { GH, "darwin", "amd64", "gh_2.63.0_macOS_amd64.zip" },
    { GH, "windows", "amd64", "gh_2.63.0_windows_amd64.zip" },
    { GH, "windows", "arm64", "gh_2.63.0_windows_arm64.zip" },
    { JQ, "linux", "amd64", "jq-linux-amd64" },
    { JQ, "linux", "arm64", "jq-linux-arm64" },
    { JQ, "linux", "386", "jq-linux-i386" },
    { JQ, "darwin", "arm64", "jq-macos-arm64" },
    { JQ, "darwin", "amd64", "jq-macos-amd64" },
    { JQ, "windows", "amd64", "jq-win64.exe" },
    { FZF, "linux", "amd64", "fzf-0.56.3-linux_amd64.tar.gz" },
    { FZF, "linux", "arm64", "fzf-0.56.3-linux_arm64.tar.gz" },
    { FZF, "linux", "386", false },
    { FZF, "darwin", "arm64", "fzf-0.56.3-darwin_arm64.tar.gz" },
    { FZF, "darwin", "amd64", "fzf-0.56.3-darwin_amd64.tar.gz" },
    { FZF, "windows", "amd64", "fzf-0.56.3-windows_amd64.zip" },
    { FZF, "windows", "arm64", "fzf-0.56.3-windows_arm64.zip" },
}
for i, case in ipairs(PLATFORM_CASES) do
    local label = "platform case " .. i .. " (" .. case[2] .. "/" .. case[3] .. ")"
    if case[4] then
        assert_eq(pick_on(case[2], case[3], case[1]), case[4], label)
    else
        assert_err(function()
            pick_on(case[2], case[3], case[1])
        end, "No matching release asset", label)
    end
end

-- #4: "win" must not match inside "darwin".
assert_eq(ghe.name_tokens("tool-darwin-arm64.tar.gz").win, nil, "no win token in darwin")
assert_eq(pick_on("darwin", "arm64", names_to_assets("tool-darwin-arm64.tar.gz")), "tool-darwin-arm64.tar.gz", "darwin")
assert_eq(
    pick_on("darwin", "amd64", names_to_assets("tool_Darwin_x86_64.tar.gz")),
    "tool_Darwin_x86_64.tar.gz",
    "Darwin x86_64"
)
assert_eq(
    pick_on("windows", "amd64", names_to_assets("tool-darwin-amd64.tar.gz tool-win64.zip")),
    "tool-win64.zip",
    "win64 on windows"
)
for _, os_type in ipairs({ "linux", "darwin" }) do
    assert_err(function()
        pick_on(os_type, "amd64", names_to_assets("tool-x86_64-pc-windows-msvc.zip tool-win64.zip"))
    end, "No matching release asset", "windows assets rejected on " .. os_type)
end

-- #5: wrong architecture is rejected rather than installed silently.
assert_err(function()
    pick_on("linux", "amd64", names_to_assets("tool-linux-arm64.tar.gz"))
end, "tool-linux-arm64.tar.gz", "foreign arch rejected, assets listed")
assert_err(function()
    pick_on("linux", "386", names_to_assets("tool-linux-x86_64.tar.gz"))
end, "No matching release asset", "x86_64 is not 386")
assert_eq(
    pick_on("linux", "amd64", names_to_assets("tool-linux-arm64.tar.gz"), { asset_pattern = "tool-linux-arm64*" }),
    "tool-linux-arm64.tar.gz",
    "explicit asset_pattern still allows a foreign arch"
)
assert_err(function()
    pick_on("linux", "amd64", names_to_assets("tool-linux-arm64.tar.gz"), { matching = "arm64" })
end, "with matching = arm64", "matching only filters; a foreign arch is still rejected")
-- Emulation and universal binaries.
assert_eq(
    pick_on("darwin", "arm64", names_to_assets("tool-darwin-amd64.tar.gz")),
    "tool-darwin-amd64.tar.gz",
    "Rosetta fallback"
)
assert_eq(
    pick_on("darwin", "arm64", names_to_assets("tool-darwin-amd64.tar.gz tool-darwin-universal.tar.gz")),
    "tool-darwin-universal.tar.gz",
    "universal beats emulation"
)
assert_eq(pick_on("darwin", "amd64", names_to_assets("tool_darwin_all.tar.gz")), "tool_darwin_all.tar.gz", "darwin_all")
-- OS packages are never auto-selected, and a pattern selecting only packages explains why.
for _, pkg in ipairs({
    "tool-linux-amd64.deb",
    "tool-linux-amd64.rpm",
    "tool-windows-amd64.msi",
    "tool-darwin-arm64.dmg",
}) do
    local os_type = pkg:match("%-(%a+)%-")
    local arch = pkg:match("%-(%w+)%.%a+$")
    assert_err(function()
        pick_on(os_type, arch, names_to_assets(pkg))
    end, "OS packages", "package not selected: " .. pkg)
end
assert_err(function()
    pick_on("linux", "amd64", names_to_assets("tool-linux-amd64.deb"), { asset_pattern = "*.deb" })
end, "OS packages", "pattern selecting a package errors")
assert_eq(
    pick_on("linux", "amd64", names_to_assets("tool_1.0_amd64.deb tool-linux-amd64.tar.gz")),
    "tool-linux-amd64.tar.gz",
    "archive over deb"
)
-- Sidecars are never selected.
for _, sidecar in ipairs({
    "tool-linux-amd64.tar.gz.sha512",
    "tool-linux-amd64.tar.gz.intoto.jsonl",
    "tool-linux-amd64.tar.gz.pem",
    "tool-linux-amd64.sbom.json",
    "checksums.txt",
    "SHA256SUMS",
}) do
    assert_err(function()
        pick_on("linux", "amd64", { { name = sidecar } })
    end, "No matching release asset", "sidecar skipped: " .. sidecar)
end
-- "test" penalises the token, not substrings such as "latest".
assert_eq(
    pick_on("linux", "amd64", names_to_assets("tool-tests-linux-amd64.tar.gz tool-latest-linux-amd64.tar.gz")),
    "tool-latest-linux-amd64.tar.gz",
    "latest is not penalised"
)
assert_eq(pick_on("linux", "amd64", names_to_assets("tool")), "tool", "sole unlabelled asset")
assert_err(function()
    pick_on("linux", "amd64", names_to_assets("tool other"))
end, "No matching release asset", "two unlabelled assets are ambiguous")
assert_eq(
    pick_on("linux", "amd64", names_to_assets("tool tool-linux-amd64.tar.gz")),
    "tool-linux-amd64.tar.gz",
    "labelled asset beats unlabelled"
)
assert_eq(
    pick_on("linux", "amd64", names_to_assets("tool tool-windows-amd64.zip")),
    "tool",
    "unlabelled fallback when every other asset is foreign"
)
assert_eq(
    pick_on("linux", "amd64", names_to_assets("alpha beta"), { asset_pattern = "alpha" }),
    "alpha",
    "pattern selects one unlabelled asset"
)
assert_eq(
    pick_on("linux", "amd64", names_to_assets("tool-linux-amd64 tool-linux-amd64.tar.gz")),
    "tool-linux-amd64.tar.gz",
    "archive outranks raw binary"
)

-- asset_pattern is a whole-name glob, as in mise's github backend.
assert_eq(ghe.glob_pattern("gh_*_linux_amd64.tar.gz"), "^gh_.*_linux_amd64%.tar%.gz$", "glob to Lua pattern")
assert_eq(("a+b(1)%[x]"):match(ghe.glob_pattern("a+b(1)%[x]")), "a+b(1)%[x]", "glob escapes Lua magic")
assert_eq(("tool-1"):match(ghe.glob_pattern("tool-?")), "tool-1", "? matches one character")
assert_eq(("tool-12"):match(ghe.glob_pattern("tool-?")), nil, "? matches only one character")
assert_eq(
    pick_on("linux", "amd64", GH, { asset_pattern = "gh_*_macOS_arm64.zip" }),
    "gh_2.63.0_macOS_arm64.zip",
    "glob names an asset for another platform"
)
assert_err(function()
    pick_on("linux", "amd64", GH, { asset_pattern = "linux_amd64" })
end, "with asset_pattern = linux_amd64", "a glob must match the whole name, not a substring")
assert_err(function()
    pick_on("linux", "amd64", GH, { asset_pattern = "linux_amd64" })
end, "or use matching for a substring", "1.x substring patterns get a migration hint")
assert_err(function()
    pick_on("linux", "amd64", GH, { asset_pattern = "GH_*_LINUX_AMD64.TAR.GZ" })
end, "No matching release asset", "glob is case-sensitive, like the github backend")
assert_eq(
    pick_on("linux", "amd64", names_to_assets("tool-linux.tar.gz tool-linux.tar.gz.sha256 tool-linux-debug.tar.gz"), {
        asset_pattern = "tool-linux*",
    }),
    "tool-linux.tar.gz",
    "shortest matching name wins and sidecars are skipped"
)
assert_eq(
    pick_on("linux", "amd64", GH, { asset_pattern = "gh_*_linux_amd64.tar.gz", matching = "arm64" }),
    "gh_2.63.0_linux_amd64.tar.gz",
    "asset_pattern wins over matching"
)
assert_eq(
    pick_on("linux", "amd64", GH, { matching = "LINUX" }),
    "gh_2.63.0_linux_amd64.tar.gz",
    "matching filters case-insensitively, then picks the platform"
)

-- Templates in asset_pattern.
local function expand_on(os_type, arch_type, text, version)
    local saved = RUNTIME
    RUNTIME = { osType = os_type, archType = arch_type }
    local ok, res = pcall(ghe.expand_template, text, version)
    RUNTIME = saved
    if not ok then
        error(res, 0)
    end
    return res
end
assert_eq(expand_on("linux", "amd64", "t_{{ version }}_{{ os() }}_{{ arch() }}", "1.2.3"), "t_1.2.3_linux_x64", "plain")
assert_eq(expand_on("darwin", "arm64", "{{os()}}-{{arch()}}"), "macos-arm64", "mise names, no spaces")
assert_eq(
    expand_on("darwin", "arm64", '{{ os(macos="darwin") }}_{{ arch(x64="x86_64", arm64="aarch64") }}'),
    "darwin_aarch64",
    "keyword arguments rename values"
)
assert_eq(expand_on("linux", "amd64", "{{ arch(arm64='aarch64') }}"), "x64", "single quotes; unmatched key ignored")
assert_err(function()
    expand_on("linux", "amd64", "{{ libc() }}")
end, "Unsupported template", "unknown template")
assert_eq(
    pick_on("linux", "amd64", GH, { asset_pattern = "gh_*_{{ os() }}_{{ arch(x64='amd64') }}.tar.gz" }),
    "gh_2.63.0_linux_amd64.tar.gz",
    "templates are expanded in pick_asset"
)
do
    local saved = RUNTIME
    RUNTIME = { osType = "linux", archType = "amd64" }
    assert_eq(
        ghe.pick_asset(GH, { asset_pattern = "gh_{{ version }}_linux_386.tar.gz" }, "2.63.0").name,
        "gh_2.63.0_linux_386.tar.gz",
        "{{ version }} in asset_pattern"
    )
    RUNTIME = saved
end

-- Asset formats and installation (#6).
assert_eq(ghe.asset_format("a.tgz").ext, ".tar.gz", "tgz canonical")
assert_eq(ghe.asset_format("a.TXZ").ext, ".tar.xz", "txz canonical")
assert_eq(ghe.asset_format("a.tbz2").ext, ".tar.bz2", "tbz2 canonical")
assert_eq(ghe.asset_format("a.tar.gz").kind, "archiver", "tar.gz via archiver")
assert_eq(ghe.asset_format("a.tar").kind, "unsupported", "plain tar is unsupported")
assert_eq(ghe.asset_format("a.tar.zst").kind, "unsupported", "tar.zst is unsupported")
assert_eq(ghe.asset_format("a.tzst").kind, "unsupported", "tzst is unsupported")
assert_eq(ghe.asset_format("tool-linux-x64.gz").tool, "gzip", "single gz")
assert_eq(ghe.asset_format("tool.xz").tool, "xz", "single xz")
assert_eq(ghe.asset_format("tool.bz2").tool, "bzip2", "single bz2")
assert_eq(ghe.asset_format("tool.zst").tool, "zstd", "single zst")
assert_eq(ghe.asset_format("tool.7z").kind, "unsupported", "7z")
assert_eq(ghe.asset_format("tool-linux-amd64"), nil, "raw binary")
assert_eq(ghe.asset_format(".gz"), nil, "bare suffix is not a format")

-- install_asset with stubbed mise modules and an in-memory filesystem.
-- `fs` maps paths to { dir = true } or { mode = "644", head = "<first bytes>" }.
-- archiver.decompress writes `archive_layout` (relative path -> entry) below
-- the destination. Every call is recorded in order.
local function with_install_stubs(os_type, fn, archive_layout)
    local calls = {}
    local fs = {}
    local saved = {
        runtime = RUNTIME,
        file = package.loaded.file,
        archiver = package.loaded.archiver,
        cmd = package.loaded.cmd,
        io_open = io.open,
    }
    local function parent(path)
        return path:match("^(.*)/[^/]+$")
    end
    local function put(path, entry)
        local up = parent(path)
        while up and up ~= "" and not fs[up] do
            fs[up] = { dir = true }
            up = parent(up)
        end
        fs[path] = entry
    end
    RUNTIME = { osType = os_type, archType = "amd64" }
    package.loaded.file = {
        join_path = function(...)
            return table.concat({ ... }, "/")
        end,
        exists = function(path)
            return fs[path] ~= nil
        end,
        stat = function(path)
            local e = fs[path]
            if not e then
                return nil
            end
            return { is_dir = e.dir == true, is_file = not e.dir, is_symlink = false, mode = e.mode }
        end,
        list = function(where)
            local out = {}
            for path in pairs(fs) do
                if parent(path) == where then
                    table.insert(out, path)
                end
            end
            table.sort(out)
            return out
        end,
        move = function(from, to)
            table.insert(calls, "move " .. from .. " -> " .. to)
            local moving = {}
            for path, e in pairs(fs) do
                if path == from or path:sub(1, #from + 1) == from .. "/" then
                    moving[path] = e
                end
            end
            for path in pairs(moving) do
                fs[path] = nil
            end
            for path, e in pairs(moving) do
                put(to .. path:sub(#from + 1), e)
            end
        end,
        remove = function(path)
            table.insert(calls, "remove " .. path)
            fs[path] = nil
        end,
    }
    package.loaded.archiver = {
        decompress = function(archive, dest, opts)
            local strip = opts and opts.strip_components
            table.insert(calls, "decompress " .. archive .. " -> " .. dest .. (strip and (" strip=" .. strip) or ""))
            fs[dest] = { dir = true }
            for rel, e in pairs(archive_layout or {}) do
                if strip == 1 then
                    rel = rel:match("^[^/]+/(.+)$") or rel
                end
                put(dest .. "/" .. rel, e)
            end
        end,
    }
    package.loaded.cmd = {
        exec = function(command, opts)
            if command:find("ghe", 1, true) or command:find("/dl/", 1, true) then
                error("paths must be passed via env, not interpolated: " .. command)
            end
            table.insert(calls, "exec " .. command)
            local target = opts and opts.env and opts.env.MISE_GHE_BIN
            if target and fs[target] then
                fs[target].mode = "755"
            end
            return ""
        end,
    }
    -- looks_executable reads the first bytes of a file.
    io.open = function(path, mode) -- luacheck: ignore 122
        local e = fs[path]
        if e and not e.dir then
            return {
                read = function()
                    return e.head or ""
                end,
                close = function() end,
            }
        end
        return saved.io_open(path, mode)
    end
    for path, e in pairs({ ["/inst"] = { dir = true } }) do
        fs[path] = e
    end
    local ok, err = pcall(fn, fs)
    RUNTIME = saved.runtime
    package.loaded.file = saved.file
    package.loaded.archiver = saved.archiver
    package.loaded.cmd = saved.cmd
    io.open = saved.io_open -- luacheck: ignore 122
    if not ok then
        error(err, 0)
    end
    return calls, fs
end

-- Sorted list of the paths below /inst, for compact layout assertions.
local function inst_tree(fs)
    local out = {}
    for path, e in pairs(fs) do
        if path:sub(1, 6) == "/inst/" then
            table.insert(out, path:sub(7) .. (e.dir and "/" or "") .. (e.mode and ("@" .. e.mode) or ""))
        end
    end
    table.sort(out)
    return table.concat(out, " ")
end

local ELF = "\127ELF"
local _, calls, fs

-- Aliases such as .tgz are renamed to the suffix mise's archiver knows.
calls = with_install_stubs("linux", function()
    ghe.install_asset("/dl/tool-linux-amd64.tgz", "/inst", {}, "tool")
end)
assert_eq(calls[1], "move /dl/tool-linux-amd64.tgz -> /dl/mise-ghe-asset.tar.gz", "tgz renamed for archiver")
assert_eq(calls[2], "decompress /dl/mise-ghe-asset.tar.gz -> /inst/.mise-ghe-extract", "extracted into staging")
calls = with_install_stubs("linux", function()
    ghe.install_asset("/dl/TOOL.TAR.GZ", "/inst", {}, "tool")
end)
assert_eq(calls[2], "decompress /dl/mise-ghe-asset.tar.gz -> /inst/.mise-ghe-extract", "upper-case suffix normalized")
calls = with_install_stubs("linux", function()
    ghe.install_asset("/dl/tool.tar.gz", "/inst", {}, "tool")
end)
assert_eq(calls[1], "move /dl/tool.tar.gz -> /dl/mise-ghe-asset.tar.gz", "tar.gz uses a fixed local name")

-- One top-level directory and nothing else: it is removed (ripgrep, gh).
_, fs = with_install_stubs("linux", function()
    ghe.install_asset("/dl/rg.tar.gz", "/inst", {}, "ripgrep")
end, {
    ["rg-14/rg"] = { mode = "755", head = ELF },
    ["rg-14/doc/rg.1"] = { mode = "644" },
    ["rg-14/README.md"] = { mode = "644" },
})
assert_eq(inst_tree(fs), "README.md@644 doc/ doc/rg.1@644 rg@755", "single top-level directory stripped")
assert_eq(fs["/inst/.mise-ghe-extract"], nil, "staging directory removed")

-- Files at the root (goreleaser default, fzf): installed as they are.
_, fs = with_install_stubs("linux", function()
    ghe.install_asset("/dl/fzf.tar.gz", "/inst", {}, "fzf")
end, { ["fzf"] = { mode = "755", head = ELF } })
assert_eq(inst_tree(fs), "fzf@755", "root file kept")

-- Several top-level entries: nothing is flattened (completions/ stays a directory).
_, fs = with_install_stubs("linux", function()
    ghe.install_asset("/dl/goreleaser.tar.gz", "/inst", {}, "goreleaser")
end, {
    ["goreleaser"] = { mode = "755", head = ELF },
    ["README.md"] = { mode = "644" },
    ["completions/goreleaser.bash"] = { mode = "644" },
    ["manpages/goreleaser.1.gz"] = { mode = "644" },
})
assert_eq(
    inst_tree(fs),
    "README.md@644 completions/ completions/goreleaser.bash@644 goreleaser@755 manpages/ manpages/goreleaser.1.gz@644",
    "several top-level entries kept as they are"
)

-- A single top-level directory named like a file inside it.
_, fs = with_install_stubs("linux", function()
    ghe.install_asset("/dl/tool.tar.gz", "/inst", {}, "tool")
end, { ["tool/tool"] = { mode = "755", head = ELF } })
assert_eq(inst_tree(fs), "tool@755", "top directory and its file share a name")

-- strip_components overrides the detection.
_, fs = with_install_stubs("linux", function()
    ghe.install_asset("/dl/tool.tar.gz", "/inst", { strip_components = "0" }, "tool")
end, { ["tool-1.0/tool"] = { mode = "755", head = ELF } })
assert_eq(inst_tree(fs), "tool-1.0/ tool-1.0/tool@755", "strip_components = 0 keeps the directory")
calls = with_install_stubs("linux", function()
    ghe.install_asset("/dl/tool.tar.gz", "/inst", { strip_components = "1" }, "tool")
end, { ["tool-1.0/tool"] = { mode = "755", head = ELF } })
assert_eq(calls[2], "decompress /dl/mise-ghe-asset.tar.gz -> /inst strip=1", "strip_components = 1 uses the archiver")
assert_err(function()
    with_install_stubs("linux", function()
        ghe.install_asset("/dl/tool.tar.gz", "/inst", { strip_components = "2" }, "tool")
    end)
end, "strip_components must be 0 or 1", "strip_components validated")

-- Programs that lost their execute bit (zip from Windows) get it back; data files do not.
_, fs = with_install_stubs("linux", function()
    ghe.install_asset("/dl/tool.zip", "/inst", {}, "tool")
end, {
    ["tool"] = { mode = "644", head = ELF },
    ["tool.sh"] = { mode = "644", head = "#!/b" },
    ["bin/helper"] = { mode = "644", head = "\207\250\237\254" },
    ["lib.jar"] = { mode = "644", head = "PK\3\4" },
    ["Main.class"] = { mode = "644", head = "\202\254\186\190" },
})
assert_eq(
    inst_tree(fs),
    "Main.class@644 bin/ bin/helper@755 lib.jar@644 tool.sh@755 tool@755",
    "execute bit restored for programs only"
)
calls = with_install_stubs("windows", function()
    ghe.install_asset("/dl/tool.zip", "/inst", {}, "tool")
end, { ["tool.exe"] = { head = "MZ" } })
for _, c in ipairs(calls) do
    assert_eq(c:find("chmod", 1, true), nil, "no chmod on windows")
end

-- A Windows-only archive on Linux is installed with a warning.
do
    local saved_log = package.loaded.log
    local warned = {}
    package.loaded.log = {
        warn = function(msg)
            table.insert(warned, msg)
        end,
    }
    with_install_stubs("linux", function()
        ghe.install_asset("/dl/mise-ghe-asset.zip", "/inst", {}, "deploy-cli", "deploy.zip")
    end, { ["deploy.exe"] = { mode = "555", head = "MZ" }, ["app/deploy.jar"] = { mode = "644" } })
    package.loaded.log = saved_log
    assert_eq(#warned, 1, "windows-only archive warns")
    assert(warned[1]:find("deploy.zip contains only Windows programs (deploy.exe)", 1, true), warned[1])
end

-- rename_exe renames the main executable of an archive, like mise's github backend.
_, fs = with_install_stubs("linux", function()
    ghe.install_asset("/dl/oxc.tar.gz", "/inst", { rename_exe = "oxlint" }, "oxc")
end, { ["oxlint-x86_64-unknown-linux-gnu"] = { mode = "755", head = ELF }, ["LICENSE"] = { mode = "644" } })
assert_eq(inst_tree(fs), "LICENSE@644 oxlint@755", "rename_exe renames the only executable")
_, fs = with_install_stubs("linux", function()
    ghe.install_asset("/dl/t.tar.gz", "/inst", { rename_exe = "t" }, "tool")
end, {
    ["helper"] = { mode = "755", head = ELF },
    ["tool-linux"] = { mode = "755", head = ELF },
    ["bin/tool"] = { mode = "755", head = ELF },
})
assert_eq(inst_tree(fs), "bin/ bin/t@755 helper@755 tool-linux@755", "exact repo name preferred")
_, fs = with_install_stubs("linux", function()
    ghe.install_asset("/dl/t.tar.gz", "/inst", { rename_exe = "t" }, "tool")
end, { ["helper"] = { mode = "755", head = ELF }, ["my-tool-cli"] = { mode = "755", head = ELF } })
assert_eq(inst_tree(fs), "helper@755 t@755", "name containing the repo preferred over the first")
_, fs = with_install_stubs("windows", function()
    ghe.install_asset("/dl/t.zip", "/inst", { rename_exe = "jq" }, "jq")
end, { ["jq-windows-amd64.exe"] = { head = "MZ" } })
assert_eq(inst_tree(fs), "jq.exe", "windows keeps the executable extension")
assert_err(function()
    with_install_stubs("linux", function()
        ghe.install_asset("/dl/t.tar.gz", "/inst", { rename_exe = "x" }, "tool")
    end, { ["README"] = { mode = "644" } })
end, "contains no executable", "rename_exe without an executable")
assert_err(function()
    with_install_stubs("linux", function()
        ghe.install_asset("/dl/t.tar.gz", "/inst", { rename_exe = "b" }, "a")
    end, { ["a"] = { mode = "755", head = ELF }, ["b"] = { mode = "644" } })
end, "b already exists", "rename_exe does not overwrite")

assert_err(function()
    with_install_stubs("linux", function()
        ghe.install_asset("/dl/tool.tar", "/inst", {}, "tool")
    end)
end, "Unsupported asset format .tar:", "plain tar is not installed")
assert_err(function()
    with_install_stubs("linux", function()
        ghe.install_asset("/dl/tool.tar.zst", "/inst", {}, "tool")
    end)
end, "Unsupported asset format .tar.zst", "tar.zst is not installed")
assert_err(function()
    with_install_stubs("linux", function()
        ghe.install_asset("/dl/tool.tzst", "/inst", {}, "tool")
    end)
end, "Unsupported asset format .tzst", "tzst is not installed")

calls = with_install_stubs("linux", function()
    ghe.install_asset("/dl/tool-linux-x64.gz", "/inst", { bin = "tree-sitter" }, "tool")
end)
assert_eq(calls[1], 'exec gzip -dc "$MISE_GHE_SOURCE" > "$MISE_GHE_DEST"', "gz decompressed, not moved")
assert_eq(calls[2], 'exec chmod +x "$MISE_GHE_BIN"', "decompressed binary made executable")
assert_eq(#calls, 2, "no move of the compressed file")

calls = with_install_stubs("linux", function()
    ghe.install_asset("/dl/tool-linux-amd64", "/inst", {}, "tool")
end)
assert_eq(calls[1], "move /dl/tool-linux-amd64 -> /inst/tool", "raw binary moved")
calls = with_install_stubs("linux", function()
    ghe.install_asset("/dl/tool-linux-amd64", "/inst", { rename_exe = "t" }, "tool")
end)
assert_eq(calls[1], "move /dl/tool-linux-amd64 -> /inst/t", "rename_exe names a single file like bin")

assert_err(function()
    with_install_stubs("windows", function()
        ghe.install_asset("/dl/tool-windows-x64.gz", "/inst", {}, "tool")
    end)
end, "not supported on Windows", "single gz on windows")
assert_err(function()
    with_install_stubs("linux", function()
        ghe.install_asset("/dl/tool.7z", "/inst", {}, "tool")
    end)
end, "Unsupported asset format .7z", "7z rejected")

local releases = {
    {
        tag_name = "v1.2.3",
        draft = false,
        assets = {
            { name = "tool-linux-amd64.tar.gz", url = "https://ghe.example/api/v3/repos/org/tool/releases/assets/1" },
            { name = "tool-windows-amd64.zip", url = "https://ghe.example/api/v3/repos/org/tool/releases/assets/2" },
        },
    },
    {
        tag_name = "v1.0.0",
        draft = false,
        assets = {
            { name = "tool-linux-amd64.tar.gz", url = "https://ghe.example/api/v3/repos/org/tool/releases/assets/3" },
        },
    },
    {
        tag_name = "v9.9.9",
        draft = true,
        assets = {
            { name = "tool-linux-amd64.tar.gz", url = "https://ghe.example/api/v3/repos/org/tool/releases/assets/4" },
        },
    },
}

local versions = ghe.versions_from_releases(releases)
assert_eq(versions[1], "1.0.0", "oldest first")
assert_eq(versions[2], "1.2.3", "newest last")
assert_eq(#versions, 2, "skip draft")

local rel = ghe.find_release(releases, "1.2.3")
assert_eq(rel.tag_name, "v1.2.3", "find stripped")
rel = ghe.find_release(releases, "v1.0.0")
assert_eq(rel.tag_name, "v1.0.0", "find v-prefix")
assert_err(function()
    ghe.find_release(releases, "9.9.9")
end, "Unknown version", "draft not found")
assert_err(function()
    ghe.find_release(releases, "0.0.1")
end, "Unknown version", "missing version")

do
    -- Newest-first, as the API returns them: a 1.x backport published after 2.0.0.
    local list = {
        { tag_name = "v1.9.1", draft = false },
        { tag_name = "v2.1.0-rc.1", draft = false, prerelease = true },
        { tag_name = "v2.0.0", draft = false },
        { tag_name = "v1.9.0", draft = false },
    }
    local v = ghe.versions_from_releases(list)
    assert_eq(table.concat(v, ","), "1.9.0,2.0.0,1.9.1", "prerelease skipped by default")
    v = ghe.versions_from_releases(list, true)
    assert_eq(table.concat(v, ","), "1.9.0,2.0.0,2.1.0-rc.1,1.9.1", "prerelease included on request")
    v = ghe.versions_from_releases(list, false, "v2.0.0")
    assert_eq(table.concat(v, ","), "1.9.0,1.9.1,2.0.0", "GitHub latest release is last")
    v = ghe.versions_from_releases(list, false, "v7.0.0")
    assert_eq(v[#v], "1.9.1", "unknown latest tag is ignored")
    -- Prereleases stay installable by exact version.
    assert_eq(ghe.find_release(list, "2.1.0-rc.1").tag_name, "v2.1.0-rc.1", "find prerelease")

    assert_eq(ghe.include_prereleases({ prerelease = true }), true, "prerelease option bool")
    assert_eq(ghe.include_prereleases({ prerelease = "true" }), true, "prerelease option string")
    assert_eq(ghe.include_prereleases({ prerelease = "false" }), false, "prerelease option false")
    assert_eq(ghe.include_prereleases({}), false, "prerelease default")
end

do
    local saved_http = package.loaded.http
    local saved_json = package.loaded.json
    local requested = {}
    local responses = {}
    package.loaded.json = {
        decode = function(body)
            return responses.decoded[body]
        end,
    }
    package.loaded.http = {
        get = function(req)
            table.insert(requested, req.url)
            local r = responses[req.url]
            if r then
                return { status_code = 200, body = r, headers = {} }
            end
            return { status_code = 404, body = "nf", headers = {} }
        end,
    }
    local api = "https://ghe.example/api/v3"
    local tag_rel = { tag_name = "v3.0.0", draft = false, assets = {} }
    responses.decoded = {
        tagrel = tag_rel,
        latest = { tag_name = "v2.0.0" },
        list = { { tag_name = "only-by-name", name = "4.0.0", draft = false, assets = {} } },
    }
    responses[api .. "/repos/org/tool/releases/tags/v3.0.0"] = "tagrel"
    responses[api .. "/repos/org/tool/releases/latest"] = "latest"
    responses[api .. "/repos/org/tool/releases?per_page=100&page=1"] = "list"

    local got = ghe.get_release(api, "org", "tool", "3.0.0", nil)
    assert_eq(got, tag_rel, "get_release via tags endpoint")
    assert_eq(#requested, 2, "tries the version, then v-prefixed tag, no listing")
    assert_eq(requested[2], api .. "/repos/org/tool/releases/tags/v3.0.0", "v-prefixed tag url")

    requested = {}
    got = ghe.get_release(api, "org", "tool", "4.0.0", nil)
    assert_eq(got.name, "4.0.0", "get_release falls back to the release list")
    assert_eq(requested[#requested], api .. "/repos/org/tool/releases?per_page=100&page=1", "list fallback url")

    assert_eq(ghe.latest_release_tag(api, "org", "tool", nil), "v2.0.0", "latest tag")
    assert_eq(ghe.latest_release_tag(api, "org", "other", nil), nil, "no latest release is nil")

    package.loaded.http = saved_http
    package.loaded.json = saved_json
end

-- A 404 listing releases explains whether the owner exists and suggests
-- repositories with the same name (a repository looked up under the wrong owner).
do
    local saved_http, saved_json = package.loaded.http, package.loaded.json
    local api = "https://ghe.example/api/v3"
    local bodies = {
        [api .. "/users/data-team"] = { login = "data-team" },
        [api .. "/search/repositories?q=deploy-cli+in:name&per_page=20"] = {
            items = {
                { name = "deploy-cli", full_name = "platform-team/deploy-cli" },
                { name = "deploy-cli-extras", full_name = "other/deploy-cli-extras" },
            },
        },
    }
    local requested = {}
    package.loaded.json = {
        decode = function(body)
            return bodies[body]
        end,
    }
    package.loaded.http = {
        get = function(req)
            table.insert(requested, req.url)
            if bodies[req.url] then
                return { status_code = 200, body = req.url, headers = {} }
            end
            return { status_code = 404, body = "", headers = {} }
        end,
    }
    local _, ok, err
    ok, err = pcall(ghe.list_releases, api, "data-team", "deploy-cli", "tok")
    assert_eq(ok, false, "missing repository fails")
    assert(err:find("Repository data-team/deploy-cli not found", 1, true), err)
    assert(err:find("'data-team' exists on ghe.example, but it has no repository named 'deploy-cli'", 1, true), err)
    assert(err:find("Did you mean platform-team/deploy-cli?", 1, true), err)
    assert(not err:find("deploy-cli-extras", 1, true), "only exact name matches are suggested")
    assert(err:find("gh auth status --hostname ghe.example", 1, true), "token hint kept: " .. err)

    _, err = pcall(ghe.list_releases, api, "nobody", "deploy-cli", nil)
    assert(err:find("No user or organization named 'nobody' exists on ghe.example.", 1, true), err)

    -- No suggestion when search finds nothing; the search failing is not fatal.
    bodies[api .. "/search/repositories?q=deploy-cli+in:name&per_page=20"] = nil
    _, err = pcall(ghe.list_releases, api, "data-team", "deploy-cli", "tok")
    assert(not err:find("Did you mean", 1, true), err)

    -- An api_url without /api/v3 makes every request 404: keep the API path hint only.
    requested = {}
    _, err = pcall(ghe.list_releases, "https://ghe.example", "data-team", "deploy-cli", "tok")
    assert(err:find("did you mean https://ghe.example/api/v3?", 1, true), err)
    assert_eq(#requested, 1, "no owner lookup when api_url is not the API root")

    package.loaded.http, package.loaded.json = saved_http, saved_json
end

do
    local saved_http, saved_file = package.loaded.http, package.loaded.file
    package.loaded.http = {
        download_file = function()
            error("a refused download must not be fetched")
        end,
    }
    package.loaded.file = {}
    local ok, err = pcall(ghe.download_asset, {
        name = "t.tar.gz",
        url = "https://objects.example:8443/t.tar.gz",
    }, "/dl/t.tar.gz", nil, "https://ghe.example/api/v3")
    assert_eq(ok, false, "foreign download host refused")
    assert(err:find("Download URL host objects.example:8443 does not match the api_url host ghe.example", 1, true), err)
    package.loaded.http, package.loaded.file = saved_http, saved_file
end

local asset = ghe.pick_asset(releases[1].assets, {})
assert_eq(asset.name, "tool-linux-amd64.tar.gz", "pick linux")
asset = ghe.pick_asset(releases[1].assets, { asset_pattern = "*windows*" })
assert_eq(asset.name, "tool-windows-amd64.zip", "pattern")
assert_err(function()
    ghe.pick_asset(releases[1].assets, { matching = "nope" })
end, "Available assets", "no match lists names")
assert_err(function()
    ghe.pick_asset({ { name = "tool-linux-amd64.tar.gz.sha256" } }, {})
end, "Available assets", "skip checksum")
assert_err(function()
    ghe.pick_asset({ { name = "tool-windows-amd64.zip" } }, {})
end, "Available assets", "skip foreign os")

assert_eq(ghe.bin_name({ bin = "custom" }, "repo"), "custom", "bin")
assert_eq(ghe.bin_name({ rename_exe = "renamed" }, "repo"), "renamed", "rename")
assert_eq(ghe.bin_name({}, "repo"), "repo", "default repo")
assert_eq(ghe.bin_name({ bin = "../evil" }, "repo"), "evil", "bin basename")
assert_err(function()
    ghe.bin_name({ bin = ".." }, "repo")
end, "Invalid binary name", "reject .. bin")

-- Windows needs an executable extension (#9).
local function bin_name_on(os_type, ...)
    local saved = RUNTIME
    RUNTIME = { osType = os_type, archType = "amd64" }
    local ok, res = pcall(ghe.bin_name, ...)
    RUNTIME = saved
    if not ok then
        error(res, 0)
    end
    return res
end
assert_eq(bin_name_on("windows", {}, "jq", "jq-windows-amd64.exe"), "jq.exe", "windows adds .exe")
assert_eq(bin_name_on("windows", {}, "jq"), "jq.exe", "windows defaults to .exe")
assert_eq(bin_name_on("windows", { bin = "jq.exe" }, "repo", "jq.exe"), "jq.exe", "no double .exe")
assert_eq(bin_name_on("windows", { bin = "JQ.EXE" }, "repo"), "JQ.EXE", "existing extension in any case")
assert_eq(bin_name_on("windows", { bin = "tool" }, "repo", "tool-windows.cmd"), "tool.cmd", "keeps .cmd runnable")
assert_eq(bin_name_on("linux", {}, "jq", "jq-linux-amd64"), "jq", "no extension on linux")
assert_eq(bin_name_on("darwin", {}, "jq", "jq.exe"), "jq", "no extension on macOS")
calls = with_install_stubs("windows", function()
    ghe.install_asset("/dl/jq-windows-amd64.exe", "/inst", {}, "jq")
end)
assert_eq(calls[1], "move /dl/jq-windows-amd64.exe -> /inst/jq.exe", "windows raw .exe keeps its extension")
assert_eq(#calls, 1, "no chmod on windows")

if not os.getenv("MISE_GHE_API_URL") then
    assert_err(function()
        ghe.api_url({})
    end, "MISE_GHE_API_URL", "missing api_url")
end

do
    -- host and port parsing
    assert_eq(ghe.host_from_api_url("https://[::1]:8443/api/v3"), "[::1]", "IPv6 host")
    assert_eq(ghe.host_from_api_url("https://GHE.Example:8443/api/v3"), "ghe.example", "host without port")
    assert_eq(
        ghe.same_http_host("https://ghe.example:8443/api/v3/x", "https://ghe.example/api/v3"),
        false,
        "different port is a different host"
    )
    assert_eq(
        ghe.same_http_host("https://ghe.example:443/x", "https://ghe.example/api/v3"),
        true,
        "explicit default port"
    )
    assert_eq(ghe.same_http_host("https://[::1]:8443/x", "https://[::1]:8443/api/v3"), true, "IPv6 same host and port")
    assert_eq(ghe.same_http_host(nil, "https://ghe.example/api/v3"), false, "nil url is not the same host")

    -- api_url rejects userinfo only in the authority
    local saved_getenv = os.getenv
    os.getenv = function()
        return nil
    end
    assert_eq(
        ghe.api_url({ api_url = "https://ghe.example/api/v3/@scope" }),
        "https://ghe.example/api/v3/@scope",
        "@ in path allowed"
    )
    assert_err(function()
        ghe.api_url({ api_url = "https://u:p@ghe.example/api/v3" })
    end, "userinfo", "@ in authority rejected")
    assert_err(function()
        ghe.api_url({ api_url = "HTTPS://u:p@ghe.example/api/v3" })
    end, "userinfo", "uppercase scheme still rejects userinfo")
    os.getenv = saved_getenv

    -- distinct HTTP error messages
    local url = "https://ghe.example/api/v3/repos/o/r/releases?per_page=100&page=1"
    local limited = { ["x-ratelimit-remaining"] = "0", ["x-ratelimit-reset"] = "0" }
    local m = ghe.http_error_message(url, 403, limited, "", false)
    assert(m:find("rate limit exceeded", 1, true), "rate limit 403: " .. m)
    assert(m:find("1970-01-01 00:00:00 UTC", 1, true), "rate limit reset time: " .. m)
    assert(m:find("much lower limit", 1, true), "anonymous rate limit hint: " .. m)
    m = ghe.http_error_message(url, 429, {}, "", true)
    assert(m:find("rate limit exceeded", 1, true) and not m:find("much lower", 1, true), "429: " .. m)
    m = ghe.http_error_message(url, 401, {}, "", true)
    assert(m:find("authentication failed", 1, true), "401: " .. m)
    m = ghe.http_error_message(url, 403, { ["x-ratelimit-remaining"] = "4999" }, "Resource not accessible", true)
    assert(m:find("lacks access", 1, true) and m:find("Resource not accessible", 1, true), "403: " .. m)
    assert(not m:find("rate limit", 1, true), "403 with quota left is not rate limiting")
    m = ghe.http_error_message(url, 404, {}, "", false)
    assert(m:find("No token was sent", 1, true), "404 anonymous: " .. m)
    assert(m:find("gh auth login --hostname ghe.example", 1, true), "404 login hint: " .. m)
    m = ghe.http_error_message(url, 404, {}, "", true)
    assert(m:find("gh auth status --hostname ghe.example", 1, true), "404 private repo hint: " .. m)
    assert(not m:find("did you mean", 1, true), "404 with /api/v3 has no api path hint")
    m = ghe.http_error_message("https://ghe.example/repos/o/r/releases?page=1", 404, {}, "", true)
    assert(m:find("did you mean https://ghe.example/api/v3?", 1, true), "404 missing /api/v3: " .. m)
    m = ghe.http_error_message("https://api.github.com/repos/o/r/releases", 404, {}, "", true)
    assert(not m:find("did you mean", 1, true), "api.github.com needs no /api/v3")
    m = ghe.http_error_message("https://github.com/repos/o/r/releases", 404, {}, "", true)
    assert(m:find("did you mean https://api.github.com?", 1, true), "github.com API host: " .. m)
    assert(not m:find("/api/v3", 1, true), "github.com is not served at /api/v3")
    m = ghe.http_error_message("https://company.ghe.com/repos/o/r/releases", 404, {}, "", true)
    assert(m:find("did you mean https://api.company.ghe.com?", 1, true), "ghe.com API host: " .. m)
    m = ghe.http_error_message(url, 502, {}, "bad gateway", true)
    assert(m:find("502", 1, true) and m:find("bad gateway", 1, true), "other status: " .. m)

    -- get_json reports through http_error_message and never logs the token
    local saved_http, saved_log, saved_json = package.loaded.http, package.loaded.log, package.loaded.json
    package.loaded.json = { decode = function() end }
    local logged = {}
    package.loaded.log = {
        debug = function(msg)
            table.insert(logged, msg)
        end,
    }
    package.loaded.http = {
        get = function()
            return { status_code = 404, body = "", headers = {} }
        end,
    }
    assert_err(function()
        ghe.get_json(url, "s3cr3t-token")
    end, "make sure your token can read it", "get_json 404 with token")
    package.loaded.http = saved_http
    assert(#logged > 0, "get_json logs the request")
    for _, line in ipairs(logged) do
        assert(not line:find("s3cr3t", 1, true), "token must not be logged: " .. line)
    end
    package.loaded.log = saved_log
    package.loaded.json = saved_json
    local HEX_A = string.rep("a", 64)
    local HEX_B = string.rep("b", 64)
    local saved = {
        getenv = os.getenv,
        http = package.loaded.http,
        file = package.loaded.file,
        cmd = package.loaded.cmd,
        log = package.loaded.log,
        runtime = RUNTIME.osType,
    }
    local env = {}
    os.getenv = function(k)
        return env[k]
    end

    -- verify_mode
    assert_eq(ghe.verify_mode({}), "auto", "verify default")
    assert_eq(ghe.verify_mode({ verify = "Required" }), "required", "verify option")
    env.MISE_GHE_VERIFY = "off"
    assert_eq(ghe.verify_mode({}), "off", "verify env")
    assert_eq(ghe.verify_mode({ verify = "auto" }), "auto", "verify option wins over env")
    env.MISE_GHE_VERIFY = nil
    assert_err(function()
        ghe.verify_mode({ verify = "yes" })
    end, "Invalid verify mode", "verify invalid")

    -- digest and checksum parsing
    assert_eq(ghe.digest_sha256({ digest = "sha256:" .. HEX_A:upper() }), HEX_A, "digest sha256")
    assert_eq(ghe.digest_sha256({ digest = "sha512:" .. HEX_A }), nil, "digest other algorithm")
    assert_eq(ghe.digest_sha256({ digest = "sha256:abc" }), nil, "digest short")
    assert_eq(ghe.digest_sha256({}), nil, "no digest")
    local list = HEX_B .. "  other.tar.gz\n" .. HEX_A .. " *tool-linux-amd64.tar.gz\r\n"
    assert_eq(ghe.parse_checksums(list, "tool-linux-amd64.tar.gz"), HEX_A, "checksums binary-mode line")
    assert_eq(ghe.parse_checksums(HEX_A .. "  ./t.zip\n", "t.zip"), HEX_A, "checksums ./ prefix")
    assert_eq(ghe.parse_checksums("SHA256 (t.zip) = " .. HEX_A .. "\n", "t.zip"), HEX_A, "checksums BSD")
    assert_eq(ghe.parse_checksums(list, "missing.zip"), nil, "checksums missing entry")
    assert_eq(ghe.parse_checksums(HEX_A .. "\n", "t.zip", true), HEX_A, "sidecar hash only")
    assert_eq(ghe.parse_checksums(HEX_A .. "  t.zip-other\n", "t.zip", false), nil, "list needs the name")

    -- sha256_file parses sha256sum and certutil output
    local seen_cmd
    package.loaded.cmd = {
        exec = function(c, opts)
            seen_cmd = { c = c, opts = opts }
            if c:find("certutil", 1, true) then
                return "SHA256 hash of C:\\d\\t.zip:\r\n"
                    .. HEX_A:sub(1, 2)
                    .. " "
                    .. HEX_A:sub(3)
                    .. "\r\nCertUtil: -hashfile command completed successfully.\r\n"
            end
            return HEX_B .. "  " .. opts.env.MISE_GHE_HASH_FILE .. "\n"
        end,
    }
    assert_eq(ghe.sha256_file("/tmp/dl/t.tar.gz"), HEX_B, "sha256sum output")
    assert_eq(seen_cmd.opts.env.MISE_GHE_HASH_FILE, "/tmp/dl/t.tar.gz", "path passed via env, not the command")
    assert_eq(seen_cmd.c:find("/tmp/dl", 1, true), nil, "path not in the shell command")
    RUNTIME.osType = "windows"
    assert_eq(ghe.sha256_file("C:\\d\\t.zip"), HEX_A, "certutil output")
    RUNTIME.osType = saved.runtime

    -- mise 2026.12.0+ provides the checksum module; it replaces the shell tools.
    package.loaded.checksum = {
        digest = function(path, algorithm)
            assert_eq(algorithm, "sha256", "checksum module algorithm")
            return path == "/tmp/dl/t.tar.gz" and HEX_A:upper() or error("unexpected path")
        end,
    }
    package.loaded.cmd = {
        exec = function()
            error("no shell tool when the checksum module exists")
        end,
    }
    assert_eq(ghe.sha256_file("/tmp/dl/t.tar.gz"), HEX_A, "checksum module digest, lowercased")
    package.loaded.checksum = nil

    -- expected_sha256 and verify_asset with mocked downloads
    local files = {}
    local downloads = {}
    package.loaded.file = {
        join_path = function(a, b)
            return a .. "/" .. b
        end,
        exists = function(path)
            return files[path] ~= nil
        end,
    }
    local tmp = os.tmpname()
    os.remove(tmp)
    os.execute("mkdir -p '" .. tmp .. "'")
    local served = {}
    package.loaded.http = {
        download_file = function(req, dest)
            table.insert(downloads, req.url)
            local f = assert(io.open(dest, "wb"))
            f:write(served[req.url] or "")
            f:close()
            files[dest] = true
        end,
    }
    local warned = {}
    package.loaded.log = {
        warn = function(msg)
            table.insert(warned, msg)
        end,
    }
    local api = "https://ghe.example/api/v3"
    local function a(name, id)
        return { name = name, url = api .. "/repos/o/t/releases/assets/" .. id }
    end
    local main_asset = a("t-linux-amd64.tar.gz", 1)

    -- digest wins and needs no download
    local with_digest = { name = main_asset.name, url = main_asset.url, digest = "sha256:" .. HEX_B }
    local hex, source = ghe.expected_sha256(with_digest, { with_digest }, tmp, nil, api)
    assert_eq(hex, HEX_B, "expected from digest")
    assert_eq(source, "GitHub asset digest", "digest source")
    assert_eq(#downloads, 0, "digest needs no download")

    -- per-asset sidecar
    local sidecar = a("t-linux-amd64.tar.gz.sha256", 2)
    served[sidecar.url] = HEX_A .. "\n"
    hex, source = ghe.expected_sha256(main_asset, { main_asset, sidecar }, tmp, nil, api)
    assert_eq(hex, HEX_A, "expected from sidecar")
    assert_eq(source, sidecar.name, "sidecar source")

    -- release-wide checksums file
    local sums = a("t_1.0.0_checksums.txt", 3)
    served[sums.url] = HEX_B .. "  t-darwin-arm64.tar.gz\n" .. HEX_A .. "  t-linux-amd64.tar.gz\n"
    hex, source = ghe.expected_sha256(main_asset, { main_asset, sums }, tmp, nil, api)
    assert_eq(hex, HEX_A, "expected from checksums.txt")
    assert_eq(source, sums.name, "checksums source")
    assert_eq(ghe.expected_sha256(main_asset, { main_asset }, tmp, nil, api), nil, "nothing published")

    -- verify_asset: match, mismatch, missing in auto/required, off
    package.loaded.cmd = {
        exec = function()
            return HEX_A .. "  x\n"
        end,
    }
    local assets = { main_asset, sums }
    assert_eq(ghe.verify_asset("/dl/t", main_asset, assets, "auto", tmp, nil, api), sums.name, "verify ok")
    served[sums.url] = HEX_B .. "  t-linux-amd64.tar.gz\n"
    assert_err(function()
        ghe.verify_asset("/dl/t", main_asset, assets, "auto", tmp, nil, api)
    end, "SHA-256 mismatch for t-linux-amd64.tar.gz", "verify mismatch")
    assert_eq(ghe.verify_asset("/dl/t", main_asset, { main_asset }, "auto", tmp, nil, api), nil, "auto unverified")
    assert_eq(#warned, 1, "auto warns when nothing is published")
    assert_err(function()
        ghe.verify_asset("/dl/t", main_asset, { main_asset }, "required", tmp, nil, api)
    end, "No SHA-256 published", "required fails without checksum")
    downloads = {}
    assert_eq(ghe.verify_asset("/dl/t", main_asset, assets, "off", tmp, nil, api), nil, "off skips")
    assert_eq(#downloads, 0, "off downloads nothing")

    os.execute("rm -rf '" .. tmp .. "'")
    os.getenv = saved.getenv
    package.loaded.http = saved.http
    package.loaded.file = saved.file
    package.loaded.cmd = saved.cmd
    package.loaded.log = saved.log
end

print("ghe_check: ok")
