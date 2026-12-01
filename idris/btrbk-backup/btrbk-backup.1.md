---
title: btrbk-backup
section: 1
source: btrbk-backup
volume: General Commands Manual
---

# NAME

btrbk-backup - back up btrfs subvolumes to an encrypted USB disk using btrbk

# SYNOPSIS

**btrbk-backup** [**run**] [**--scrub** | **--no-scrub**]  
**btrbk-backup** **status** | **open** | **close** | **--help**

# DESCRIPTION

The **btrbk-backup** utility backs up configured btrfs subvolumes to a
LUKS-encrypted USB disk using **btrbk**(1). Backups are not scheduled
automatically; connect the disk and invoke **sudo btrbk-backup**
manually.

A backup is considered complete only once the latest snapshot of every
configured subvolume has been transferred to the disk. The **run**
command records only complete backups, and **status** reports the age
of the most recent one, ensuring that an interrupted or failed run is
never counted.

All commands except **status** require root privileges, and only one of
them runs at a time; another invocation exits with status 3.

# COMMANDS

**run**
: The default command. Unlocks the disk using an enrolled FIDO2 token
if present, falling back to a passphrase prompt after 10 seconds. It
then mounts the disk, runs **btrbk**(1), performs a scrub if one is
due, unmounts and locks the disk again, and prints a summary. The mount
created by **run** is visible only to the running command itself; if
the disk was left mounted by **open**, it remains mounted afterward.

    A scrub is due when none has been performed yet, when the previous
    scrub has no recorded result, or when at least _scrubIntervalDays_
    days have elapsed since the last one. Pass **--scrub** to force a
    scrub regardless, or **--no-scrub** to skip it. The scrub is skipped
    if the disk flush fails, or if **btrbk**(1) fails with a status other
    than 10, which means that only some subvolumes failed.

**status**
: Displays how long ago the last complete backup was taken, whether the disk
is connected, unlocked, or mounted, the result of the last scrub, and
available free space while the disk is mounted. Requires neither root
privileges nor the disk to be connected.

**open**
: Unlocks the disk and mounts it at _mountPoint_ with the nosuid and
nodev options—preventing setuid binaries and device nodes within
backups from taking effect—and leaves it mounted for restoring files.

**close**
: Unmounts and locks the disk, whether it was opened with **open** or
left open by an interrupted run. If the disk is busy, **close** tries
three times, 2 seconds apart, then lists the processes still using it.

**--help**, **-h**
: Prints a brief usage summary and exits.

# EXIT STATUS

**0**
: Success. For **status**, indicates that the last complete backup is
not overdue and that the last scrub found no uncorrectable errors.

**1**
: General failure. For **status**, indicates that no complete backup is
recorded or the last one is overdue; that the last scrub found
uncorrectable errors or has no recorded result; or that the state of
the disk cannot be determined.

**2**
: Usage error, or invalid configuration settings (which the NixOS
configuration refuses to build).

**3**
: Another instance of **btrbk-backup** is already running.

**128 +** _n_
: Terminated by signal _n_ (for example, 130 on Ctrl-C).

# ASSUMPTIONS

**btrbk-backup** relies on the following conditions without verifying
them. Violating any of them may cause failures from underlying utilities
or produce inaccurate status reports.

- **Only btrbk-backup manages the disk.** Always use **open** and
  **close** rather than a file manager, **udisksctl**, **cryptsetup**,
  or **mount**. If a file manager has already opened the disk, close it
  there first.
- **Close the disk before disconnecting it.** **run** closes the disk
  automatically upon completion. After using **open**, run
  **sudo btrbk-backup close** before unplugging the disk.
- **The btrbk instance is managed exclusively by btrbk-backup.** Do not
  modify this instance elsewhere in the NixOS configuration, edit its
  configuration file, or invoke **btrbk**(1) against it manually. Other
  backup jobs should use separate btrbk instances.
- **Nothing other than btrbk modifies the backup disk.** Restoring files
  is a read-only operation. Do not create, rename, or delete anything
  inside _target_, and keep unrelated subvolumes out of _snapshotDir_
  and _target_, as **btrbk**(1) prunes old snapshots there by name.
