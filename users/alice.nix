{ den, ... }:
{
  den.aspects.alice = {
    includes = with den.aspects; [
      dev.git
      dev.gpg
      home.xdg-dirs
      shell.atuin
      shell.bash
      shell.direnv
      shell.fish
      shell.starship
    ];
    nixos =
      { lib, pkgs, ... }:
      {
        users.users.alice = {
          initialHashedPassword = "***REMOVED***";
          isNormalUser = true;
          description = "alice";
          extraGroups = [
            "networkmanager"
            "libvirtd"
            "wheel"
            "video"
          ];
          shell = pkgs.fish;
        };
        programs.fish.enable = lib.mkDefault true;
      };
    homeManager.imports = [ ../_legacy/home/alice/modules ];
  };
}
