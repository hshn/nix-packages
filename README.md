# nix-packages

Personal Nix packages with automated updates from official upstream sources.

Nixpkgs picks up new releases of fast-moving developer tools days or weeks after they ship, and
third-party flakes that close that gap become part of the trust boundary of tools that hold
credentials and read private source code. This flake fetches each tool's prebuilt binaries
directly from its vendor, pins every file by SHA-256, and opens a pull request for each new
upstream release, which merges itself once the release has been verified, built and run on every
supported platform. New versions arrive within a day; only major releases wait for a person.

| Package       | Program  | Upstream                                                                      | Systems                                         |
| ------------- | -------- | ----------------------------------------------------------------------------- | ----------------------------------------------- |
| `claude-code` | `claude` | Anthropic, `https://downloads.claude.ai/claude-code-releases` (`latest` channel) | `aarch64-darwin`, `aarch64-linux`, `x86_64-linux` |
| `codex`       | `codex`  | OpenAI, GitHub Releases of `openai/codex` (stable releases only)             | `aarch64-darwin`, `aarch64-linux`, `x86_64-linux` |

`x86_64-darwin` (Intel Macs) is not supported: nixpkgs 26.11 dropped the platform, and the last
nixpkgs release that has it stops receiving security fixes at the end of 2026. Both vendors still
publish Intel macOS binaries.

## Using the packages

### Devbox

```sh
devbox global add 'github:hshn/nix-packages#codex'
devbox global add 'github:hshn/nix-packages#claude-code'
```

In a project, use `devbox add` with the same references.

### Nix

```sh
nix run github:hshn/nix-packages#codex -- --version
nix run github:hshn/nix-packages#claude-code -- --version

nix profile install github:hshn/nix-packages#codex
```

The flake exposes `packages.<system>.<name>` and `apps.<system>.<name>` for every package.

### Pinning a version

A flake reference can name a commit of this repository. Each package version lands as one
commit on `main`, so the commit that merged an update is the reference for that version:

```sh
devbox global add 'github:hshn/nix-packages/<commit>#codex'
nix run 'github:hshn/nix-packages/<commit>#codex'
```

### Migrating from nixpkgs or a third-party flake

Both tools keep their state in your home directory, not in the package: Claude Code in
`~/.claude` and `~/.claude.json`, Codex in `~/.codex` (or `$CODEX_HOME`). Swapping the package
keeps logins, settings, skills, plugins and MCP configuration as they are.

1. Remove the old package, for example `devbox global rm claude-code` or
   `devbox global rm 'github:<other>/<flake>#codex'`.
