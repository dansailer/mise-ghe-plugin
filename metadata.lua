PLUGIN = {
    name = "ghe",
    version = "2.0.0",
    description = "Install GitHub Enterprise release assets as ghe:org/repo",
    homepage = "https://github.com/dansailer/mise-ghe-plugin",
    author = "Daniel Sailer (dansailer)",
    license = "MIT",
    -- When the user configures github-cli, mise installs it first and puts its
    -- real gh (not the shim) on PATH for this plugin's hooks.
    depends = { "github-cli" },
    notes = {
        "Set MISE_<NAME>_API_URL (MISE_GHE_API_URL when installed as ghe) or tool option api_url (.../api/v3).",
        "Install it again under another name (e.g. ghec) for a second GitHub instance; see the README.",
        "Authenticate with gh auth login or MISE_<NAME>_TOKEN; see the README for which token is sent where.",
    },
}
