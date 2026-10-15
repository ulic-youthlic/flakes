{
  # Qt apps take their palette from KDE's platform theme, which reads the color
  # groups in ~/.config/kdeglobals and reloads them live on KDE's notifyChange
  # D-Bus signal. The Noctalia theme hook writes those groups for each mode.
  #
  # NixOS rather than home-manager: NixOS joins qt.enable's profile plugin
  # directories with the fcitx5 entry into one QT_PLUGIN_PATH, where home-manager
  # would set a second value that replaces it.
  den.aspects.theme-qt.nixos =
    { pkgs, ... }:
    {
      qt.enable = true;

      # Not qt.platformTheme = "kde": that also installs systemsettings, and leaves
      # out the Qt 5 plugin, which nixpkgs keeps in plasma-integration's `qt5`
      # output.
      environment.variables.QT_QPA_PLATFORMTHEME = "kde";

      environment.systemPackages = with pkgs.kdePackages; [
        plasma-integration
        plasma-integration.qt5
        # Widget style (the platform theme's default) plus the BreezeLight and
        # BreezeDark color schemes.
        breeze
        breeze.qt5
      ];

      # plasma-apply-colorscheme only offers schemes it finds here.
      environment.pathsToLink = [ "/share/color-schemes" ];
    };
}
