{ denOverlay, ... }:
{
  # Builds the workspace crate named <pname>.
  den.overlays.buildRustTool = denOverlay.lib.inject (
    { final }:
    let
      inherit (final) lib;
    in
    {
      pname,
      version ? (lib.importTOML ../Cargo.toml).workspace.package.version,
      meta ? { },
      ...
    }@args:
    let
      source = lib.fileset.toSource {
        root = ../.;
        fileset = lib.fileset.unions [
          ../Cargo.toml
          ../Cargo.lock
          ../crates
        ];
      };
    in
    final.rustPlatform.buildRustPackage (
      {
        inherit pname version;
        src = source;
        cargoLock.lockFile = ../Cargo.lock;
        cargoBuildFlags = [
          "-p"
          pname
        ];
        cargoTestFlags = [
          "-p"
          pname
        ];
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
