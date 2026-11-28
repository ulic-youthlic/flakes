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
    # On the program itself, so that changing the settings doesn't run them
    # again. The tests give `btrbk list config` to the real btrbk.
    installCheck = {
      nativeInstallCheckInputs = [
        btrbk
        util-linux
      ];
      installCheckPhase = ''
        runHook preInstallCheck
        bash ${./tests.sh} $out/bin/btrbk-backup
        runHook postInstallCheck
      '';
    };
  };
  # The subvolumes whose names btrbk reads as a snapshot's, <name>.<timestamp>
  # (btrbk_timestamp_match in btrbk's source). In the snapshot directory,
  # however that is reached, btrbk's retention would take such a subvolume,
  # even a writable one, for a snapshot that it may delete.
  snapshotNamed = lib.filter (
    name: builtins.match ".+[.][0-9]{8}(T[0-9]{4}([0-9]{2}(Z|[+-][0-9]{4}))?)?(_[0-9]+)?" name != null
  ) (lib.optionals (settings != null) settings.subvolumes);
  # The path settings that aren't in the one plain form that the tool loads,
  # as in idris/btrbk-backup/src/Config.idr.
  unplain =
    lib.filter
      (
        key:
        let
          parts = lib.splitString "/" (toString (settings.${key} or ""));
        in
        !(
          lib.head parts == ""
          && lib.length parts > 1
          && lib.all (
            part:
            !lib.elem part [
              ""
              "."
              ".."
            ]
          ) (lib.tail parts)
        )
      )
      (
        lib.optionals (settings != null) [
          "device"
          "mapper"
          "mapperId"
          "mountPoint"
          "btrbkConfig"
          "target"
          "volume"
          "snapshotDir"
          "stateDir"
          "lockFile"
        ]
      );
  # The settings that idris/btrbk-backup/src/Config.idr reads, each required,
  # and no others.
  keys = [
    "btrbkConfig"
    "device"
    "lockFile"
    "mapper"
    "mapperId"
    "mountPoint"
    "overdueDays"
    "scrubIntervalDays"
    "snapshotDir"
    "stateDir"
    "subvolumes"
    "target"
    "volume"
  ];
  # The other rules of Config.idr that the ones below don't imply: the
  # subvolumes' names, the target inside the mount point, and the days.
  unnamed = lib.filter (
    name:
    !lib.isString name
    || lib.elem name [
      ""
      "."
      ".."
    ]
    || lib.any (c: lib.hasInfix c name) [
      "/"
      "*"
      "?"
      "["
    ]
  ) (lib.optionals (settings != null) settings.subvolumes);
  undated = lib.filter (key: !(lib.isInt settings.${key} && settings.${key} > 0)) (
    lib.optionals (settings != null) [
      "scrubIntervalDays"
      "overdueDays"
    ]
  );
in
# Else every command would refuse to load them, so that even `close` couldn't
# close a disk that an earlier generation opened.
assert lib.assertMsg (settings == null || lib.attrNames settings == keys) (
  let
    given = lib.attrNames settings;
    missing = lib.subtractLists given keys;
    unknown = lib.subtractLists keys given;
  in
  "btrbk-backup: settings "
  + lib.concatStringsSep ", and " (
    lib.optional (missing != [ ]) "lack ${lib.concatStringsSep ", " missing}"
    ++ lib.optional (unknown != [ ]) "have unknown ${lib.concatStringsSep ", " unknown}"
  )
);
assert lib.assertMsg (unplain == [ ])
  "btrbk-backup: settings ${lib.concatStringsSep ", " unplain} must be absolute paths without empty, . or .. parts";
assert lib.assertMsg (settings == null || (settings.subvolumes != [ ] && unnamed == [ ]))
  "btrbk-backup: settings.subvolumes must be a non-empty list of subvolume names: not . or .., and without /, *, ? or [";
assert lib.assertMsg (
  settings == null || lib.hasPrefix "${settings.mountPoint}/" settings.target
) "btrbk-backup: settings.target must be inside ${settings.mountPoint}, not ${settings.target}";
assert lib.assertMsg (
  undated == [ ]
) "btrbk-backup: settings ${lib.concatStringsSep ", " undated} must be positive whole numbers";
# systemd-cryptsetup opens the mapping as /dev/mapper/<name>, whatever path
# the tool expects.
assert lib.assertMsg (
  settings == null || dirOf settings.mapper == "/dev/mapper"
) "btrbk-backup: settings.mapper must be /dev/mapper/<name>, not ${settings.mapper}";
# In directories that only root can change, as status trusts the records, and
# a replaced lock file would let a second command run. Below them, as in
# /run/user/<uid>, other users may own the directories.
assert lib.assertMsg (
  settings == null || dirOf settings.stateDir == "/var/lib"
) "btrbk-backup: settings.stateDir must be /var/lib/<name>, not ${settings.stateDir}";
assert lib.assertMsg
  (
    settings == null
    || lib.elem (dirOf settings.lockFile) [
      "/run"
      "/run/lock"
    ]
  )
  "btrbk-backup: settings.lockFile must be /run/<name> or /run/lock/<name>, not ${settings.lockFile}";
# In a directory that only root can change, as root mounts the disk there and
# unmounts what is there, and the path could lead elsewhere if another user
# could put a symlink in its place.
assert lib.assertMsg (
  settings == null || dirOf settings.mountPoint == "/mnt"
) "btrbk-backup: settings.mountPoint must be /mnt/<name>, not ${settings.mountPoint}";
# The subvolumes are in the volume's top level. btrbk takes every subvolume in
# the snapshot directory named <subvolume>.<timestamp> for a snapshot, even a
# writable one, which its retention may then delete.
assert lib.assertMsg (settings == null || settings.snapshotDir != settings.volume)
  "btrbk-backup: settings.snapshotDir must not be the volume ${settings.volume}, as btrbk would take any subvolume there named <subvolume>.<timestamp>, even a writable one, for a snapshot that it may delete";
assert lib.assertMsg (snapshotNamed == [ ])
  "btrbk-backup: subvolumes ${lib.concatStringsSep ", " snapshotNamed} are named like btrbk's snapshots, <name>.<YYYYMMDD>[Thhmm[ss(Z|±hhmm)]][_N], so btrbk could take them for snapshots, and delete them";
tool