- **The system clock is accurate.** Backup age and scrub schedules are
  determined from file timestamps.
- **The host is a single-user system with a trusted operator.**
  **btrbk-backup** does not protect against other local users.

# RESTORING

Each subvolume backup is stored as a read-only snapshot under _target_,
named _subvolume_._timestamp_. For example, with _target_ set to
/mnt/backup/Host:

    sudo btrbk-backup open
    ls /mnt/backup/Host
    cp -a /mnt/backup/Host/@home.20261201T1542/david/notes.txt ~/
    sudo btrbk-backup close

To restore an entire subvolume, transfer the snapshot back with
**btrfs send** and **btrfs receive**, then create a writable snapshot
from the received subvolume. Refer to the "Restoring Backups" section
of the **btrbk** README for details.

# WHEN SOMETHING FAILS

**status** reports the disk as unlocked or mounted
: After a crash, a closed terminal, or a previous **open**, run
**sudo btrbk-backup close**. This also cleans up after a disk that was
unplugged while open.

A run was interrupted or failed
: Nothing that failed to reach the disk was recorded. Run
**sudo btrbk-backup** again.

**close** reports that the disk is busy
: Exit the listed processes, or leave any directories on the disk in
open shells, then run **close** again.

The last scrub found uncorrectable errors
: Both **run** and **status** fail until a subsequent scrub completes
cleanly. Open the disk and inspect
**sudo btrfs scrub status** _mountPoint_, as the disk may be failing.
Once the underlying issue has been addressed, run
**sudo btrbk-backup run --scrub**.

**status** reports that the backup is overdue, or that none is recorded
: Run **sudo btrbk-backup**. A backup record applies only to the
specific disk, target, volume, snapshot directory, and set of
subvolumes it was created with; changing any of these invalidates the
previous record until the next complete run.

Another instance of **btrbk-backup** is already running
: Wait for the active invocation to finish.

# SIGNALS

Ctrl-C, Ctrl-\\, SIGTERM, and SIGHUP stop a running command after its
current step finishes, then close anything it opened. Ctrl-C and
Ctrl-\\ signal the whole process group. A SIGINT or SIGQUIT sent to the
**btrbk-backup** process alone is lost if it arrives while a command it
started, such as **btrbk**(1) or a scrub, is running.

# SETTINGS

Settings are configured through NixOS; the package serializes them to a
JSON file and passes it via **--config** _file_.

_device_
: Path to the disk's LUKS partition, specified via a stable device path
such as /dev/disk/by-uuid/...

_mapper_
: Device-mapper path for the unlocked disk, of the form
/dev/mapper/_name_.

_mountPoint_
: Directory where **run** and **open** mount the disk.

_target_
: Target directory for **btrbk**(1), located inside _mountPoint_.

_btrbkConfig_
: Path to the **btrbk**(1) configuration file.

_volume_, _snapshotDir_, _subvolumes_
: The **btrbk**(1) volume, its snapshot directory, and the top-level
subvolumes to back up.

_stateDir_
: Directory holding local state records read by **status**.

_lockFile_
: Lock file used to ensure only one command runs at a time.

_scrubIntervalDays_
: Number of days after a scrub before the next one becomes due.

_overdueDays_
: Number of days after the last complete backup before **status**
considers it overdue.

# FILES

_stateDir_/last-backup
: Record of the most recent complete backup—timestamped to the oldest
among the subvolumes' newest snapshots—along with the settings used to
create it. If absent, **status** reports no backup until the next
complete run.

_stateDir_/scrub-failed, _stateDir_/scrub-running
: Local markers recording a scrub that found uncorrectable errors or
one whose outcome was not recorded, allowing **status** to report them
while the disk is closed.

_mountPoint_/.btrbk-backup-scrub, _mountPoint_/.btrbk-backup-scrub-failed
: On-disk markers recording the last clean scrub and any failed scrub.

# SEE ALSO

**btrbk**(1), **btrfs-scrub**(8), **btrfs-send**(8), **btrfs-receive**(8),
**cryptsetup**(8), **systemd-cryptsetup**(8)
