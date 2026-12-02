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
    };
    homeManager = {
      imports = [ inputs.sops-nix.homeManagerModules.sops ];
      sops = {
        age = {
          keyFile = "/var/sops/key.txt";
          generateKey = false;
        };
        defaultSopsFile = ../secrets/general.yaml;
      };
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
