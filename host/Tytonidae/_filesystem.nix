{
  config,
  lib,
  pkgs,
  ...
}:
let
  backupMountPoint = "/mnt/backup";
  # The backup disk's LUKS header.
  backupLuksUuid = "6511ebb5-a3bb-42a1-8bcb-d665d976e0f2";
  backupMapperName = "tytonidae-backup";
  pool = "/mnt/btr_pool";
  backupLockFile = "/run/lock/btrbk-backup.lock";
  btrbkVolume = config.services.btrbk.instances.btrbk.settings.volume.${pool};
  # A path as btrbk reads it once the whitespace around it is gone: without
  # one pair of double, then of single quotes, as btrbk.conf quotes paths
  # with spaces.
  unquote =
    let
      pair =
        quote: text:
        if lib.stringLength text >= 2 && lib.hasPrefix quote text && lib.hasSuffix quote text then
          lib.substring 1 (lib.stringLength text - 2) text
        else
          text;
    in
    text: pair "'" (pair "\"" text);
  # A value as btrbk reads it from its configuration, which the module writes
  # as it is.
  btrbkValue = value: unquote (lib.trim value);
  # A path as btrbk and btrbk-backup take it, without empty and . parts.
  tidy =
    path:
    "/"
    + lib.concatStringsSep "/" (
      lib.filter (part: part != "" && part != ".") (lib.splitString "/" path)
    );
  # The volume's targets, each a string or the name of a section of its own,
  # which the module writes as `target <name>`.
  targets =
    let
      target = btrbkVolume.target or { };
    in
    if lib.isAttrs target then lib.attrNames target else [ target ];
  # btrbk reads a target as an optional type, which it lowercases, then the
  # path. It tidies an absolute path; btrbk-backup refuses any other.
  target =
    let
      declaration = lib.trim (lib.head targets);
      typed = builtins.match "([a-zA-Z_-]+)[[:space:]]+(.*)" declaration;
      path = unquote (if typed == null then declaration else lib.trim (lib.elemAt typed 1));
    in
    {
      type = if typed == null then "send-receive" else lib.toLower (lib.head typed);
      path = if lib.hasPrefix "/" path then tidy path else path;
    };
