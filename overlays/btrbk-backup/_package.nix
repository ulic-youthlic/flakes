{
  lib,
  buildIdrisTool,
  writeText,
  btrbk,
  btrfs-progs,
  coreutils,
  cryptsetup,
  psmisc,
  systemd,
  util-linux,
  # The host's settings, as idris/btrbk-backup/src/Config.idr reads them.
  # Without them, the tool needs --config.
  settings ? null,
}:
let
  tool = buildIdrisTool {
    pname = "btrbk-backup";
    runtimeInputs = [
      btrbk
      btrfs-progs
      coreutils
      cryptsetup
      psmisc
      systemd
      util-linux
    ];
    makeWrapperArgs = lib.optionals (settings != null) [
      "--add-flags"
      "--config ${writeText "btrbk-backup.json" (builtins.toJSON settings)}"
    ];
    meta = {
      description = "Back up btrfs subvolumes to an encrypted disk with btrbk";
      # script-lib's Script.File uses the open(2) flags and struct layouts of
      # x86-64 Linux with glibc.
      platforms = [ "x86_64-linux" ];
    };
    installCheck = {
      nativeInstallCheckInputs = [ util-linux ];
      installCheckPhase = ''
        runHook preInstallCheck
        bash ${./tests.sh} $out/bin/btrbk-backup
        runHook postInstallCheck
      '';
    };
  };
  # The subvolumes whose names btrbk reads as a snapshot's, as
  # btrbk_timestamp_match in btrbk's source does.
  snapshotNamed = lib.filter (
    name: builtins.match ".+[.][0-9]{8}(T[0-9]{4}([0-9]{2}(Z|[+-][0-9]{4}))?)?(_[0-9]+)?" name != null
  ) (lib.optionals (settings != null) settings.subvolumes);
in
# systemd-cryptsetup opens the mapping as /dev/mapper/<name>, whatever path
# the tool expects.
assert lib.assertMsg (
  settings == null || dirOf settings.mapper == "/dev/mapper"
) "btrbk-backup: settings.mapper must be /dev/mapper/<name>, not ${settings.mapper}";
assert lib.assertMsg (settings == null || settings.snapshotDir != settings.volume)
  "btrbk-backup: settings.snapshotDir must not be the volume ${settings.volume}, as btrbk would take any subvolume there named <subvolume>.<timestamp>, even a writable one, for a snapshot that it may delete";
assert lib.assertMsg (snapshotNamed == [ ])
  "btrbk-backup: subvolumes ${lib.concatStringsSep ", " snapshotNamed} are named like btrbk's snapshots, <name>.<YYYYMMDD>[Thhmm[ss(Z|±hhmm)]][_N], so btrbk could take them for snapshots, and delete them";
# The tool loads the settings before it shows the usage, so this refuses at
# build time what every command would refuse to load, `close` included.
tool.overrideAttrs (
  lib.optionalAttrs (settings != null) {
    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      $out/bin/btrbk-backup --help >/dev/null
      runHook postInstallCheck
    '';
  }
)
