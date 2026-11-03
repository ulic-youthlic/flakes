{
  # Include per user, because only the including user joins libvirtd and kvm.
  den.aspects.kvm = {
    nixos =
      { pkgs, user, ... }:
      {
        environment.systemPackages = with pkgs; [
          quickemu
        ];
        programs.virt-manager = {
          enable = true;
        };
        users.groups.libvirtd.members = [ user.userName ];
        users.groups.kvm.members = [ user.userName ];
        virtualisation = {
          libvirtd = {
            enable = true;
            qemu = {
              runAsRoot = true;
              swtpm.enable = true;
              vhostUserPackages = with pkgs; [ virtiofsd ];
            };
          };
          spiceUSBRedirection = {
            enable = true;
          };
        };
      };
    homeManager.dconf = {
      settings = {
        "org/virt-manager/virt-manager/connections" = {
          autoconnect = [ "qemu:///system" ];
          uris = [ "qemu:///system" ];
        };
      };
    };
  };
}
