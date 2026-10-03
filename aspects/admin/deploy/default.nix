{
  # Account deploy-rs logs in as; core/deploy.nix includes it on hosts
  # with deploy.enable.
  den.aspects.admin.deploy.nixos.users.users.deploy = {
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
}
