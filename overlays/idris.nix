{ inputs, denOverlay, ... }:
{
  # nixpkgs' recipes, built from the Idris2 and LSP-lib commits that
  # idris2-lsp's flake.lock pins, because idris2-lsp only builds against those.
  den.overlays.idris2 =
    { final, prev }:
    let
      lock = final.lib.importJSON "${inputs.idris2-lsp}/flake.lock";
      locked = name: builtins.fetchTree lock.nodes.${lock.nodes.root.inputs.${name}}.locked;
      sources = {
        Idris2 = locked "idris";
        LSP-lib = locked "lspLib";
        idris2-lsp = inputs.idris2-lsp;
      };
      # The recipes fetch each of these repositories with one call.
      fetchFromGitHub = { repo, ... }: sources.${repo};
      date = inputs.idris2-lsp.lastModifiedDate;
    in
    {
      idris2 = prev.idris2.override { inherit fetchFromGitHub; };
      idris2Packages = prev.idris2Packages // {
        idris2Lsp = (prev.idris2Packages.idris2Lsp.override { inherit fetchFromGitHub; }).overrideAttrs {
          version = "${builtins.substring 0 4 date}-${builtins.substring 4 2 date}-${builtins.substring 6 2 date}";
          # src changes through the fetchFromGitHub override, which this check
          # can't see.
          __intentionallyOverridingVersion = true;
        };
      };
    };

  # Builds idris/<pname>/<pname>.ipkg, with idris/script-lib available to it.
  # The wrapper is a derivation of its own, so changing its arguments doesn't
  # recompile the program, and tests can run `passthru.unwrapped` with their
  # own commands on PATH. `installCheck` has the attributes, such as
  # installCheckPhase, of a check of the program itself, which then runs only
  # when the program changes, not when the wrapper's arguments do.
  den.overlays.buildIdrisTool = denOverlay.lib.inject (
    { final }:
    let
      inherit (final) lib;
      sourceOf =
        dir:
        lib.fileset.toSource {
          root = dir;
          fileset = dir;
        };
      scriptLib =
        (final.idris2Packages.buildIdris {
          ipkgName = "script-lib";
          version = "0.1.0";
          src = sourceOf ../idris/script-lib;
          idrisLibraries = [ ];
        }).library
          { };
    in
    {
      pname,
      version ? "0.1.0",
      runtimeInputs ? [ ],
      makeWrapperArgs ? [ ],
      idrisLibraries ? [ ],
      meta ? { },
      installCheck ? null,
      ...
    }@args:
    let
      built =
        (final.idris2Packages.buildIdris (
          removeAttrs args [
            "pname"
            "runtimeInputs"
            "makeWrapperArgs"
            "meta"
            "installCheck"
          ]
          // {
            inherit version;
            idrisLibraries = [ scriptLib ] ++ idrisLibraries;
            ipkgName = pname;
            src = sourceOf (../idris + "/${pname}");
          }
        )).executable;
      unwrapped =
        if installCheck == null then
          built
        else
          built.overrideAttrs ({ doInstallCheck = true; } // installCheck);
      wrapperArgs =
        lib.optionals (runtimeInputs != [ ]) [
          "--prefix"
          "PATH"
          ":"
          (lib.makeBinPath runtimeInputs)
        ]
        ++ makeWrapperArgs;
      meta' = {
        mainProgram = pname;
      }
      // meta;
    in
    if wrapperArgs == [ ] then
      unwrapped.overrideAttrs (old: {
        meta = meta';
        passthru = (old.passthru or { }) // {
          inherit unwrapped;
        };
      })
    else
      final.stdenv.mkDerivation {
        inherit pname version;
        dontUnpack = true;
        nativeBuildInputs = [ final.makeBinaryWrapper ];
        installPhase = ''
          runHook preInstall
          makeBinaryWrapper ${unwrapped}/bin/${pname} $out/bin/${pname} ${lib.escapeShellArgs wrapperArgs}
          runHook postInstall
        '';
        passthru = { inherit unwrapped; };
        meta = meta';
      }
  );
}
