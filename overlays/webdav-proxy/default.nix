{
  den.overlays.webdav-proxy =
    { buildGoTool, prev }:
    {
      webdav-proxy = prev.callPackage ./_package.nix { inherit buildGoTool; };
    };
}
