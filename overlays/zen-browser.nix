{ inputs, ... }: {
  # Built with this flake's nixpkgs.
  den.overlays.zen-browser = { final }: {
    zen-browser = import inputs.zen-browser { pkgs = final; };
  };
}
