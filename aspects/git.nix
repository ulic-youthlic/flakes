{ den, lib, ... }:
{
  den.aspects.git =
    { user, ... }:
    let
      identity = user.identity;
      signingKey = identity.signingKey or null;
      credential = user.git.sops or null;
    in
    {
      includes = lib.optional (signingKey != null) den.aspects.gpg;
      nixos.sops.secrets = lib.optionalAttrs (credential != null) {
        ${credential.secret} = {
          owner = user.userName;
          mode = "0400";
        };
      };
      homeManager =
        { osConfig, ... }:
        {
          config = lib.mkMerge [
            {
              programs = {
                git = {
                  enable = true;
                  settings = {
                    alias = {
                      patch = "push rad HEAD:refs/patches";
                      dlog = "-c diff.external=difft log -p --ext-diff";
                      dshow = "-c diff.external=difft show --ext-diff";
                    };
                    user = {
                      inherit (identity) name;
                      email = identity.email.address;
                    };
                    merge.conflictStyle = "zdiff3";
                    difftool.prompt = false;
                    pager.difftool = true;
                  };
                  lfs.enable = true;
                };
                difftastic = {
                  enable = true;
                  git = {
                    enable = true;
                    mode = "difftool";
                  };
                  jujutsu.enable = true;
                };
              };
            }
            (lib.mkIf (signingKey != null) {
              programs.git.signing = {
                signByDefault = true;
                key = signingKey;
                format = "openpgp";
              };
            })
            (lib.mkIf (credential != null) {
              programs.git.settings = {
                # Only `get`: the secret is read-only, so `store` and `erase` would fail on the lock.
                credential.helper = ''!f() { test "$1" = get && exec git credential-store --file=${
                  osConfig.sops.secrets.${credential.secret}.path
                } get; }; f'';
                core.commentChar = ";";
              };
            })
          ];
        };
    };
}
