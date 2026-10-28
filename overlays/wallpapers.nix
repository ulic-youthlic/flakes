{
  den.overlays.wallpapers =
    { prev }:
    let
      inherit (prev) runCommandLocal;
    in
    {
      wallpapers =
        runCommandLocal "wallpapers" { } # bash
          ''
            mkdir -p $out

            cp ${./../assets/wallpaper/01.avif} $out/01.avif
          '';
    };
}
