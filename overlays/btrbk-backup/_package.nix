{
  pkgs,
  lib,
  buildBashTool,
  # Tytonidae overrides these with its own values.
  backupPartLabel ? "tytonidae-backup",
  backupMapperName ? "tytonidae-backup",
  backupMountPoint ? "/mnt/backup",
}:
buildBashTool {
  pname = "btrbk-backup";
  substitutions = {
    inherit backupPartLabel backupMapperName backupMountPoint;
  };
  runtimeInputs = with pkgs; [
    btrbk
    btrfs-progs
    cryptsetup
    util-linux
    systemd
  ];
  meta = {
    description = "Snapshot and send btrfs subvolumes to the encrypted backup disk";
    platforms = lib.platforms.linux;
  };
}
