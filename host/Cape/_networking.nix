{ ... }: {
  systemd.network = {
    enable = true;
    wait-online.enable = true;
    networks = {
      "ens3" = {
        matchConfig.Name = "ens3";
        networkConfig = {
          DHCP = "yes";
          IPv6AcceptRA = true;
        };
      };
    };
  };

  services.resolved.settings.Resolve.LLMNR = false;
  networking = {
    networkmanager.enable = false;
    useNetworkd = true;
    useDHCP = false;
    firewall.enable = true;
  };
}
