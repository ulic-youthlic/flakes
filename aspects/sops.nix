{ inputs, lib, ... }:
{
  den.aspects.sops = {
    nixos = {
      imports = [ inputs.sops-nix.nixosModules.sops ];
      sops = {
        defaultSopsFile = lib.mkDefault ../secrets/general.yaml;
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
      { pkgs, ... }:
      {
        home = {
          packages = with pkgs; [
            sops
            age
          ];
          sessionVariables.SOPS_AGE_KEY_FILE = "/var/sops/key.txt";
        };
      };
  };
}
