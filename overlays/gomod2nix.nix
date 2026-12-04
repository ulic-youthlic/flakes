{ inputs, ... }: {
  den.overlays.gomod2nix =
    { final, prev }:
    inputs.gomod2nix.overlays.default final prev;

  den.overlayArgs.buildGoTool =
    {
      gomod2nix,
      lib,
      prev,
    }:
    {
      pname,
      version ? "0.1.0",
      meta ? { },
      ...
    }@args:
    let
      # Also passed as pwd, which buildGoApplication adds to the derivation.
      source = lib.fileset.toSource {
        root = ../.;
        fileset = lib.fileset.unions [
          ../go.mod
          (lib.fileset.maybeMissing ../go.sum)
          ../cmd
        ];
      };
    in
    gomod2nix.buildGoApplication (
      {
        inherit pname version;
        src = source;
        pwd = source;
        modules = ../gomod2nix.toml;
        inherit (prev) go;
        subPackages = [ "cmd/${pname}" ];
      }
      // args
      // {
        meta = {
          mainProgram = pname;
        }
        // meta;
      }
    );
}
