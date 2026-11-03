{ inputs, ... }:
{
  # Each host declares its own disk layout.
  den.aspects.disko.nixos.imports = [ inputs.disko.nixosModules.disko ];
}
