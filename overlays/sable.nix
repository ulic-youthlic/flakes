{ inputs, ... }: {
  den.overlays.sable = { prev }: {
    sable =
      inputs.StarryNix-Derivations.packages.${prev.stdenv.hostPlatform.system}.sable-desktop.frontend;
  };
}
