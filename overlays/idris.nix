{ denOverlay, ... }:
{
  # Builds idris/<pname>/<pname>.ipkg.
  den.overlays.buildIdrisTool = denOverlay.lib.inject (
    { final }:
    {
      pname,
      version ? "0.1.0",
      runtimeInputs ? [ ],
      idrisLibraries ? [ ],
      meta ? { },
      ...
    }@args:
    let
      inherit (final) lib;
      dir = ../idris + "/${pname}";
      package = final.idris2Packages.buildIdris (
        removeAttrs args [
          "pname"
          "runtimeInputs"
          "meta"
        ]
        // {
          inherit version idrisLibraries;
          ipkgName = pname;
          src = lib.fileset.toSource {
            root = dir;
            fileset = dir;
          };
        }
      );
    in
    package.executable.overrideAttrs {
      postFixup = lib.optionalString (runtimeInputs != [ ]) ''
        wrapProgram $out/bin/${pname} --prefix PATH : ${lib.makeBinPath runtimeInputs}
      '';
      meta = {
        mainProgram = pname;
      }
      // meta;
    }
  );
}
