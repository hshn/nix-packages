{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  autoPatchelfHook,
}:
let
  sources = lib.importJSON ./sources.json;
  inherit (stdenvNoCC.hostPlatform) system;

  # Platform directory names in Anthropic's release bucket.
  platformKeys = {
    aarch64-darwin = "darwin-arm64";
    aarch64-linux = "linux-arm64";
    x86_64-linux = "linux-x64";
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "claude-code";
  inherit (sources) version;

  # The hash is the checksum listed in the release's GPG-signed manifest.json.
  src = fetchurl {
    url = "https://downloads.claude.ai/claude-code-releases/${finalAttrs.version}/${platformKeys.${system}}/claude";
    hash = sources.hashes.${system};
  };

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  # The executable is a Bun runtime with the application appended; stripping drops the application.
  dontStrip = true;

  # Linux binaries are linked against glibc at /lib64; point them at the Nix store instead.
  nativeBuildInputs = [ makeWrapper ] ++ lib.optionals stdenvNoCC.hostPlatform.isElf [ autoPatchelfHook ];

  installPhase = ''
    runHook preInstall
    install -Dm755 "$src" "$out/bin/claude"
    # DISABLE_UPDATES is Anthropic's switch for builds distributed through other channels: it blocks
    # background updates, `claude update` and `claude install`, so Nix stays the only installer.
    # With updates disabled, Claude Code also stops auto-updating plugins unless
    # FORCE_AUTOUPDATE_PLUGINS is set; keep that behavior unless the user decides otherwise.
    wrapProgram "$out/bin/claude" \
      --set DISABLE_UPDATES 1 \
      --set-default FORCE_AUTOUPDATE_PLUGINS 1
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    output="$(HOME="$TMPDIR" "$out/bin/claude" --version)"
    if [[ "$output" != "${finalAttrs.version} "* ]]; then
      echo "expected claude --version to report ${finalAttrs.version}, got: $output" >&2
      exit 1
    fi
    runHook postInstallCheck
  '';

  passthru = {
    inherit sources;
    # Checked by scripts/check-package.sh on macOS: Anthropic PBC's Developer ID.
    darwinCodeSignature = {
      teamIdentifier = "Q6L2SF6YDW";
      # The wrapper generated above.
      unsignedExecutables = [ "bin/claude" ];
    };
  };

  meta = {
    description = "Anthropic's agentic coding tool, from the official native release";
    homepage = "https://code.claude.com/docs";
    downloadPage = "https://downloads.claude.ai/claude-code-releases";
    changelog = "https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = lib.attrNames platformKeys;
    mainProgram = "claude";
  };
})
