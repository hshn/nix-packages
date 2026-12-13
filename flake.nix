{
  description = "Personal Nix packages with automated updates from official upstream sources.";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;

      systems = [
        "aarch64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];

      # Every directory under ./packages is one package, built from ./packages/<name>/package.nix.
      packageNames = lib.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir ./packages));

      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          # Packages in this repository are chosen deliberately, some of them are proprietary.
          # Unfree software is allowed for them only, never for anything pulled from nixpkgs.
          config.allowUnfreePredicate = pkg: lib.elem (lib.getName pkg) packageNames;
        };

      packagesFor =
        system:
        let
          pkgs = pkgsFor system;
          all = lib.genAttrs packageNames (name: pkgs.callPackage ./packages/${name}/package.nix { });
        in
        lib.filterAttrs (_: pkg: lib.meta.availableOn pkgs.stdenv.hostPlatform pkg) all;
    in
    {
      packages = lib.genAttrs systems packagesFor;

      apps = lib.genAttrs systems (
        system:
        lib.mapAttrs (_: pkg: {
          type = "app";
          program = lib.getExe pkg;
          meta.description = pkg.meta.description;
        }) self.packages.${system}
      );

      # Building a package runs its install check, which executes the binary and compares its version.
      checks = lib.genAttrs systems (system: self.packages.${system});
    };
}
