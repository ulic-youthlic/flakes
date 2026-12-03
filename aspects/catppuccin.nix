{ inputs, ... }:
{
  den.aspects.catppuccin = {
    nixos = {
      # Keyed so a second import into the same system is deduplicated.
      imports = [
        {
          key = "inputs:catppuccin/nixosModules.catppuccin";
          imports = [ inputs.catppuccin.nixosModules.catppuccin ];
        }
      ];
      catppuccin = {
        enable = true;
        autoEnable = true;
        flavor = "latte";
        tty.flavor = "mocha";
        fish.flavor = "mocha";
      };
    };
    homeManager = {
      # Keyed so a second import into the same home is deduplicated.
      imports = [
        {
          key = "inputs:catppuccin/homeModules.catppuccin";
          imports = [ inputs.catppuccin.homeModules.catppuccin ];
        }
      ];
      catppuccin = {
        enable = true;
        autoEnable = true;
        flavor = "latte";

        # Otherwise catppuccin.enable sets Papirus-Light as the GTK icon theme
        # instead of Adwaita.
        gtk.icon.enable = false;
      };
    };
  };
}
