{
  den.overlays.noctalia-theme-sync =
    {
      buildIdrisTool,
      final,
      noctalia,
      prev,
      xsettings-theme,
    }:
    {
      noctalia-theme-sync = buildIdrisTool {
        pname = "noctalia-theme-sync";
        runtimeInputs = [
          # From final: after all overlays, nixpkgs replaces coreutils with the
          # stdenv's own build, so prev.coreutils is a different derivation.
          final.coreutils
          prev.dbus
          prev.dconf
          noctalia.noctalia
          xsettings-theme.xsettings-theme
        ];
        meta = {
          description = "Keep GTK and Qt light/dark themes in step with the Noctalia theme mode";
          platforms = prev.lib.platforms.linux;
        };
      };
    };
}
