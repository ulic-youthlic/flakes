{
  description = "A simple NixOS flakes";

  outputs =
    { flake-parts, import-tree, ... }@inputs:
    flake-parts.lib.mkFlake { inherit inputs; } (import-tree.matchNot ".*/flake\\.nix" ./.);

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";
    gomod2nix = {
      url = "github:nix-community/gomod2nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixpkgs-patcher = {
      type = "github";
      owner = "gepbird";
      repo = "nixpkgs-patcher";
    };
    nixpkgs-patch-init-plangothic = {
      url = "https://github.com/NixOS/nixpkgs/pull/554912.patch";
      flake = false;
    };
    nixpkgs-patch-fix-wechat = {
      url = "https://github.com/NixOS/nixpkgs/pull/582052.patch";
      flake = false;
    };
    nixpkgs-multiverse = {
      type = "github";
      owner = "fzakaria";
      repo = "nixpkgs-multiverse";
    };

    # Keeps its own nixpkgs, because the lantian cache serves the kernels that
    # overlays.pinned builds against it.
    nix-cachyos-kernel = {
      type = "github";
      owner = "xddxdd";
      repo = "nix-cachyos-kernel";
      ref = "release";
      inputs.flake-parts.follows = "flake-parts";
    };

    home-manager = {
      type = "github";
      owner = "nix-community";
      repo = "home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zen-browser = {
      type = "github";
      owner = "0xc000022070";
      repo = "zen-browser-flake";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        home-manager.follows = "home-manager";
      };
    };

    nix-kdl = {
      type = "github";
      owner = "Lhcfl";
      repo = "nix-kdl";
    };
    niri = {
      type = "github";
      owner = "niri-wm";
      repo = "niri";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    xwayland-satellite = {
      type = "github";
      owner = "Supreeeme";
      repo = "xwayland-satellite";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-hardware = {
      type = "github";
      owner = "NixOS";
      repo = "nixos-hardware";
      ref = "master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    flake-parts = {
      type = "github";
      owner = "hercules-ci";
      repo = "flake-parts";
      inputs."nixpkgs-lib".follows = "nixpkgs";
    };

    sops-nix = {
      type = "github";
      owner = "Mic92";
      repo = "sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      type = "github";
      owner = "nix-community";
      repo = "disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    deploy-rs = {
      type = "github";
      owner = "serokell";
      repo = "deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    treefmt-nix = {
      type = "github";
      owner = "numtide";
      repo = "treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nur = {
      type = "github";
      owner = "nix-community";
      repo = "NUR";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lanzaboote = {
      type = "github";
      owner = "nix-community";
      repo = "lanzaboote";
      ref = "v1.1.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    noctalia = {
      type = "github";
      owner = "noctalia-dev";
      repo = "noctalia-shell";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    spicetify-nix = {
      type = "github";
      owner = "Gerg-L";
      repo = "spicetify-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    helium-nix = {
      type = "github";
      owner = "tomsch";
      repo = "helium-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    fcitx5-vinput = {
      type = "github";
      owner = "xifan2333";
      repo = "fcitx5-vinput";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    catppuccin = {
      type = "github";
      owner = "catppuccin";
      repo = "nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    import-tree = {
      type = "github";
      owner = "denful";
      repo = "import-tree";
    };

    den = {
      type = "github";
      owner = "denful";
      repo = "den";
    };

    den-overlays = {
      type = "github";
      owner = "ulic-youthlic";
      repo = "den-overlays";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
      };
    };

    StarryNix-Derivations = {
      type = "github";
      owner = "StarryReverie";
      repo = "StarryNix-Derivations";
      inputs = {
        flake-parts.follows = "flake-parts";
      };
    };

    # Source only: overlays/idris.nix takes the matching Idris2 and LSP-lib
    # commits from its flake.lock.
    idris2-lsp = {
      type = "github";
      owner = "idris-community";
      repo = "idris2-lsp";
      flake = false;
    };
  };
}
