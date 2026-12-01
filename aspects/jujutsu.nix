{ den, lib, ... }:
{
  den.aspects.jujutsu =
    { user, ... }:
    let
      identity = user.identity;
      signingKey = identity.signingKey or null;
    in
    {
      includes = lib.optional (signingKey != null) den.aspects.gpg;
      homeManager =
        { pkgs, ... }:
        {
          config = lib.mkMerge [
            {
              home.packages = [
                pkgs.watchman
              ];
              programs.jujutsu = {
                enable = true;
                settings = {
                  "$schema" = "https://jj-vcs.github.io/jj/latest/config-schema.json";
                  user = {
                    inherit (identity) name;
                    email = identity.email.address;
                  };
                  aliases = {
                    dlog = [
                      "log"
                      "-r"
                    ];
                    l = [
                      "log"
                      "-r"
                      "(trunk()..@):: | (trunk()..@)-"
                    ];
                    fresh = [
                      "new"
                      "trunk()"
                    ];
                  };
                  snapshot = {
                    max-new-file-size = 0;
                  };
                  fsmonitor = {
                    backend = "watchman";
                    watchman.register-snapshot-trigger = false;
                  };
                  ui = {
                    movement.edit = true;
                    graph.style = "curved";
                    show-cryptographic-signatures = true;
                    default-command = "l";
                  };
                  diff.color-words.conflict = "pair";
                  templates = {
                    log = ''
                      builtin_log_compact_full_description
                    '';
                  };
                  template-aliases = {
                    "format_short_signature(signature)" = "signature";
                  };
                  revsets = {
                    bookmark-advance-to = "closest_pushable(@)";
                  };
                  revset-aliases = {
                    "closest_pushable(to)" =
                      "heads(::to & mutable() & ~description(exact:\"\") & (~empty() | merges()))";
                    "desc(x)" = "description(substring-i:x)";
                    "pending()" = ".. ~ ::tags() ~ ::remote_bookmarks() ~ @ ~ private()";
                    "private()" = ''
                      description(glob:'wip:*') |
                      description(glob:'private:*') |
                      description(glob:'WIP:*') |
                      description(glob:'PRIVATE:*') |
                      conflicts() |
                      (empty() ~ merges()) |
                      description(substring-i:"DO NOT NAIL")
                    '';
                  };
                  git = {
                    abandon-unreachable-commits = false;
                    private-commits = "private()";
                  };
                };
              };
            }
            (lib.mkIf (signingKey != null) {
              programs.jujutsu.settings = {
                revsets.git-sign-on-push = "~signed() & mine()";
                signing = {
                  key = signingKey;
                  behavior = "drop";
                  backend = "gpg";
                };
              };
            })
          ];
        };
    };
}
