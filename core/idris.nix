{
  perSystem = { config, pkgs, ... }: {
    devShells.idris = pkgs.mkShell {
      name = "idris-shell";
      inputsFrom = [ config.devShells.default ];

      packages = [
        pkgs.idris2
        pkgs.idris2Packages.idris2Lsp
      ];

      # `just idris-check` installs idris/script-lib here.
      shellHook = ''
        export IDRIS2_PACKAGE_PATH="$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")/idris/.packages/idris2-${pkgs.idris2.version}''${IDRIS2_PACKAGE_PATH:+:$IDRIS2_PACKAGE_PATH}"
      '';
    };
  };
}
