{
  den.overlays.noctalia-theme-sync =
    {
      final,
      prev,
      buildIdrisTool,
    }:
    {
      noctalia-theme-sync = buildIdrisTool {
        pname = "noctalia-theme-sync";
        # From `final`, because overlays compose in name order and
        # xsettings-theme's comes after this one.
        runtimeInputs = [
          final.coreutils
          final.dbus
          final.dconf
          final.noctalia
          final.xsettings-theme
        ];
        meta = {
          description = "Keep GTK and Qt light/dark themes in step with the Noctalia theme mode";
          platforms = prev.lib.platforms.linux;
        };
      };
    };
}
