{ denOverlay, ... }:
{
  # Builds scripts/<pname>.sh with writeShellApplication, so the script holds
  # only its body.
  den.overlays.buildBashTool = denOverlay.lib.inject (
    { final }:
    {
      pname,
      # The executable's name, for a script that stands in for another program.
      name ? pname,
      runtimeInputs ? [ ],
      runtimeEnv ? null,
      # Replaces each @token@ in the body.
      substitutions ? { },
      meta ? { },
    }:
    let
      keys = builtins.attrNames substitutions;
      text = final.lib.replaceStrings (map (k: "@${k}@") keys) (map (
        k: builtins.toString substitutions.${k}
      ) keys) (builtins.readFile ../scripts/${pname}.sh);
    in
    final.writeShellApplication {
      inherit
        name
        runtimeInputs
        runtimeEnv
        text
        ;
      meta = {
        mainProgram = name;
      }
      // meta;
    }
  );
}
