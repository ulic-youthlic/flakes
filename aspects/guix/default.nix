{
  den.aspects.guix.nixos =
    { lib, options, ... }:
    {
      services.guix = {
        enable = true;
        gc = {
          enable = true;
          dates = "weekly";
          extraArgs = [ "--delete-generations=1m" ];
        };
        substituters.urls = [
          # "https://mirror.sjtu.edu.cn/guix/"
        ]
        ++ options.services.guix.substituters.urls.default;
      };

      environment = {
        # The module's ${XDG_CONFIG_HOME}/guix/current expands to
        # /guix/current: XDG_CONFIG_HOME is unset at login.
        profiles = lib.mkBefore [ "$HOME/.config/guix/current" ];
        # Guix's git has no default CA bundle; NixOS's git already uses this.
        sessionVariables.GIT_SSL_CAINFO = "/etc/ssl/certs/ca-certificates.crt";
      };
    };
}
