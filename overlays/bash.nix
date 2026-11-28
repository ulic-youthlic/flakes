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
      meta ? { },
    }:
    final.writeShellApplication {
      inherit
        name
        runtimeInputs
        runtimeEnv
        ;
      text = builtins.readFile ../scripts/${pname}.sh;
      meta = {
        mainProgram = name;
      }
      // meta;
    }
  );
}
