{ config, ... }:
{
  perSystem =
    {
      pkgs,
      lib,
      self',
      ...
    }:
    {
      packages = lib.filterAttrs (_: lib.isDerivation) (
        lib.intersectAttrs (config.flake.overlays.default pkgs pkgs) pkgs
      );
      legacyPackages = pkgs;
      checks = lib.concatMapAttrs (name: value: {
        "package-${name}" = value;
      }) self'.packages;
    };
}
