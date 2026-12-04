{
  # Builds scripts/<pname>.sh with writeShellApplication, so the script holds
  # only its body.
  den.overlayArgs.buildBashTool =
    { prev }:
    {
      pname,
      # The executable's name, for a script that stands in for another program.
      name ? pname,
      runtimeInputs ? [ ],
      runtimeEnv ? null,
      meta ? { },
    }:
    prev.writeShellApplication {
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
    };
}
