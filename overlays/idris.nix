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
      idrisLibraries ? [ ],
      meta ? { },
      ...
    }@args:
    let
      package = final.idris2Packages.buildIdris (
        removeAttrs args [
          "pname"
          "runtimeInputs"
          "meta"
        ]
        // {
          inherit version;
          idrisLibraries = [ scriptLib ] ++ idrisLibraries;
          ipkgName = pname;
          src = sourceOf (../idris + "/${pname}");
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
