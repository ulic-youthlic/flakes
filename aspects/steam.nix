{
  den.aspects.steam.xdg-mime = {
    "x-scheme-handler/steam" = [ "steam.desktop" ];
    "x-scheme-handler/steamlink" = [ "steam.desktop" ];
  };

  den.aspects.steam.nixos =
    { pkgs, ... }:
    {
      hardware.graphics.enable32Bit = true;
      environment.systemPackages = with pkgs; [
        gamescope
      ];
      programs.steam = {
        enable = true;
        remotePlay.openFirewall = true;
        dedicatedServer.openFirewall = true;
        localNetworkGameTransfers.openFirewall = true;
      };
    };
}
