{ ... }: {
  systemd.network = {
    enable = true;
    wait-online.enable = false;
    links = {
      "10-eno2" = {
        matchConfig = {
          Path = "pci-0000:00:1f.6";
        };
        linkConfig = {
          Name = "eno2";
        };
      };
      "10-wlan0" = {
        matchConfig = {
          Path = "pci-0000:00:14.3";
        };
        linkConfig = {
          Name = "wlan0";
        };
      };
    };
    netdevs = {
      "20-br0" = {
        netdevConfig = {
          Kind = "bridge";
          Name = "br0";
        };
      };
    };
    networks = {
      "20-br0" = {
        networkConfig = {
          DHCP = "yes";
          IPv6AcceptRA = true;

          IPMasquerade = "yes";
          IPv4Forwarding = "yes";
        };
        linkConfig = {
          RequiredForOnline = "routable";
        };
        matchConfig = {
          Name = "br0";
        };
      };
      "20-eno2" = {
        matchConfig = {
          Name = "eno2";
        };
        networkConfig = {
          Bridge = "br0";
        };
      };
    };
  };

  services.resolved.settings.Resolve.LLMNR = false;
  networking = {
    networkmanager.enable = false;
    useDHCP = false;

    wireless.iwd = {
      enable = true;
      settings = {
        IPv6 = {
          Enabled = true;
        };
        General = {
          EnableNetworkConfiguration = true;
        };
        Settings = {
          AutoConnect = true;
        };
        Network = {
          EnableIPv6 = true;
          NameResolvingService = "systemd";
        };
      };
    };
  };
}
