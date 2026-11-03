{ withSystem, ... }:
{
  den.aspects.nixpkgs.nixos =
    { config, host, ... }:
    {
      nixpkgs.pkgs = withSystem host.system (
        { pkgs, ... }: if host.cudaSupport then pkgs.pkgsCuda else pkgs
      );
      # NixOS rejects nixpkgs.config here, but nixpkgs.overlays would quietly
      # build a second instance.
      assertions = [
        {
          assertion = config.nixpkgs.overlays == [ ];
          message = "Add overlays under overlays/ (core/nixpkgs.nix), not nixpkgs.overlays.";
        }
      ];
    };
}
