{
  perSystem = { config, pkgs, ... }: {
    devShells.idris = pkgs.mkShell {
      name = "idris-shell";
      inputsFrom = [ config.devShells.default ];

      packages = [
        pkgs.idris2
        pkgs.idris2Packages.idris2Lsp
      ];
    };
  };
}
