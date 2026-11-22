{
  den.overlays.juicity-rs =
    {
      nvSources,
      prev,
    }:
    let
      source = nvSources.juicity-rs;
    in
    {
      juicity-rs = prev.callPackage ./_package.nix {
        inherit (source) src;
        version = prev.lib.removePrefix "v" source.version;
        cargoLock = source.cargoLock."Cargo.lock";
      };
    };
}
