{ inputs, config, ... }:
{
  # The flake's only nixpkgs instance, which every host uses. Configure nixpkgs
  # here, because modules can't set nixpkgs.config or nixpkgs.overlays.
  perSystem =
    { system, lib, ... }:
    {
      _module.args.pkgs = import (inputs.nixpkgs-patcher.lib.patchNixpkgs { inherit system inputs; }) {
        localSystem = {
          inherit system;
        };
        overlays = [ config.flake.overlays.default ];
        config = {
          allowUnfree = true;
          allowInsecurePredicate =
            p:
            builtins.elem (lib.getName p) [
              "radicle-node"
            ];
        };
      };
    };

  den.schema.host =
    { lib, ... }:
    {
      options.cudaSupport = lib.mkEnableOption "CUDA in the host's packages (`pkgs.pkgsCuda`)";
    };
}
