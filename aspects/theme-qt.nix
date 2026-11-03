{
  # Set in NixOS, which merges QT_PLUGIN_PATH with fcitx5's entry. A
  # home-manager value would replace it.
  den.aspects.theme-qt.nixos =
    { pkgs, ... }:
    {
      qt.enable = true;

      # qt.platformTheme = "kde" would also install systemsettings.
      environment.variables.QT_QPA_PLATFORMTHEME = "kde";

      # Qt 6 only, because WeChat, the only Qt 5 app, links Qt statically and
      # can't load plugins.
      environment.systemPackages = with pkgs.kdePackages; [
        plasma-integration
        # The platform theme's default style, and the color schemes the
        # Noctalia hook applies.
        breeze
      ];

      # plasma-apply-colorscheme only offers schemes it finds here.
      environment.pathsToLink = [ "/share/color-schemes" ];
    };
}
