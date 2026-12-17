{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
}:
let
  sources = lib.importJSON ./sources.json;
  inherit (stdenvNoCC.hostPlatform) system;

  # Release targets of the Linux and macOS packages that OpenAI's installer uses.
  targets = {
    aarch64-darwin = "aarch64-apple-darwin";
    aarch64-linux = "aarch64-unknown-linux-musl";
    x86_64-linux = "x86_64-unknown-linux-musl";
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "codex";
  inherit (sources) version;

  # The same archive the official install.sh downloads and checks against codex-package_SHA256SUMS.
  src = fetchurl {
    url = "https://github.com/openai/codex/releases/download/rust-v${finalAttrs.version}/codex-package-${targets.${system}}.tar.gz";
    hash = sources.hashes.${system};
  };

  # The archive has no top-level directory.
  unpackPhase = ''
    runHook preUnpack
    mkdir package
    tar -xzf "$src" -C package
    runHook postUnpack
  '';
  sourceRoot = "package";

  dontConfigure = true;
  dontBuild = true;
  # The macOS binaries carry OpenAI's code signature; any rewrite would invalidate it.
  dontStrip = true;

  # On Linux the voice host (and, on aarch64, the bundled rg) is linked against glibc at /lib64 and
  # libgcc_s; point them at the Nix store. The remaining executables are static.
  nativeBuildInputs = lib.optionals stdenvNoCC.hostPlatform.isElf [ autoPatchelfHook ];
  buildInputs = lib.optionals stdenvNoCC.hostPlatform.isElf [ (lib.getLib stdenv.cc.cc) ];

  installPhase = ''
    runHook preInstall
    # Codex finds its bundled ripgrep, bubblewrap and helpers relative to the resolved path of its
    # executable (codex-package.json, codex-path/, codex-resources/), so the layout is kept intact.
    mkdir -p "$out/libexec/codex" "$out/bin"
    cp -R . "$out/libexec/codex"
    # OpenAI ships some data files with the executable bit set. Without it, the macOS signature check
    # needs no exception for them, which a link from bin/ could otherwise use to run one.
    find "$out/libexec/codex" -type f -name '*.json' -exec chmod a-x {} +
    ln -s ../libexec/codex/bin/codex "$out/bin/codex"
  ''
  # The official installer also puts the code-mode host on PATH on macOS.
  + lib.optionalString stdenvNoCC.hostPlatform.isDarwin ''
    ln -s ../libexec/codex/bin/codex-code-mode-host "$out/bin/codex-code-mode-host"
  ''
  + ''
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    output="$(HOME="$TMPDIR" "$out/bin/codex" --version)"
    if [[ "$output" != "codex-cli ${finalAttrs.version}" ]]; then
      echo "expected codex --version to report ${finalAttrs.version}, got: $output" >&2
      exit 1
    fi
    # A Codex binary outside its own install locations has no update path: `codex update` refuses,
    # so it never replaces itself with a copy Nix does not manage.
    if HOME="$TMPDIR" "$out/bin/codex" update </dev/null; then
      echo "expected codex update to refuse to run from the Nix store" >&2
      exit 1
    fi
    runHook postInstallCheck
  '';

  passthru = {
    inherit sources;
    # Checked by scripts/check-package.sh on macOS: OpenAI OpCo, LLC's Developer ID.
    darwinCodeSignature = {
      teamIdentifier = "2DC432GLL2";
      unsignedExecutables = [ ];
    };
  };

  meta = {
    description = "OpenAI's coding agent for the terminal, from the official release packages";
    homepage = "https://developers.openai.com/codex/cli";
    downloadPage = "https://github.com/openai/codex/releases";
    changelog = "https://github.com/openai/codex/releases/tag/rust-v${finalAttrs.version}";
    license = lib.licenses.asl20;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = lib.attrNames targets;
    mainProgram = "codex";
  };
})
