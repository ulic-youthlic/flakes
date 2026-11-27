{ inputs, denOverlay, ... }: {
  den.overlays.gomod2nix =
    { final, prev }:
    inputs.gomod2nix.overlays.default final prev;

  den.overlays.buildGoTool = denOverlay.lib.inject (
    { final }:
    {
      pname,
      version ? "0.1.0",
      meta ? { },
      ...
    }@args:
    let
      # Also passed as pwd, which buildGoApplication adds to the derivation.
      source = final.lib.fileset.toSource {
        root = ../.;
        fileset = final.lib.fileset.unions [
          ../go.mod
          (final.lib.fileset.maybeMissing ../go.sum)
          ../cmd
        ];
      };
    in
    final.buildGoApplication (
      {
        inherit pname version;
        src = source;
        pwd = source;
        modules = ../gomod2nix.toml;
        inherit (final) go;
        subPackages = [ "cmd/${pname}" ];
      }
      // args
      // {
        meta = {
          mainProgram = pname;
        }
        // meta;
      }
    )
  );
}
