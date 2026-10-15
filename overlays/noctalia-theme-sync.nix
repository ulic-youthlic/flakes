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
        # Resolve through `final`, not `prev`: overlays compose in name order, so
        # `xsettings-theme` (later alphabetically) is not in `prev` here. Also,
        # hyphenated names cannot come from `with prev;`.
        runtimeInputs = [
          final.dconf
          final.noctalia
          final.xsettings-theme
          # plasma-apply-colorscheme. Only on the hook's PATH, so none of
          # plasma-workspace's kded modules or D-Bus services enter the profile.
          final.kdePackages.plasma-workspace
        ];
        meta = {
          description = "Keep GTK and Qt light/dark themes in step with the Noctalia theme mode";
          platforms = prev.lib.platforms.linux;
        };
      };
    };
}
