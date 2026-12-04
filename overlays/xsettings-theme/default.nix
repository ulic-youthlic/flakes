{
  den.overlays.xsettings-theme =
    { buildRustTool, prev }:
    {
      xsettings-theme = prev.callPackage ./_package.nix { inherit buildRustTool; };
    };
}
