{
  # The account deploy-rs logs in as. Rename it together with sshUser in
  # core/deploy.nix.
  den.aspects.deploy.nixos.users.users.deploy = {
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
