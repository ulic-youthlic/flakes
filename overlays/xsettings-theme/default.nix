{
  den.overlays.xsettings-theme =
    {
      final,
      prev,
      buildRustTool,
    }:
    {
      xsettings-theme = prev.callPackage ./_package.nix { inherit buildRustTool; };
    };
}
