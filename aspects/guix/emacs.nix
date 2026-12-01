{
  # Only Emacs gets its Guix profile's search paths: exported to the session,
  # the profile's git, bash and grep would shadow NixOS's.
  den.aspects.guix.emacs.homeManager =
    { config, pkgs, ... }:
    let
      profile = "${config.xdg.configHome}/emacs/.guix-profile";
      launch =
        name:
        pkgs.writeShellScriptBin name ''
          GUIX_PROFILE=${profile}
          . "$GUIX_PROFILE/etc/profile"
          exec "$GUIX_PROFILE/bin/${name}" "$@"
        '';
      emacs = launch "emacs";
      emacsclient = launch "emacsclient";
      entry = {
        genericName = "Text Editor";
        comment = "Edit text";
        icon = "${profile}/share/icons/hicolor/scalable/apps/emacs.svg";
        categories = [
          "Development"
          "TextEditor"
        ];
        mimeType = [
          "text/english"
          "text/plain"
          "text/x-makefile"
          "text/x-c++hdr"
          "text/x-c++src"
          "text/x-chdr"
          "text/x-csrc"
          "text/x-java"
          "text/x-moc"
          "text/x-pascal"
          "text/x-tcl"
          "text/x-tex"
          "application/x-shellscript"
          "text/x-c"
          "text/x-c++"
        ];
        startupNotify = true;
        settings.StartupWMClass = "Emacs";
      };
    in
    {
      home.packages = [
        emacs
        emacsclient
      ];
      xdg.desktopEntries = {
        emacs = entry // {
          name = "Emacs";
          exec = "${emacs}/bin/emacs %F";
        };
        emacsclient = entry // {
          name = "Emacs (Client)";
          exec = "${emacsclient}/bin/emacsclient --alternate-editor= --create-frame %F";
        };
      };
    };
}
