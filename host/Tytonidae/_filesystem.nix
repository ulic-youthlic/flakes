{
  pkgs,
  ...
}:
let
  backupPartLabel = "tytonidae-backup";
  backupMapperName = "tytonidae-backup";
  backupMountPoint = "/mnt/backup";
in
{
  # btrbk reaches @root, @home and @snapshots through the pool's top level.
  fileSystems."/mnt/btr_pool" = {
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
      target_preserve_min = "no";
      target_preserve = "14d 8w 12m";
      volume."/mnt/btr_pool" = {
        snapshot_dir = "@snapshots";
        target = "${backupMountPoint}/Tytonidae";
        subvolume = {
          "@root" = { };
          "@home" = { };
        };
      };
    };
  };

  systemd.tmpfiles.rules = [ "d ${backupMountPoint} 0755 root root -" ];

  environment.systemPackages = [
    pkgs.e2fsprogs
    (pkgs.btrbk-backup.override {
      inherit backupPartLabel backupMapperName backupMountPoint;
    })
  ];
}
