{
  den.aspects.awscli = {
    nixos =
      { user, ... }:
      {
        sops.secrets.${user.awscli.sops.secret} = {
          owner = user.userName;
          mode = "0400";
        };
      };
    homeManager =
      {
        lib,
        osConfig,
        pkgs,
        user,
        ...
      }:
      let
        cfg = user.awscli;
      in
      {
        programs.awscli = {
          enable = true;
          credentials = {
            default = {
              credential_process = "${lib.getExe' pkgs.uutils-coreutils-noprefix "cat"} ${
                osConfig.sops.secrets.${cfg.sops.secret}.path
              }";
            };
          };
          settings = {
            default = {
              region = "garage";
              endpoint_url = cfg.endpoint;
            };
          };
        };
      };
  };
}
