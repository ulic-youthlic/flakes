{ den, ... }:
{
  # Kept as an alternative to niri, though no host includes it.
  den.aspects.cosmic = {
    includes = [ den.aspects.gui ];
    nixos.services = {
      desktopManager.cosmic = {
        enable = true;
        xwayland.enable = true;
      };
      displayManager.cosmic-greeter.enable = true;
    };
  };
}
