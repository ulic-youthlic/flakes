{
  pkgs,
  ...
}:
{

  time.timeZone = "Asia/Shanghai";

  services.printing.enable = true;

  environment.systemPackages = with pkgs; [
    radicle-desktop
    nix-output-monitor
    wget
    git
    vim-full

    btop
    localsend
    zulip
    wechat
  ];

  boot = {
    kernelPackages = pkgs.linuxKernel.packages.linux_zen;
    loader.systemd-boot.enable = true;
    loader.efi.canTouchEfiVariables = true;
    kernelParams = [ "i915.enable_guc=2" ];
  };
  nix = {
    settings = {
      system-features = [ "gccarch-skylake" ];
    };
  };
  hardware = {
    graphics.package = pkgs.mesa;
    intelgpu = {
      vaapiDriver = "intel-vaapi-driver";
      enableHybridCodec = true;
    };
  };

}
