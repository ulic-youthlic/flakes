{ den, inputs, ... }:
{
  den.aspects.noctalia = {
    includes = [ den.aspects.wallpaper ];
    homeManager =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        themeSync = pkgs.noctalia-theme-sync;
      in
      {
        # Keyed so a second import into the same home is deduplicated.
        imports = [
          {
            key = "inputs:noctalia/homeModules.default";
            imports = [ inputs.noctalia.homeModules.default ];
          }
        ];
        config.programs.noctalia = {
          enable = true;
          # The module would use the flake's own build.
          package = pkgs.noctalia;
          # For `brightness.enable_ddcutil` in noctalia-config.toml.
          extraPackages = [ pkgs.ddcutil ];
          systemd.enable = true;
          settings = lib.recursiveUpdate (fromTOML (builtins.readFile ./noctalia-config.toml)) {
            shell.avatar_path = "${config.home.homeDirectory}/.face";
            wallpaper.directory = "${config.home.homeDirectory}/pic/wallpapers";

            # `started` covers login, because Noctalia's first resolved mode
            # doesn't fire theme_mode_changed.
            hooks = {
              theme_mode_changed = "${lib.getExe themeSync}";
              started = "${lib.getExe themeSync}";
            };
          };
        };
      };
  };
}
