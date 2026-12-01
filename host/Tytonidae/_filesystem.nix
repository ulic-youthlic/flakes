{
  config,
  lib,
  pkgs,
  ...
}:
let
  pool = "/mnt/btr_pool";
  backupLuksUuid = "6511ebb5-a3bb-42a1-8bcb-d665d976e0f2";
  # btrbk-backup's settings. Its btrbk instance is made from them below, so
  # that btrbk backs up exactly what the tool checks and records, under the
  # default snapshot names, which the tool reads.
  backup = {
    device = "/dev/disk/by-uuid/${backupLuksUuid}";
    mapper = "/dev/mapper/tytonidae-backup";
    mountPoint = "/mnt/backup";
    # The generated file, rather than /etc, so the tool and its btrbk
    # configuration always come from the same generation.
    btrbkConfig = config.environment.etc."btrbk/btrbk.conf".source;
    target = "/mnt/backup/Tytonidae";
    volume = pool;
    snapshotDir = "${pool}/@snapshots";
    subvolumes = [
      "@home"
      "@root"
    ];
    stateDir = "/var/lib/btrbk-backup";
    lockFile = "/run/lock/btrbk-backup.lock";
    # A scrub reads the whole disk, which takes hours over USB.
    scrubIntervalDays = 90;
    # Matches target_preserve's daily backups.
    overdueDays = 14;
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

  # Run by hand with `sudo btrbk-backup`, whose manual tells how to restore.
  # Only the latest snapshot stays local, as the parent for the next
  # incremental send.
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
      volume.${backup.volume} = {
        snapshot_dir = lib.removePrefix "${backup.volume}/" backup.snapshotDir;
        inherit (backup) target;
        subvolume = lib.genAttrs backup.subvolumes (_: { });
      };
    };
  };

  # The settings quote the path, which a rule would split at spaces.
  systemd.tmpfiles.settings.btrbk-backup.${backup.mountPoint}.d = {
    mode = "0755";
    user = "root";
    group = "root";
  };

  environment.systemPackages = [
    pkgs.e2fsprogs
    (pkgs.btrbk-backup.override { settings = backup; })
  ];
}
