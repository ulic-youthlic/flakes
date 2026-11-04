{
  den.aspects.theme-qt.nixos =
    { pkgs, ... }:
    {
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

      # The Noctalia hook links ~/.config/system.kdeglobals to a scheme here.
      environment.pathsToLink = [ "/share/color-schemes" ];
    };
}
