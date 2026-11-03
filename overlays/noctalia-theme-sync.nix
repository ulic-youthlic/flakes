{
  den.overlays.noctalia-theme-sync =
    {
      final,
      prev,
      buildBashTool,
    }:
    {
      noctalia-theme-sync = buildBashTool {
        pname = "noctalia-theme-sync";
        # From `final`, because overlays compose in name order and
        # xsettings-theme's comes after this one.
        runtimeInputs = [
          final.dconf
          final.noctalia
          final.xsettings-theme
          # For plasma-apply-colorscheme. Keep it off the profiles, which would
          # pick up its kded modules and D-Bus services.
          final.kdePackages.plasma-workspace
        ];
        meta = {
          description = "Keep GTK and Qt light/dark themes in step with the Noctalia theme mode";
          platforms = prev.lib.platforms.linux;
        };
      };
    };
}
