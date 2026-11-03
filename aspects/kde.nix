{ den, ... }:
{
  # Kept as an alternative to niri, though no host includes it.
  den.aspects.kde = {
    includes = [ den.aspects.gui ];
    nixos.services = {
      desktopManager.plasma6.enable = true;
      displayManager.sddm.enable = true;
      xserver = {
        enable = true;
        xkb = {
          layout = "us";
          variant = "";
        };
      };
    };
  };
}