in
{
  # btrbk reaches @root, @home and @snapshots through the pool's top level.
  fileSystems.${pool} = {
    device = "/dev/mapper/crypto2";
    fsType = "btrfs";
    options = [
      "subvolid=5"
      "compress=zstd"
      "noatime"
      "nosuid"
      "nodev"
    ];
  };

  # /tmp is a disk subvolume so big builds don't fill RAM, and this empties it
  # like a tmpfs.
  boot.tmp.cleanOnBoot = true;

  # zswap instead of zram, because hibernation needs the swap partition. Every
  # parameter is set so the kernel's defaults don't matter.
  boot.kernelParams = [
    "zswap.enabled=1"
    "zswap.compressor=zstd"
    "zswap.max_pool_percent=20"
    "zswap.shrinker_enabled=1"
  ];

  # Data is `single`, so scrub only detects corruption. Repair it from the backup.
  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = [ "/" ];
  };

  # Run by hand with `sudo btrbk-backup`. Only the latest snapshot stays local, as
  # the parent for the next incremental send.
  services.btrbk.instances.btrbk = {
    onCalendar = null;
    settings = {
      timestamp_format = "long";
      snapshot_create = "ondemand";
      snapshot_preserve_min = "latest";
      snapshot_preserve = "no";
      # btrbk sends only the snapshots target_preserve keeps, and that keeps the
      # first of each day, so without this a second run on a day sends nothing.
      target_preserve_min = "latest";
      target_preserve = "14d 8w 12m";
      volume.${pool} = {
        snapshot_dir = "@snapshots";
        target = "${backupMountPoint}/Tytonidae";
        subvolume = {
          "@root" = { };
          "@home" = { };
        };
      };
    };
  };

  # btrbk-backup checks and records only the subvolumes of the pool's volume,
  # each named in full. It finds their snapshots, in the volume's snapshot_dir,
  # and the copies on the disk by the names btrbk gives them by default: the
  # subvolume's name and a timestamp, in the long format that it has btrbk
  # use. Before each run, and for `status`, it asks btrbk what it would back
  # up, which must be exactly that; btrbk reads its configuration a keyword at
  # a time, whatever the nesting here. These catch the likely mistakes when
  # the system is built.
  assertions =
    let
      inherit (config.services.btrbk.instances.btrbk) settings;
    in
    [
      {
        assertion =
          lib.attrNames settings.volume == [ pool ] && !(settings ? subvolume) && !(settings ? target);
        message = "btrbk-backup checks and records only the subvolumes of btrbk's ${pool} volume, so its btrbk instance must have no other volume, and no subvolume or target outside that volume; other btrbk jobs need an instance of their own";
      }
      {
        assertion = lib.length targets == 1;
        message = "btrbk-backup backs up to one target, so btrbk's ${pool} volume must have exactly one: a string, or a single target section";
      }
      {
        assertion = lib.length targets != 1 || target.type == "send-receive";
        message = "btrbk-backup checks the subvolumes that btrbk receives on the disk, so btrbk's target must be a send-receive one, not ${target.type}";
      }
      {
        # btrbk lowercases its keys, and /var/run and /var/lock lead to /run
        # and /run/lock. The run refuses the other names that lead there.
        assertion =
          let
            canonical =
              path:
              let
                tidied = tidy (btrbkValue path);
              in
              if lib.hasPrefix "/var/lock/" tidied then
                "/run/lock/" + lib.removePrefix "/var/lock/" tidied
              else if lib.hasPrefix "/var/run/" tidied then
                "/run/" + lib.removePrefix "/var/run/" tidied
              else
                tidied;
          in
          !lib.any (path: lib.isString path && canonical path == canonical backupLockFile) (
            lib.attrValues (lib.filterAttrs (name: _: lib.toLower name == "lockfile") settings)
          );
        message = "btrbk-backup holds ${backupLockFile} while btrbk runs, so btrbk's lockfile must be another";
      }
    ]
    ++ lib.concatLists (
      lib.mapAttrsToList (name: subvolume: [
        {
          # btrbk names the snapshots of "." after the volume, and of "a/b"
          # after b.
          assertion =
            !lib.elem name [
              ""
              "."
              ".."
            ]
            && !lib.any (c: lib.hasInfix c name) [
              "/"
              "*"
              "?"
              "["
            ];
          message = "btrbk-backup finds the snapshots of btrbk's subvolume \"${name}\" in ${pool} by the subvolume's name, so it must be a single subvolume in the volume's top level: not . or .., and without /, *, ? or [";
        }
        {
          assertion = !(subvolume ? snapshot_name) && !(subvolume ? snapshot_dir);
          message = "btrbk-backup reads only btrbk's default snapshot names, in the volume's snapshot_dir, so btrbk's ${name} can have no snapshot_name or snapshot_dir of its own";
        }
      ]) btrbkVolume.subvolume
    );

  # The settings quote the path, which a rule would split at spaces.
  systemd.tmpfiles.settings.btrbk-backup.${backupMountPoint}.d = {
    mode = "0755";
    user = "root";
    group = "root";
  };

  environment.systemPackages = [
    pkgs.e2fsprogs
    (pkgs.btrbk-backup.override {
      settings = {
        device = "/dev/disk/by-uuid/${backupLuksUuid}";
        mapper = "/dev/mapper/${backupMapperName}";
        # udev names a mapping with its LUKS header's UUID here.
        mapperId = "/dev/disk/by-id/dm-uuid-CRYPT-LUKS2-${
          lib.replaceStrings [ "-" ] [ "" ] backupLuksUuid
        }-${backupMapperName}";
        mountPoint = backupMountPoint;
        # The generated file, rather than /etc, so the tool and its btrbk
        # configuration always come from the same generation.
        btrbkConfig = config.environment.etc."btrbk/btrbk.conf".source;
        target = target.path;
        volume = pool;
        # btrbk takes an absolute snapshot_dir as it is, and a relative one in the
        # volume, and tidies the path as the tool needs it. A volume without
        # one has the global one, and without that, its snapshots are in the
        # volume itself, which the package refuses.
        snapshotDir = tidy (
          let
            dir = btrbkValue (
              btrbkVolume.snapshot_dir or config.services.btrbk.instances.btrbk.settings.snapshot_dir or ""
            );
          in
          if lib.hasPrefix "/" dir then dir else "${pool}/${dir}"
        );
        subvolumes = lib.attrNames btrbkVolume.subvolume;
        stateDir = "/var/lib/btrbk-backup";
        lockFile = backupLockFile;
        # A scrub reads the whole disk, which takes hours over USB.
        scrubIntervalDays = 90;
        # Matches target_preserve's daily backups.
        overdueDays = 14;
      };
    })
  ];
}
