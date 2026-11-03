{
  # nixpkgs' perlless profile without system.forbiddenDependenciesRegexes,
  # because desktop apps such as xdg-utils and steam still depend on perl.
  den.aspects.perlless.nixos =
    { pkgs, ... }:
    {
      system.etc.overlay.enable = true;
      # The first switch would hide the old /etc's state, such as shadow, SSH
      # host keys and machine-id, under an empty upper layer.
      system.preSwitchChecks.etcOverlayUpper = ''
        if [ "$2" != dry-activate ] && ! ${pkgs.util-linux}/bin/mountpoint -q /etc && [ ! -e /.rw-etc/upper/shadow ]; then
          echo "/etc is not an overlay yet: copy its state to /.rw-etc/upper first" >&2
          exit 1
        fi
      '';
      services.userborn.enable = true;
      system.tools.nixos-generate-config.enable = false;
      programs.command-not-found.enable = false;
      # The default list without perl.
      environment.defaultPackages = builtins.attrValues {
        inherit (pkgs)
          rsync
          strace
          ;
      };
    };
}
