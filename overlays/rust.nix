{
  # Builds the workspace crate named <pname>.
  den.overlayArgs.buildRustTool =
    { lib, prev }:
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
    prev.rustPlatform.buildRustPackage (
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
    );
}
