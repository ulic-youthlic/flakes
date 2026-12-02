{ den, ... }:
{
  den.aspects.rustypaste-cli =
    { user, ... }:
    let
      cfg = user.rustypaste-cli;
    in
    {
      includes = [ den.aspects.sops ];
      nixos =
        { config, ... }:
        {
          sops = {
            secrets = {
              ${cfg.sops.auth.secret}.sopsFile = ../secrets/shared.yaml;
              ${cfg.sops.delete.secret}.sopsFile = ../secrets/shared.yaml;
            };
            templates."rustypaste-config.toml" = {
              owner = user.userName;
              content = ''
                [server]
                address = ${builtins.toJSON cfg.url}
                auth_token = "${config.sops.placeholder.${cfg.sops.auth.secret}}"
                delete_token = "${config.sops.placeholder.${cfg.sops.delete.secret}}"

                [paste]
                oneshot = false

                [style]
                prettify = true
              '';
            };
          };
        };
      homeManager =
        {
          config,
          osConfig,
          pkgs,
          ...
        }:
        {
          home.packages = [ pkgs.rustypaste-cli ];
          xdg.configFile."rustypaste/config.toml" = {
            source = config.lib.file.mkOutOfStoreSymlink osConfig.sops.templates."rustypaste-config.toml".path;
            # Replaces the link the home-manager sops module used to own.
            force = true;
          };
        };
    };
}