2. Add the package from this flake (above).
3. Check that the shell finds the new program: `which -a claude codex`. Remove copies installed
   by other means (`npm -g`, Homebrew, the vendors' install scripts in `~/.local/bin`) if they
   come first on `PATH`.
4. Run `claude --version` and `codex --version`.

A copy installed by Claude Code's native installer lives in `~/.local/share/claude` behind
`~/.local/bin/claude`; one installed by Codex's installer lives in `~/.codex/packages/standalone`
behind `~/.local/bin/codex`. Deleting those leaves your settings and credentials alone.

## Updating

Updating has two separate steps, and the second one is yours:

1. **This repository** moves to the new upstream version when its update pull request is merged:
   by itself once the checks pass, or by you for a major release.
2. **Your machine** keeps whatever it installed until you update it, for example with
   `devbox global update` (or `devbox update` in a project, `nix profile upgrade` for a Nix
   profile).

Neither tool updates itself from these packages:

- Claude Code runs with `DISABLE_UPDATES=1`, Anthropic's setting for builds distributed through
  other channels. It blocks background updates, `claude update` and `claude install`. Because
  Claude Code otherwise stops auto-updating plugins when its own updates are off,
  `FORCE_AUTOUPDATE_PLUGINS=1` is set unless you set that variable yourself.
- Codex recognizes only its own installers and package managers as update channels. Started from
  the Nix store it has none, so `codex update` refuses and no update is ever installed.

Codex still shows `✨ Update available! <old> -> <new>` at startup when a newer release exists.
Take it as the cue to run `devbox global update`; if the version does not change, look for an update
pull request that is still open. To hide the notice, set `check_for_update_on_startup = false` in
`~/.codex/config.toml`; this also stops Codex from asking GitHub for the latest release.

### Rolling back

- **Your machine:** reinstall from the commit before the update (see
  [Pinning a version](#pinning-a-version)); for a plain Nix profile, `nix profile rollback` also
  works.
- **This repository:** revert the update commit on `main`. The reverted version is not proposed
  again, because a pull request for it already exists (merged); the next proposal is the next
  upstream release.

## How the automation works

`.github/workflows/update.yml` runs daily at 04:00 JST and on demand (Actions → update → Run
workflow, with `all` or a package name). For each package with a `scripts/update-<name>.sh`, it
calls `.github/workflows/update-package.yml`, independently of the other packages:

1. **detect** (read-only): runs `scripts/update-<name>.sh`, which fetches the release metadata
   from the official host, selects the newest stable release, verifies it (below) and rewrites
   `packages/<name>/sources.json`. Nothing is proposed if the version is unchanged, if upstream
   points at an older version, or if a pull request from this repository for this version was
   ever opened — closing one rejects that version for good.
2. **pull-request** (write access, runs no downloaded code): validates the proposed
   `sources.json`, commits that single file to `update/<name>-<version>` through the GitHub API
   and opens the pull request. It does so as a GitHub App, because GitHub holds the workflows of
   pull requests opened with `GITHUB_TOKEN` until someone approves them. The title follows
   Conventional Commits by the size of the version step: `fix(<name>): update to <version>` for a
   patch, `feat(<name>): …` for a minor and `feat(<name>)!: …` for a major release. For patch and
   minor releases it also turns on auto-merge.

The `check` workflow then runs on the pull request, read-only and without secrets, once per
platform: it builds the package with the new `sources.json`, which downloads every file and checks
it against the pinned hash, runs the program and compares the version it reports; on macOS it also
checks the vendor's code signature. A release that fails stays visible as a pull request with
failing checks, which cannot be merged while those checks are required (see
[Repository settings](#repository-settings)).

An update pull request changes only `packages/<name>/sources.json`: the version and one hash per
system. A patch or minor update merges itself once the required checks pass. Nobody needs to review
it: the hashes cannot be judged by eye, and everything that can be verified is verified before the
pull request opens or by its checks. An update pull request that is still open therefore needs
attention: its checks failed, or it is a major release, whose release notes you should read before
merging.

The update scripts fail without writing anything when a download fails, the metadata is
malformed, a required file is missing, a signature or checksum does not verify, or an already
pinned version's files changed upstream without a new version number — that last case is treated
as an incident to investigate, never as an update.

`.github/workflows/check.yml` runs the update scripts' tests and builds and runs every package
on every supported platform for pull requests, pushes to `main` and on demand.

### Updating by hand

```sh
scripts/update-claude-code.sh   # needs curl, jq, gpg, gpgv
nix shell --inputs-from . nixpkgs#cosign --command scripts/update-codex.sh   # needs cosign too
nix build .#claude-code .#codex
```

Each script prints `status=updated|current` and edits only its own `sources.json`. Commit the
result and open a pull request, titled like the automated ones (above).

## Trust boundary

You trust the vendors' release infrastructure, nixpkgs (the revision pinned in `flake.lock`, for
the build tools and the wrapper's shell) and this repository's `main` branch. No
third-party flake, binary cache or public key is involved.

| Package       | Hash pinned in `sources.json`                         | Authenticity checked by                                                                                                                                                       |
| ------------- | ----------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `claude-code` | The checksum from the release's `manifest.json`       | Detached GPG signature on `manifest.json`, verified against Anthropic's release key (`packages/claude-code/signing-key.asc`, fingerprint `31DD DE24 DDFA B679 F42D 7BD2 BAA9 29FF 1A7E CACE`, as published in Claude Code's setup documentation). On macOS also Anthropic's Developer ID code signature (team `Q6L2SF6YDW`). |
| `codex`       | The GitHub asset digest, which must equal the release's `codex-package_SHA256SUMS` | Linux: Sigstore signature binding the package to `openai/codex`'s `rust-release.yml` workflow for that tag. macOS: OpenAI's Developer ID code signature (team `2DC432GLL2`) on every Mach-O file in the package. |

Further rules the scripts enforce:

- Downloads use HTTPS only and only these hosts, checked again after redirects:
  `downloads.claude.ai` for Claude Code; `api.github.com`, `github.com`,
  `release-assets.githubusercontent.com` and `objects.githubusercontent.com` for Codex.
- Download URLs are built from the package name and the version, never taken from release
  metadata. Release metadata is only read as data and never evaluated by a shell.
- Only stable versions (`X.Y.Z`) are accepted; Codex releases marked as pre-releases and tags
  such as `-alpha.1` are skipped.

Packaging changes the vendor binaries only where Nix needs it: on Linux the interpreter and
library paths are rewritten (Claude Code, and Codex's voice helper; Codex's other executables are
static), and Claude Code is started through a wrapper that sets the two environment variables
above. Codex keeps the official package layout so it finds its bundled `rg`, `bwrap` and helpers.
Nothing is added that downloads, updates or phones home.

In GitHub Actions, third-party code is limited to `actions/checkout`, `actions/upload-artifact`,
`actions/download-artifact` and `actions/create-github-app-token`, each pinned to a full commit SHA. Nix is installed from the
official installer at `releases.nixos.org`, pinned by SHA-256
(`.github/actions/install-nix/action.yml`). Every job declares its own minimal permissions,
checkouts keep no credentials, and the job that can write never runs downloaded binaries.

### Known limitations and remaining risks

- **A compromised vendor release** that is correctly signed passes every check here; this
  repository narrows who you trust to the vendor, it cannot vouch for the vendor. Patch and minor
  releases reach `main` within a day without anyone looking at them; your machine still changes only
  when you update it.
- **Regressions**: the checks confirm that a release starts and reports its version, not that it
  works well. Roll back if it does not (see [Rolling back](#rolling-back)).
- **Codex on macOS**: the digest and `codex-package_SHA256SUMS` come from the same GitHub
  release, so until the `check` workflow has checked the Apple code signature, the hash proposed
  for macOS rests on the integrity of the GitHub release alone. Do not merge before it passes.
  The signature covers the executables; the package's data files stay covered only by the hash.
- **Claude Code on Linux** has no per-binary signature; it rests on the signed manifest.
- **The Sigstore check** relies on Sigstore's public infrastructure (Fulcio, Rekor and its TUF
  root, fetched by `cosign` at run time).
- **The release signing key and Team IDs** are pinned in this repository. If a vendor rotates
  them, updates fail until a reviewed change pins the new values.
- **Claude Code on Linux**: voice dictation needs ALSA (`alsa-lib`) and the sandbox needs
  `bubblewrap` and `socat` on `PATH`; the package does not add them, so the system has to provide
  them. The bundled ripgrep has not been tried on NixOS; if search fails there, set
  `USE_BUILTIN_RIPGREP=0` and put `ripgrep` on `PATH`.

## Repository settings

- **GitHub App** (opens the update pull requests): create one under your account with the
  repository permissions Contents and Pull requests set to read and write, and no webhook. Install
  it on this repository only. Store its client ID as the Actions variable `UPDATE_APP_CLIENT_ID`
  and a private key as the Actions secret `UPDATE_APP_PRIVATE_KEY`.
- **Actions → General → Workflow permissions**: leave the default token permission read-only and
  "Allow GitHub Actions to create and approve pull requests" off; each job asks for what it needs.
- **General → Pull Requests**: turn on "Allow auto-merge" and "Allow squash merging".
- **Branch protection for `main`**: require the `check` workflow's jobs
  (`update scripts`, `packages (ubuntu-24.04)`, `packages (ubuntu-24.04-arm)`,
  `packages (macos-15)`) to pass before merging. These are the only place where an update is built,
  run and, on macOS, checked for the vendor's code signature. Auto-merge waits only for required
  checks, so without this rule updates would merge unchecked.
- Dependabot keeps the pinned actions current (`.github/dependabot.yml`), separately from package
  updates.

## Adding a package

1. Create `packages/<name>/package.nix` and `packages/<name>/sources.json`
   (`{"version": ..., "hashes": {"<system>": "sha256-..."}}`). The flake picks up every directory
   under `packages/` and publishes it for the systems in its `meta.platforms`. Set
   `meta.mainProgram` (used for `apps`) and, for macOS binaries with a vendor code signature,
   `passthru.darwinCodeSignature`: every Mach-O file in the package must be signed by its
   `teamIdentifier`, and any other executable file must be listed in its `unsignedExecutables`
   (checked by `scripts/check-package.sh`).
2. Use an install check that runs the program and compares its version with `sources.json`.
3. To have it updated automatically, add `scripts/update-<name>.sh` that sources
   `scripts/lib/common.sh`, verifies the release and writes `sources.json` with `write_sources`,
   and add tests under `tests/`. A package without such a script is simply never updated
   automatically.

Run `tests/run.sh` and `nix flake check` before opening the pull request.

## Updating nixpkgs and other dependencies

Package updates never touch `flake.lock`. Update nixpkgs on its own:

```sh
nix flake update nixpkgs
nix flake check && nix build .#claude-code .#codex
```

and open a separate pull request. Moving to a new release branch (for example `nixos-27.05`)
means changing `inputs.nixpkgs.url` in `flake.nix` first. The Nix version used in CI is pinned in
`.github/actions/install-nix/action.yml`: update `NIX_VERSION` together with the SHA-256 of
`https://releases.nixos.org/nix/nix-<version>/install`. GitHub Actions are updated by
Dependabot pull requests.
