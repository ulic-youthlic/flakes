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

      # Not qt.platformTheme = "kde": that also installs systemsettings.
      #
      # Qt 6 only: no installed app links the system's Qt 5. WeChat links Qt
      # 5.15 statically, and static Qt never loads plugins.
      environment.variables.QT_QPA_PLATFORMTHEME = "kde";

      environment.systemPackages = with pkgs.kdePackages; [
        plasma-integration
        # Widget style (the platform theme's default) plus the BreezeLight and
        # BreezeDark color schemes.
        breeze
      ];

      # plasma-apply-colorscheme only offers schemes it finds here.
      environment.pathsToLink = [ "/share/color-schemes" ];
    };
}
