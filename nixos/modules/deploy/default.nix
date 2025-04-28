{
  config,
  lib,
  ...
}: let
  cfg = config.youthlic.users.deploy;
in {
  options = {
    youthlic.users.deploy = {
      enable = lib.mkEnableOption "deploy";
    };
  };
  config = lib.mkIf cfg.enable {
    users.users.deploy = {
      isNormalUser = true;
      hashedPassword = "***REMOVED***";
      home = "/home/deploy";
      extraGroups = [
        "wheel"
        "nix"
      ];
      openssh.authorizedKeys.keyFiles = [
        ./id_ed25519_deploy.pub
      ];
    };
  };
}
