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

  # Builds idris/<pname>/<pname>.ipkg with idris/script-lib. The wrapper is a
  # derivation of its own, so changing its arguments neither recompiles the
  # program nor reruns `installCheck`, the attributes of a check of the
  # program itself. idris/<pname>/<pname>.1.md, in Markdown with lowdown's
  # man metadata, becomes the man page.
  den.overlays.buildIdrisTool = denOverlay.lib.inject (
    { final }:
    let
      inherit (final) lib;
      # Without the Markdown, so that editing a manual doesn't recompile the
      # program, and check it again.
      sourceOf =
        dir:
        lib.fileset.toSource {
          root = dir;
          fileset = lib.fileset.difference dir (lib.fileset.fileFilter (file: file.hasExt "md") dir);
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
      manualSource = ../idris + "/${pname}/${pname}.1.md";
      manual =
        if builtins.pathExists manualSource then
          final.runCommand "${pname}-manual"
            {
              nativeBuildInputs = [
                final.lowdown
                final.mandoc
              ];
            }
            ''
              mkdir -p $out/share/man/man1
              # Without smart typography, which would turn the -- of options
              # into a dash.
              lowdown -s -tman --out-no-smarty ${manualSource} -o $out/share/man/man1/${pname}.1
              mandoc -T lint -W error $out/share/man/man1/${pname}.1
            ''
        else
          null;
    in
    if wrapperArgs == [ ] && manual == null then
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
          ${
            if wrapperArgs == [ ] then
              "mkdir -p $out/bin && ln -s ${unwrapped}/bin/${pname} $out/bin/${pname}"
            else
              "makeBinaryWrapper ${unwrapped}/bin/${pname} $out/bin/${pname} ${lib.escapeShellArgs wrapperArgs}"
          }
          ${lib.optionalString (manual != null) ''
            mkdir -p $out/share/man/man1
            ln -s ${manual}/share/man/man1/${pname}.1 $out/share/man/man1/${pname}.1
          ''}
          runHook postInstall
        '';
        passthru = { inherit unwrapped manual; };
        meta = meta';
      }
  );
}
