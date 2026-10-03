{ den, ... }:
{
  den.aspects.david = {
    includes = with den.aspects; [
      dev.git
      dev.gpg
      dev.helix
      dev.jujutsu
      home.xdg-dirs
      shell.atuin
      shell.bash
      shell.direnv
      shell.eza
      shell.fish
      shell.fzf
      shell.starship
      shell.yazi
      shell.zoxide
    ];
    nixos =
      { lib, pkgs, ... }:
      {
        users.users.david = {
          initialHashedPassword = "***REMOVED***";
          isNormalUser = true;
          description = "david";
          extraGroups = [
            "networkmanager"
            "libvirtd"
            "wheel"
            "video"
            "input"
          ];
          shell = pkgs.fish;
        };
        programs.fish.enable = lib.mkDefault true;
      };
    homeManager.imports = [ ../_legacy/home/david/modules ];
  };
}
