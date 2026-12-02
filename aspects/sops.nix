{ inputs, lib, ... }:
{
  den.aspects.sops = {
    nixos = {
      imports = [ inputs.sops-nix.nixosModules.sops ];
      sops = {
        defaultSopsFile = lib.mkDefault ../secrets/tytonidae.yaml;
        gnupg.sshKeyPaths = [ ];
        age = {
          keyFile = "/var/sops/key.txt";
          sshKeyPaths = [ ];
          generateKey = false;
        };
      };
      # Users get their secrets through `owner`, never the key itself.
      systemd.tmpfiles.rules = [ "z /var/sops/key.txt 0400 root root -" ];
    };

    cli.homeManager =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        gpgPinentry = config.services.gpg-agent.pinentry.package;
        pinentry =
          if config.services.gpg-agent.enable && gpgPinentry != null then gpgPinentry else pkgs.pinentry-tty;
      in
      {
        home = {
          packages = with pkgs; [
            sops
            age
            rbw
            # rbw runs `pinentry` from PATH; its config stays mutable, so the Bitwarden email stays out of this repo.
            (writeShellScriptBin "pinentry" ''exec ${lib.getExe pinentry} "$@"'')
          ];
          # The admin key lives only in Bitwarden.
          sessionVariables.SOPS_AGE_KEY_CMD = "rbw get 'sops admin'";
        };
      };
  };
}
