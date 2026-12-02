{ den, ... }:
{
  den.users.david = {
    identity = {
      name = "ulic-youthlic";
      email = {
        name = "ulic-youthlic";
        address = "ulic.youthlic@gmail.com";
        aliases = [ "ulic.youthlic+nixpkgs@gmail.com" ];
        flavor = "gmail.com";
        realName = "youthlic";
      };
      signingKey = "C6FCBD7F49E1CBBABD6661F7FC02063F04331A95";
    };
    email.accounts = {
      youthlic146 = {
        address = "youthlic146@gmail.com";
        flavor = "gmail.com";
        realName = "youthlic";
      };
      moqixianli = {
        address = "moqixianli@gmail.com";
        flavor = "gmail.com";
        realName = "youthlic";
      };
      youthlic = {
        address = "youthlic@outlook.com";
        flavor = "outlook.office365.com";
        realName = "youthlic";
      };
      Showoff6558 = {
        address = "Showoff6558@outlook.com";
        flavor = "outlook.office365.com";
        realName = "Showoff6558";
      };
    };
    git.sops = {
      secret = "git-credential";
      path = "/home/david/.config/sops-nix/secrets/git-credential";
    };
    awscli.sops = {
      secret = "awscli";
      path = "/home/david/.config/sops-nix/secrets/awscli";
    };
    openssh = {
      settings =
        let
          forge = {
            IdentityFile = "~/.ssh/id_ed25519_tytonidae";
            IdentitiesOnly = "yes";
            AddKeysToAgent = "yes";
          };
        in
        {
          "github.com" = forge;
          "forgejo.youthlic.social" = forge;
          "tangled.org" = forge;
        };
      sops = {
        keys = {
          tytonidae = {
            secret = "ssh-private-key/tytonidae";
            path = "/home/david/.ssh/id_ed25519_tytonidae";
          };
          cape = {
            secret = "ssh-private-key/cape";
            path = "/home/david/.ssh/id_ed25519_cape";
          };
          deploy = {
            secret = "ssh-private-key/deploy";
            path = "/home/david/.ssh/id_ed25519_deploy";
          };
        };
        config = {
          secret = "ssh-config";
          path = "/home/david/.config/sops-nix/secrets/ssh-config";
          format = "yaml";
          sopsFile = ../secrets/ssh-config.yaml;
        };
      };
    };
    radicle = {
      alias = "youthlic";
      uri = {
        rad.browser = {
          enable = true;
          preferredNode = "iris.radicle.xyz";
        };
        web-rad = {
          browser = "zen-twilight.desktop";
          enable = true;
        };
      };
    };
  };

  den.aspects.david = {
    includes = with den.aspects; [
      alacritty
      pointerCursor
      ghostty
      helix
      mpv
      openssh.client
      wallpaper
      zed
      zen-browser
      helium
      git
      gh
      gpg
      jujutsu
      mergiraf
      thunderbird
      xdg-dirs
      atuin
      bash
      direnv
      eza
      fish
      fastfetch
      fzf
      less
      starship
      yazi
      zoxide
      cli-tools
      sops.cli
    ];
    nixos =
      { lib, pkgs, ... }:
      {
        users.users.david = {
          isNormalUser = true;
          description = "david";
          extraGroups = [
            "networkmanager"
            "libvirtd"
            "wheel"
            "video"
            "input"
          ];
          shell = pkgs.fish;
        };
        programs.fish.enable = lib.mkDefault true;
      };
    homeManager =
      { pkgs, ... }:
      {
        services.mpris-proxy.enable = true;
        home.packages = with pkgs; [
          tealdeer
          qq
          scrcpy
          gitoxide
          ast-grep
        ];
      };
  };
}
