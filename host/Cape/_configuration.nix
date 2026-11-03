{
  pkgs,
  ...
}:
{

  time.timeZone = "America/New_York";

  documentation.enable = false;
  # It needs a channel, which this host doesn't have.
  programs.command-not-found.enable = false;

  programs.vim = {
    enable = true;
    defaultEditor = true;
    package = pkgs.vim-plain;
  };

  environment.systemPackages = with pkgs; [
    nix-output-monitor
    wget
    git
    btop
  ];

  boot.loader.grub = {
    enable = true;
  };
  nix = {
    settings = {
      system-features = [ "gccarch-ivybridge" ];
    };
  };

}
