{ lib, ... }:
{
  den.aspects.mergiraf.homeManager =
    { config, pkgs, ... }:
    let
      mergiraf = config.programs.mergiraf.package;
    in
    {
      programs.mergiraf = {
        enable = true;
        # The built-in git integration sets `* merge=mergiraf` and `conflictStyle = diff3`;
        # the driver and per-language attributes are declared below instead.
        enableGitIntegration = false;
        enableJujutsuIntegration = true;
      };
      programs.git.settings.merge.mergiraf = {
        name = "mergiraf";
        driver = "${lib.getExe mergiraf} merge --git %O %A %B -s %S -x %X -y %Y -p %P -l %L";
      };
      # Replaces the file home-manager renders from `programs.git.attributes`,
      # so those lines are appended here.
      xdg.configFile."git/attributes".source =
        pkgs.runCommandLocal "git-attributes"
          {
            nativeBuildInputs = [ mergiraf ];
            extra = lib.concatLines config.programs.git.attributes;
          }
          ''
            mergiraf languages --gitattributes > $out
            printf %s "$extra" >> $out
          '';
    };
}
