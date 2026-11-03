{
  den.aspects.containers = {
    nixos =
      {
        host,
        lib,
        ...
      }:
      let
        cfg = host.containers;
      in
      {
        # Each container runs one service managed from the host, so it needs no
        # documentation, command-not-found or Nix.
        options.containers = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              config.config = {
                documentation.enable = false;
                programs.command-not-found.enable = false;
                nix.enable = false;
              };
            }
          );
        };

        config.networking = {
          bridges."${cfg.bridgeName}".interfaces = [
          ];
          interfaces."${cfg.bridgeName}" = {
            useDHCP = true;
            ipv4.addresses = [
              {
                address = cfg.gateway;
                inherit (cfg) prefixLength;
              }
            ];
          };
          nat = {
            enable = true;
            internalInterfaces = [
              cfg.bridgeName
              "ve-+"
              "vb-+"
            ];
            externalInterface = cfg.interface;
          };
        };
      };
  };
}
