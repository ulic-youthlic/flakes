{ den, ... }:
{
  den.users.alice = {
    identity = {
      name = "ulic-youthlic";
      email.address = "ulic.youthlic@gmail.com";
    };
  };

  den.aspects.alice = {
    includes = with den.aspects; [
      git
      gpg
      openssh.client
      xdg-dirs
      atuin
      bash
      direnv
      fish
      starship
      cli-tools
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
  };
}
