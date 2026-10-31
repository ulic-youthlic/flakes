{
  den.aspects.gui = {
    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        # Zen's content sandbox can't read /run/fonts but allows the same files through /nix/store.
        privateFonts = pkgs.runCommandLocal "private-fonts" { } "ln -s /run/fonts $out";
      in
      {
        config = {
          assertions = [
            {
              # niri, kde and cosmic each bring one.
              assertion =
                lib.count lib.id (
                  with config.services.displayManager;
                  [
                    ly.enable
                    sddm.enable
                    cosmic-greeter.enable
                  ]
                ) <= 1;
              message = "Include only one of niri, kde and cosmic.";
            }
          ];

          environment.systemPackages = with pkgs; [
            fontconfig
          ];

          sops.secrets =
            with lib;
            with builtins;
            pipe ../assets/fonts/dummy [
              readDir
              attrNames
              (flip genAttrs (name: {
                sopsFile = ../assets/fonts/dummy + "/${name}";
                format = "binary";
                path = "/run/fonts/${name}";
                mode = "0444";
              }))
            ];

          fonts = {
            enableDefaultPackages = false;
            packages = with pkgs; [
              source-han-serif
              source-han-sans
              libertinus
              stix-two
              iosevka-bin
              noto-fonts-color-emoji
              noto-fonts-cjk-sans-static
              noto-fonts-cjk-serif-static
              noto-fonts
              nerd-fonts.symbols-only
              iosevka-serif_fixed
              jigmo
              plangothic
            ];
            fontconfig = {
              localConf =
                #xml
                ''
                  <?xml version="1.0"?>
                  <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
                  <fontconfig>
                  <dir>${privateFonts}</dir>
                  </fontconfig>
                '';
              defaultFonts = {
                serif = [
                  "Libertinus Serif"
                  "Source Han Serif SC"
                  "Noto Serif CJK SC"
                  "Jigmo"
                  "Jigmo2"
                  "Jigmo3"
                ];
                sansSerif = [
                  "Source Han Sans SC"
                  "Noto Sans CJK SC"
                  "Noto Sans Symbols"
                ];
                monospace = [
                  "MonoLisa"
                  "Noto Sans Mono CJK SC"
                  "Symbols Nerd Font Mono"
                ];
                emoji = [
                  "Noto Color Emoji"
                ];
              };
              aliases = {
                # GTK's default font, Adwaita Sans, isn't installed and falls back to system-ui.
                system-ui = {
                  # With a weaker binding, Noto Sans Arabic UI still wins for Cantarell and Segoe UI.
                  binding = "strong";
                  prefer = config.fonts.fontconfig.defaultFonts.sansSerif;
                };
                # A last resort, because Plangothic's stray Arabic and Tibetan glyphs would override Noto's.
                sans-serif = {
                  binding = "weak";
                  default = [
                    "Plangothic P1"
                    "Plangothic P2"
                  ];
                };
              };
            };
          };

          services.pulseaudio.enable = false;
          security.rtkit.enable = true;
          services.pipewire = {
            enable = true;
            alsa.enable = true;
            alsa.support32Bit = true;
            pulse.enable = true;
            jack.enable = true;
          };
        };
      };
  };
}
