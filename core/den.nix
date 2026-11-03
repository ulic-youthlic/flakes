{ inputs, lib, ... }:
{
  imports = [ inputs.den.flakeModules.default ];

  options.den.users = lib.mkOption {
    type = lib.types.lazyAttrsOf lib.types.raw;
    default = { };
    description = "Named user records for hosts to select and override.";
  };

  config = {
    den.schema.user.classes = lib.mkDefault [ "homeManager" ];

    den.schema.hm-host.includes = [
      {
        # den applies hm-host includes at host scope and again per user, so the
        # key makes the module system import this once.
        nixos.imports = [
          {
            key = "youthlic:home-manager-settings";
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              backupFileExtension = "backup";
              overwriteBackup = true;
            };
          }
        ];
      }
    ];

    den.schema.host =
      { config, lib, ... }:
      {
        # Builds NixOS hosts from the patched nixpkgs. mkDefault lets a host set
        # its own, because two definitions of this raw option can't merge.
        instantiate = lib.mkIf (config.class == "nixos") (
          lib.mkDefault (
            args:
            inputs.nixpkgs-patcher.lib.nixosSystem (
              args
              // {
                nixpkgsPatcher = {
                  inherit inputs;
                  inherit (config) system;
                };
              }
            )
          )
        );
      };
  };
}
