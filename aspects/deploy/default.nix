{
  # The account deploy-rs logs in as. Rename it together with sshUser in
  # core/deploy.nix.
  den.aspects.deploy.nixos =
    { config, ... }:
    {
      sops.secrets."passwd/deploy".neededForUsers = true;
      users.users.deploy = {
        isNormalUser = true;
        hashedPasswordFile = config.sops.secrets."passwd/deploy".path;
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
