{ pkgs, ... }:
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
  };

  users.mutableUsers = false;
  programs.fish.enable = true;
  users.users.alice.shell = pkgs.fish;
  users.users.alice.openssh.authorizedKeys.keyFiles = [
    ./cape.pub
  ];
}
