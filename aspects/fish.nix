{
  den.aspects.fish.homeManager = {
    catppuccin.fish.flavor = "mocha";
    programs = {
      fish = {
        enable = true;
        preferAbbrs = true;
        interactiveShellInit = ''
          fish_vi_key_bindings
        '';
        functions = {
          __fish_command_not_found_handler = {
            body = "__fish_default_command_not_found_handler $argv[1]";
            onEvent = "fish_command_not_found";
          };
          fish_greeting = {
            body = "";
          };
          nani = {
            body =
              # fish
              ''
                for command in $argv
                    echo "$command:"
                    for path in $(which --all "$command" 2>/dev/null)
                        realpath $path
                    end
                end
              '';
          };
        };
      };
    };
  };
}
