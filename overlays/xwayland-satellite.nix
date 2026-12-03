{ inputs, ... }:
{
  den.overlays.xwayland-satellite =
    { final, prev }:
    let
      upstream = (inputs.xwayland-satellite.overlays.default final prev).xwayland-satellite;
    in
    {
      xwayland-satellite = upstream.overrideAttrs (old: {
        patches = old.patches or [ ] ++ [
          # sd-notify 0.5 dropped notify()'s first argument; the systemd feature no longer builds.
          # https://github.com/Supreeeme/xwayland-satellite/pull/570
          # Remove once merged: the patch then fails to apply.
          (final.fetchpatch2 {
            url = "https://github.com/Supreeeme/xwayland-satellite/commit/221007fdfcf31de3995257d13675603bbb2db302.patch";
            hash = "sha256-3c2JvNk41dp3aenQQ96DlSX0X9Ua4tZD8401YWm+C6Y=";
          })
        ];
      });
    };
}
