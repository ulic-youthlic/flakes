# shellcheck shell=bash
# Tests btrbk-backup against stub commands that log their calls. Most tests run
# in a user and mount namespace, where the tool is root and the stub `mount`
# mounts a tmpfs in place of the backup disk.
#
# Usage: tests.sh <unwrapped btrbk-backup>
set -euo pipefail

tool=$1
W=${2:-}

fail() {
	echo "FAIL: $test: $*" >&2
	echo "--- output" >&2
	cat "$W/out" >&2
	echo "--- commands" >&2
	cat "$W/log" >&2
	exit 1
}

# With a timeout, so that a test that hangs fails.
run() {
	set +e
	PATH="$W/stubs:$PATH" timeout 30 "$tool" --config "$config" "$@" >"$W/out" 2>&1
	status=$?
	set -e
}

expect_status() {
	[[ $status == "$1" ]] || fail "exit status $status, expected $1"
}

# The commands the tool ran, in order, with the work directory shown as W.
expect_commands() {
	diff -u <(if (($#)); then printf '%s\n' "$@"; fi) "$W/log" >&2 || fail "unexpected commands"
}

expect_output() {
	grep -qF -- "$1" "$W/out" || fail "output lacks: $1"
}

expect_no_output() {
	! grep -qF -- "$1" "$W/out" || fail "output has: $1"
}

expect_mode() {
	[[ $(stat -c %a "$2") == "$1" ]] || fail "$2 has mode $(stat -c %a "$2"), expected $1"
}

if [[ -z $W ]]; then
	W=$(mktemp -d)
	export W
	mkdir -p "$W"/{stubs,dev,mapper,mnt,over/mnt,snapshots}
	ln -s mnt "$W/mnt-link"
	# write_config NAME MOUNTPOINT: writes NAME.json, whose target is
	# MOUNTPOINT/Host. The stub btrbk doesn't read NAME.btrbk.
	write_config() {
		cat >"$W/$1.json" <<EOF
{
  "device": "$W/dev/backup",
  "mapper": "$W/mapper/backup",
  "mountPoint": "$2",
  "btrbkConfig": "$W/$1.btrbk",
  "target": "$2/Host",
  "volume": "$W",
  "snapshotDir": "$W/snapshots",
  "subvolumes": ["@home", "@root"],
  "stateDir": "$W/state",
  "lockFile": "$W/lock",
  "scrubIntervalDays": 90,
  "overdueDays": 14
}
EOF
	}
	write_config config "$W/mnt"
	write_config config-link "$W/mnt-link"
	write_config config-missing "$W/missing"
	# The disk's partition behind a symlink loop, which can't be inspected.
	sed "s|\"$W/dev/backup\"|\"$W/loop/backup\"|" "$W/config.json" >"$W/config-loop.json"
	ln -s loop "$W/loop"
	# The lock file among the state records.
	sed "s|\"$W/lock\"|\"$W/state/last-backup\"|" "$W/config.json" >"$W/config-lock-state.json"
	# The lock and state below the mount point, else valid.
	sed "s|\"$W/state\"|\"$W/mnt/state\"|; s|\"$W/lock\"|\"$W/mnt\"|" "$W/config.json" >"$W/config-inside.json"
	{
		echo "#!$(type -P bash)"
		cat <<'EOF'
set -euo pipefail
name=${0##*/}
# Commands that only look aren't logged.
case "$name $*" in
"btrfs subvolume "* | "udevadm settle "*) ;;
*) echo "$name ${*//"$W"/W}" >>"$W/log" ;;
esac
setting() { cat "$W/$1" 2>/dev/null || echo "$2"; }
# Waits for NAME-continue while NAME-wait exists, for the signal tests.
pause() {
	if [[ -e $W/$1-wait ]]; then
		: >"$W/$1-started"
		while [[ ! -e $W/$1-continue ]]; do sleep 0.1; done
	fi
}
# Fails unless PATH leads to the disk, a tmpfs with a file that marks it.
on_disk() {
	[[ -e $1/.backup-disk ]] || { echo "$1 isn't the backup disk" >&2; exit 1; }
}
case $name in
systemd-cryptsetup)
	# attach NAME DEVICE - OPTIONS
	[[ ! -e $W/fail-attach ]] || exit 1
	: >"$W/mapper/$2"
	# Opened, but fails, as if stopped just after activating the mapping.
	[[ ! -e $W/fail-attach-late ]] || exit 1
	;;
cryptsetup)
	# close NAME, which fails, as real cryptsetup does, while the mapping is
	# mounted anywhere: in the run's mount namespace, or in the tests'.
	if grep -qF " $W/mapper/$2 " /proc/self/mountinfo "$OUTER_MOUNTINFO"; then
		echo "Device $2 is still in use." >&2
		exit 5
	fi
	rm "$W/mapper/$2"
	;;
mount)
	# -o OPTIONS SOURCE TARGET. tmpfs takes any source name, but the source
	# must exist.
	[[ -e $3 ]] || { echo "mount: $3: special device does not exist" >&2; exit 32; }
	[[ ! -e $W/fail-mount ]] || exit 32
	pause mount
	"$REAL_MOUNT" -t tmpfs -o nosuid,nodev "$3" "$4"
	: >"$4/.backup-disk"
	# Mounted, but fails, as if stopped just after the kernel mounted it.
	[[ ! -e $W/fail-mount-late ]] || exit 32
	;;
umount)
	# With busy, fails as if busy.
	busy=$(setting busy 0)
	if ((busy > 0)); then
		echo $((busy - 1)) >"$W/busy"
		echo "umount: $1: target is busy." >&2
		exit 32
	fi
	"$REAL_UMOUNT" "$1"
	;;
btrbk)
	# -c CONFIG --override=timestamp_format=long run --progress TARGET:
	# snapshots @home and @root, or those that btrbk-subvolumes names, then
	# sends them unless btrbk-unsent exists. A copy has the snapshot's UUID as
	# its received UUID, and is read-only. btrbk-copy spoils that: `rw` leaves
	# copies writable, `other` gives them another UUID, and `relay` makes the
	# snapshots look received themselves. btrbk also exits 1 on SIGINT.
	trap 'echo "btrbk: caught SIGINT" >&2; exit 1' INT
	target=${*: -1}
	pause btrbk
	now=$(date +%Y%m%dT%H%M)
	copy=$(setting btrbk-copy good)
	for subvolume in $(setting btrbk-subvolumes "@home @root"); do
		snapshot=$subvolume.$now
		mkdir -p "$W/snapshots/$snapshot"
		uuid=uuid-$snapshot
		if [[ $copy == relay ]]; then
			uuid=origin-$snapshot
			echo "$uuid" >"$W/snapshots/$snapshot/.received"
		fi
		if [[ -e $W/btrbk-unsent ]]; then continue; fi
		mkdir -p "$target/$snapshot"
		if [[ $copy == other ]]; then uuid=uuid-other; fi
		echo "$uuid" >"$target/$snapshot/.received"
		if [[ $copy != rw ]]; then : >"$target/$snapshot/.readonly"; fi
	done
	exit "$(setting btrbk-exit 0)"
	;;
btrfs)
	case $1 in
	scrub)
		# scrub start -B PATH
		on_disk "$4"
		exit "$(setting scrub-exit 0)"
		;;
	subvolume)
		# subvolume show PATH. Snapshots are read-only, with UUID uuid-NAME.
		pause show
		path=$3
		[[ -d $path ]] || { echo "ERROR: cannot find $path" >&2; exit 1; }
		if [[ $path == "$W/snapshots/"* ]]; then
			uuid=uuid-${path##*/} flags=readonly
		else
			uuid=copy-${path##*/} flags=$(if [[ -e $path/.readonly ]]; then echo readonly; else echo -; fi)
		fi
		printf '%s\n\tName: \t\t\t%s\n\tUUID: \t\t\t%s\n\tReceived UUID: \t\t%s\n' \
			"$path" "${path##*/}" "$uuid" "$(cat "$path/.received" 2>/dev/null || echo -)"
		printf '\tCreation time: \t\t2020-01-01 00:00:00 +0000\n\tFlags: \t\t\t%s\n' "$flags"
		;;
	*)
		# filesystem sync PATH
		pause flush
		on_disk "$3"
		exit "$(setting flush-exit 0)"
		;;
	esac
	;;
esac
EOF
	} >"$W/stubs/stub"
	chmod +x "$W/stubs/stub"
	for command in systemd-cryptsetup cryptsetup mount umount btrbk btrfs fuser udevadm; do
		ln -s stub "$W/stubs/$command"
	done
	: >"$W/log"
	config=$W/config.json

	test="run, open and close need root"
	for action in run open close; do
		run "$action"
		expect_status 1
		expect_output "run as root"
	done
	expect_commands

	test="status reports a stamp it can't read, rather than none"
	mkdir "$W/state"
	touch "$W/state/last-backup"
	chmod 000 "$W/state"
	run status
	chmod 755 "$W/state"
	expect_status 1
	expect_output "Last complete backup: unknown; cannot read $W/state/last-backup"
	rm -rf "$W/state"

	test="status fails when it can't tell whether the disk is connected, though the backup is recent"
	sed "s|\"$W/dev/backup\"|\"$W/locked/backup\"|" "$W/config.json" >"$W/config-locked.json"
	mkdir "$W/state" "$W/locked"
	printf "%s\n" "device $W/locked/backup" "target $W/mnt/Host" "volume $W" "snapshotDir $W/snapshots" \
		"subvolume @home" "subvolume @root" \
		>"$W/state/last-backup"
	chmod 000 "$W/locked"
	config=$W/config-locked.json
	run status
	chmod 755 "$W/locked"
	expect_status 1
	expect_output "Last complete backup: just now"
	expect_output "Backup disk: unknown; cannot tell whether $W/locked/backup exists"
	rm -rf "$W/state" "$W/locked"
	config=$W/config.json

	REAL_MOUNT=$(type -P mount)
	REAL_UMOUNT=$(type -P umount)
	export REAL_MOUNT REAL_UMOUNT
	exec unshare --map-root-user --mount bash "$0" "$tool" "$W"
fi
OUTER_MOUNTINFO=/proc/$$/mountinfo
export W OUTER_MOUNTINFO
# Shared, as systemd makes them, so that mounts would propagate between this
# namespace and a run's, unless the run makes its own private.
mount --make-rshared /

reset() {
	test=$1
	config=$W/config.json
	# A mount on over hides one on over/mnt.
	for point in over over/mnt mnt; do
		while mountpoint -q "$W/$point"; do umount -R "$W/$point"; done
	done
	rm -rf "$W"/{busy,fail-attach,fail-attach-late,fail-mount,fail-mount-late,state,lock}
	rm -rf "$W"/{btrbk-exit,btrbk-unsent,btrbk-subvolumes,btrbk-copy,scrub-exit,flush-exit}
	rm -rf "$W"/*-{wait,started,continue} "$W"/{mapper,snapshots}/*
	touch "$W/dev/backup"
	: >"$W/log"
	: >"$W/out"
}

# Opens the disk as if `open` had before the run.
map_disk() {
	touch "$W/mapper/backup"
}

# Opens and mounts the disk as if `open` had before the run.
borrow() {
	map_disk
	mount -t tmpfs -o nosuid,nodev "$W/mapper/backup" "$W/mnt"
	: >"$W/mnt/.backup-disk"
}

# write_record [DATE]: records a backup for the settings of config.json, as
# of DATE, or now.
write_record() {
	mkdir -p "$W/state"
	printf "%s\n" "device $W/dev/backup" "target $W/mnt/Host" "volume $W" "snapshotDir $W/snapshots" \
		"subvolume @home" "subvolume @root" \
		>"$W/state/last-backup"
	touch -d "${1:-now}" "$W/state/last-backup"
}

# copy_on_disk NAME: the copy that btrbk received of snapshot NAME.
copy_on_disk() {
	mkdir -p "$W/mnt/Host/$1"
	echo "uuid-$1" >"$W/mnt/Host/$1/.received"
	touch "$W/mnt/Host/$1/.readonly"
}

expect_mounted() {
	mountpoint -q "$W/mnt" || fail "the disk isn't mounted"
}

expect_unmounted() {
	! mountpoint -q "$W/mnt" || fail "the disk is mounted"
}

expect_unlocked() {
	[[ -e $W/mapper/backup ]] || fail "the disk is locked"
}

expect_locked() {
	[[ ! -e $W/mapper/backup ]] || fail "the disk is unlocked"
}

expect_recorded() {
	[[ -e $W/state/last-backup ]] || fail "didn't record the backup"
}

expect_unrecorded() {
	[[ ! -e $W/state/last-backup ]] || fail "recorded a backup"
}

# expect_recorded_as_of YYYYMMDDThhmm
expect_recorded_as_of() {
	local at
	at=$(date -r "$W/state/last-backup" +%Y%m%dT%H%M%S)
	[[ $at == "${1}00" ]] || fail "recorded the backup as of $at, expected ${1}00"
}

# start_waiting STUB ARGS...: runs the tool with ARGS in a session of its own,
# as a terminal runs a command in its own process group, until the stub command
# STUB waits for finish_waiting. Sets pid.
start_waiting() {
	local stub=$1
	shift
	touch "$W/$stub-wait"
	# shellcheck disable=SC2016 # The inner sh expands these.
	PATH="$W/stubs:$PATH" setsid -w sh -c 'echo $$ >"$0"; exec "$@"' "$W/pid" \
		"$tool" --config "$config" "$@" >"$W/out" 2>&1 &
	job=$!
	for _ in $(seq 100); do
		if [[ -e $W/$stub-started ]]; then break; fi
		sleep 0.1
	done
	[[ -e $W/$stub-started ]] || fail "$stub didn't start"
	pid=$(<"$W/pid")
}

finish_waiting() {
	touch "$W/$1-continue"
	set +e
	wait "$job"
	status=$?
	set -e
}

attach="systemd-cryptsetup attach backup W/dev/backup - fido2-device=auto,token-timeout=10"
mount="mount -o noatime,nosuid,nodev,compress=zstd,subvolid=5 W/mapper/backup W/mnt"
btrbk="btrbk -c W/config.btrbk --override=timestamp_format=long run --progress W/mnt/Host"
scrub="btrfs scrub start -B W/mnt"
flush="btrfs filesystem sync W/mnt"
umount="umount W/mnt"
lock="cryptsetup close backup"
stamp=$W/mnt/.btrbk-backup-scrub
failed=$W/mnt/.btrbk-backup-scrub-failed

reset "a run opens the disk, backs up, scrubs as none is recorded, and closes"
run
expect_status 0
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$scrub" "$umount" "$lock"
expect_output "created $W/mnt/Host"
expect_output "unmounted, locked"
expect_output "created $W/state"
expect_recorded
name=$(cd "$W/snapshots" && echo @home.*)
expect_recorded_as_of "${name#@home.}"
expect_unmounted
expect_locked

reset "a run leaves an open disk open, and skips a scrub that isn't due"
borrow
touch "$stamp"
run
expect_status 0
expect_commands "$btrbk" "$flush"
expect_output "left mounted, as it was before"
expect_output "not due"
expect_mounted
[[ -d $W/mnt/Host ]] || fail "didn't create the target"

reset "a run scrubs when the last scrub is older than the interval, and records it"
borrow
touch -d '100 days ago' "$stamp"
run
expect_status 0
expect_commands "$btrbk" "$flush" "$scrub"
[[ -n $(find "$stamp" -mmin -5) ]] || fail "didn't record the scrub"
expect_output "no uncorrectable errors"

reset "--scrub scrubs although no scrub is due"
borrow
touch "$stamp"
run --scrub
expect_status 0
expect_commands "$btrbk" "$flush" "$scrub"

reset "--no-scrub skips a due scrub"
borrow
run run --no-scrub
expect_status 0
expect_commands "$btrbk" "$flush"
expect_output "skipped (--no-scrub)"

reset "a run mounts an unlocked disk, and leaves it unlocked"
map_disk
run --no-scrub
expect_status 0
expect_commands "$mount" "$btrbk" "$flush" "$umount"
expect_output "unmounted, left unlocked, as it was before"
expect_unlocked

reset "a run without the disk fails before running anything"
rm "$W/dev/backup"
run
expect_status 1
expect_commands
expect_output "the backup disk is not connected"

reset "a failed unlock stops the run"
touch "$W/fail-attach"
run
expect_status 1
expect_commands "$attach"

reset "a failed mount locks the disk again"
touch "$W/fail-mount"
run
expect_status 1
expect_commands "$attach" "$mount" "$lock"
expect_locked

reset "an attach that fails after unlocking the disk locks it again"
touch "$W/fail-attach-late"
run
expect_status 1
expect_commands "$attach" "$lock"
expect_output "though it had unlocked the disk; closing it again: locked"
expect_locked

reset "a mount that fails after mounting the disk unmounts it again, and locks it"
touch "$W/fail-mount-late"
for action in run open; do
	run "$action"
	expect_status 1
	expect_output "though it had mounted the disk, which is unmounted again"
	expect_unmounted
	expect_locked
done
expect_commands "$attach" "$mount" "$umount" "$lock" "$attach" "$mount" "$umount" "$lock"

reset "a run refuses a mount point that holds another filesystem"
mount -t tmpfs other "$W/mnt"
run
expect_status 1
expect_commands "$attach" "$lock"
expect_output "other is mounted on $W/mnt, not the backup disk"

reset "when some subvolumes fail, the run still scrubs, and fails"
echo 10 >"$W/btrbk-exit"
run
expect_status 1
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$scrub" "$umount" "$lock"
expect_output "some subvolumes failed"
expect_unrecorded

reset "a btrbk failure skips the scrub"
echo 1 >"$W/btrbk-exit"
run
expect_status 1
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount" "$lock"
expect_output "skipped, as btrbk failed"
expect_unrecorded

reset "a scrub that finds errors fails the run"
echo 3 >"$W/scrub-exit"
run
expect_status 1
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$scrub" "$umount" "$lock"
expect_output "found uncorrectable errors"

reset "uncorrectable errors fail each run, due or not, and status, until a clean scrub"
borrow
touch -d '100 days ago' "$stamp"
echo 3 >"$W/scrub-exit"
run
expect_status 1
expect_commands "$btrbk" "$flush" "$scrub"
[[ -f $failed ]] || fail "didn't record the failed scrub"
rm "$W/scrub-exit"
: >"$W/log"
run
expect_status 1
expect_commands "$btrbk" "$flush"
expect_output "found uncorrectable errors; see \`sudo btrfs scrub status $W/mnt\` once \`sudo btrbk-backup open\` has mounted the disk, and run \`sudo btrbk-backup run --scrub\` once they are dealt with"
expect_recorded
run run --no-scrub
expect_status 1
expect_output "found uncorrectable errors"
expect_no_output "skipped (--no-scrub)"
run status
expect_status 1
# Mounted, the hint names the mount point alone.
expect_output "Last scrub: just now, found uncorrectable errors; see \`sudo btrfs scrub status $W/mnt\`"
expect_no_output "has mounted the disk"
: >"$W/log"
run --scrub
expect_status 0
expect_commands "$btrbk" "$flush" "$scrub"
[[ ! -e $failed ]] || fail "kept the failed scrub's record"
run status
expect_status 0
expect_output "Last scrub: just now, without uncorrectable errors"

reset "a failed scrub stays on record when the clock went back since a clean one"
borrow
touch "$stamp"
touch -d '3 days ago' "$failed"
run
expect_status 1
expect_commands "$btrbk" "$flush"
expect_output "the scrub 3 days ago found uncorrectable errors"
run status
expect_status 1
expect_output "Last scrub: 3 days ago, found uncorrectable errors"

reset "a scrub failure stays on record locally after the disk is closed, until a clean scrub"
echo 3 >"$W/scrub-exit"
run
expect_status 1
expect_locked
run status
expect_status 1
expect_output "Backup disk: connected, locked"
# Closed, the hint says to open the disk first.
expect_output "Last scrub: just now, found uncorrectable errors; see \`sudo btrfs scrub status $W/mnt\` once \`sudo btrbk-backup open\` has mounted the disk"
rm "$W/scrub-exit"
run --scrub
expect_status 0
[[ ! -e $W/state/scrub-failed ]] || fail "kept the local record of the failed scrub"
run status
expect_status 0
expect_no_output "Last scrub"
# A record of another disk's scrub doesn't count.
echo "device /dev/other" >"$W/state/scrub-failed"
run status
expect_status 0
# A run counts the local record too, with the disk's own records clean.
echo "device $W/dev/backup" >"$W/state/scrub-failed"
borrow
touch "$stamp"
: >"$W/log"
run
expect_status 1
expect_commands "$btrbk" "$flush"
expect_output "found uncorrectable errors"

reset "a scrub whose failure can't be recorded locally leaves status failing, as its result is unknown"
echo 3 >"$W/scrub-exit"
mkdir -p "$W/state/scrub-failed.new/x"
run
expect_status 1
expect_output "recording that failed"
expect_locked
run status
expect_status 1
expect_output "Last scrub: unknown; a scrub started just now has no recorded result"

reset "a scrub without a result leaves the disk's health unknown until a scrub finishes"
borrow
touch "$stamp"
echo 1 >"$W/scrub-exit"
run --scrub
expect_status 1
expect_output "btrfs scrub exited with status 1, so whether the disk has uncorrectable errors is unknown until a scrub finishes"
run status
expect_status 1
expect_output "Last scrub: unknown; a scrub started just now has no recorded result"
run --no-scrub
expect_status 1
expect_output "skipped (--no-scrub), but a scrub started just now has no recorded result"
# A scrub is due then, though the last clean one is recent.
rm "$W/scrub-exit"
: >"$W/log"
run
expect_status 0
expect_commands "$btrbk" "$flush" "$scrub"
[[ ! -e $W/state/scrub-running ]] || fail "kept the record of the scrub running"
run status
expect_status 0

reset "a backup record for other settings counts as none"
write_record
run status
expect_status 0
# Each differs from the settings in one way: the subvolumes, the disk, the
# volume, as in a record without one, the snapshot directory, or nothing
# recorded.
for record in \
	"device $W/dev/backup|target $W/mnt/Host|volume $W|snapshotDir $W/snapshots|subvolume @home" \
	"device $W/dev/other|target $W/mnt/Host|volume $W|snapshotDir $W/snapshots|subvolume @home|subvolume @root" \
	"device $W/dev/backup|target $W/mnt/Host|volume $W/staging|snapshotDir $W/snapshots|subvolume @home|subvolume @root" \
	"device $W/dev/backup|target $W/mnt/Host|snapshotDir $W/snapshots|subvolume @home|subvolume @root" \
	"device $W/dev/backup|target $W/mnt/Host|volume $W|snapshotDir /other/snapshots|subvolume @home|subvolume @root" \
	""; do
	tr '|' '\n' <<<"$record" >"$W/state/last-backup"
	run status
	expect_status 1
	expect_output "Last complete backup: none recorded for the current disk, target and source"
done

reset "a disk's record of a failed scrub is copied locally, with its time, by runs that don't scrub, open and close"
for action in --no-scrub run open close; do
	borrow
	touch "$stamp"
	touch -d '3 days ago' "$failed"
	run "$action"
	case $action in
	open | close) expect_status 0 ;;
	*)
		expect_status 1
		expect_output "the scrub 3 days ago found uncorrectable errors"
		;;
	esac
	if [[ $action == close ]]; then
		expect_locked
	else
		umount "$W/mnt"
	fi
	run status
	expect_status 1
	expect_output "Last scrub: 3 days ago, found uncorrectable errors"
	rm -rf "$W/state/scrub-failed" "$W/mapper/backup"
done

reset "a disk's record of a failed scrub that can't be copied fails close, which still closes the disk"
borrow
touch -d '3 days ago' "$failed"
mkdir -p "$W/state/scrub-failed.new/x"
run close
expect_status 1
expect_commands "$umount" "$lock"
expect_output "cannot copy the disk's record of a failed scrub to $W/state: cannot remove $W/state/scrub-failed.new"
expect_unmounted
expect_locked

reset "open and close report a record of a failed scrub that they can't read, and close still closes the disk"
# The disk's record, then the local one, isn't a regular file.
for record in disk local; do
	borrow
	if [[ $record == disk ]]; then
		ln -s nowhere "$failed"
		why="cannot tell whether the disk records a failed scrub: $failed isn't a regular file"
	else
		touch "$failed"
		mkdir -p "$W/state/scrub-failed"
		why="cannot tell whether $W/state has the disk's record of a failed scrub: $W/state/scrub-failed isn't a regular file"
	fi
	run open
	expect_status 1
	expect_output "$why"
	expect_mounted
	run close
	expect_status 1
	expect_output "$why"
	expect_unmounted
	expect_locked
	rm -rf "$W/state"
done

reset "a busy disk is retried, then left unlocked, and close locks it once the run's mount is gone"
echo 3 >"$W/busy"
run --no-scrub
expect_status 1
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount" "$umount" "$umount" "fuser -vm W/mnt"
expect_output "not unmounted: umount exited with status 32"
expect_unlocked
: >"$W/log"
run close
expect_status 0
expect_commands "$lock"
expect_unmounted
expect_locked

reset "open leaves the disk mounted, and close unmounts and locks it"
run open
expect_status 0
expect_commands "$attach" "$mount"
expect_mounted
: >"$W/log"
run close
expect_status 0
expect_commands "$umount" "$lock"
expect_unmounted
expect_locked

reset "a closed output pipe while open reports where the disk is makes it close the disk again"
touch "$W/mount-wait"
(
	for _ in $(seq 100); do
		if [[ -e $W/mount-started ]]; then break; fi
		sleep 0.1
	done
	sleep 0.5
	touch "$W/mount-continue"
) &
set +e
{
	PATH="$W/stubs:$PATH" "$tool" --config "$W/config.json" open
	echo $? >"$W/status"
} 2>&1 | for _ in $(seq 100); do
	if [[ -e $W/mount-started ]]; then break; fi
	sleep 0.1
done
wait
set -e
status=$(<"$W/status")
expect_status 141
tail -n 2 "$W/log" | diff -u <(printf '%s\n' "$umount" "$lock") - >&2 || fail "didn't close the disk last"
expect_unmounted
expect_locked

reset "open closes the disk again when it can't say where it is mounted, as to a full disk"
set +e
PATH="$W/stubs:$PATH" timeout 30 "$tool" --config "$W/config.json" open >"$W/out" 2>/dev/full
status=$?
set -e
expect_status 1
expect_commands "$attach" "$mount" "$umount" "$lock"
expect_unmounted
expect_locked

reset "close on a closed disk does nothing"
run close
expect_status 0
expect_commands
expect_output "closed already"

reset "close leaves another filesystem on the mount point, and closes the disk"
mount -t tmpfs other "$W/mnt"
run close
expect_status 0
expect_commands
expect_output "closed already"
map_disk
run close
expect_status 0
expect_commands "$lock"
expect_output "locked"
expect_locked
mountpoint -q "$W/mnt" || fail "unmounted the other filesystem"

reset "a second run exits while the first holds the lock"
exec 9>"$W/lock"
flock -n 9
run
exec 9>&-
expect_status 3
expect_commands
expect_output "another btrbk-backup is running"

reset "SIGTERM lets btrbk finish, then skips the rest and closes the disk"
start_waiting btrbk --no-scrub
kill -TERM "$pid"
finish_waiting btrbk
expect_status 143
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount" "$lock"
expect_output "Stopped by SIGTERM"
expect_recorded

reset "Ctrl-C stops a run as SIGINT though btrbk catches it, and the run still closes the disk"
start_waiting btrbk --no-scrub
"$(type -P kill)" -s INT -- "-$pid"
finish_waiting btrbk
expect_status 130
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount" "$lock"
expect_output "btrbk: caught SIGINT"
expect_output "Stopped by SIGINT"
expect_unrecorded
expect_locked

reset "status fails when its report can't be written, as to a full disk"
write_record
set +e
PATH="$W/stubs:$PATH" timeout 30 "$tool" --config "$config" status >/dev/full
status=$?
set -e
expect_status 1
run status
expect_status 0

reset "a run fails when its summary can't be written, as to a full disk"
borrow
touch "$stamp"
set +e
PATH="$W/stubs:$PATH" timeout 30 "$tool" --config "$config" --no-scrub >/dev/full 2>"$W/out"
status=$?
set -e
expect_status 1
expect_commands "$btrbk" "$flush"
expect_recorded

reset "status fails when no complete backup is recorded"
run status
expect_status 1
expect_output "Last complete backup: none recorded (overdue after 14 days)"
expect_output "Backup disk: connected, locked"
expect_commands

reset "status fails on an overdue backup"
write_record '20 days ago'
run status
expect_status 1
expect_output "Last complete backup: 20 days ago, overdue"

reset "status passes on a recent backup, and shows a mounted disk"
write_record '3 days ago'
borrow
run status
expect_status 0
expect_output "Last complete backup: 3 days ago (overdue after 14 days)"
expect_output "Backup disk: mounted on $W/mnt"
expect_output "Last scrub: none"

reset "status fails when it can't establish the disk's state, though the backup is recent"
write_record
run status
expect_status 0
run --config "$W/config-missing.json" status
expect_status 1
expect_output "Backup disk: unknown; cannot resolve $W/missing"

reset "SIGTERM while open mounts closes the disk again"
start_waiting mount open
kill -TERM "$pid"
finish_waiting mount
expect_status 143
expect_commands "$attach" "$mount" "$umount" "$lock"
expect_unmounted
expect_locked

reset "a closed output pipe stops a run, which still closes the disk"
set +e
{
	PATH="$W/stubs:$PATH" "$tool" --config "$W/config.json"
	echo $? >"$W/status"
} 2>&1 | head -c 1 >/dev/null
set -e
status=$(<"$W/status")
expect_status 141
tail -n 2 "$W/log" | diff -u <(printf '%s\n' "$umount" "$lock") - >&2 || fail "didn't close the disk last"
expect_unmounted
expect_locked

reset "a run whose newest snapshots didn't reach the disk isn't recorded"
borrow
for subvolume in @home @root; do
	mkdir -p "$W/snapshots/$subvolume.20200101T0000"
	copy_on_disk "$subvolume.20200101T0000"
done
touch "$W/btrbk-unsent"
run --no-scrub
expect_status 1
expect_commands "$btrbk" "$flush"
expect_output "the newest snapshots of @home, @root aren't on the disk"
expect_unrecorded

reset "a failed flush fails the run, which isn't recorded, and skips the scrub"
echo 1 >"$W/flush-exit"
run
expect_status 1
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount" "$lock"
expect_output "btrfs exited with status 1"
expect_output "skipped, as the flush failed"
expect_unrecorded

reset "Ctrl-C during the flush stops the run before the scrub, which still closes the disk"
start_waiting flush
"$(type -P kill)" -s INT -- "-$pid"
finish_waiting flush
expect_status 130
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount" "$lock"
expect_output "Stopped by SIGINT"
expect_locked

reset "SIGQUIT, which Ctrl-\\ sends, stops a run like SIGINT rather than killing it"
# Sent to the tool alone while it waits to retry the unmount, as a command
# that died of it would dump core.
echo 1 >"$W/busy"
# shellcheck disable=SC2016 # The inner sh expands these.
PATH="$W/stubs:$PATH" setsid -w sh -c 'echo $$ >"$0"; exec "$@"' "$W/pid" \
	"$tool" --config "$config" --no-scrub >"$W/out" 2>&1 &
job=$!
for _ in $(seq 100); do
	if grep -q "retrying in 2 seconds" "$W/out"; then break; fi
	sleep 0.05
done
grep -q "retrying in 2 seconds" "$W/out" || fail "didn't retry the unmount"
kill -QUIT "$(<"$W/pid")"
set +e
wait "$job"
status=$?
set -e
expect_status 131
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount" "$umount" "$lock"
expect_output "Stopped by SIGQUIT"
expect_unmounted
expect_locked

reset "Ctrl-C while the copies are checked stops the run before the scrub"
start_waiting show
"$(type -P kill)" -s INT -- "-$pid"
finish_waiting show
expect_status 130
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount" "$lock"
expect_output "Stopped by SIGINT"
expect_unrecorded

reset "a backup is recorded as of the oldest of the subvolumes' newest snapshots"
borrow
mkdir -p "$W/snapshots/@root.20200101T0000"
copy_on_disk @root.20200101T0000
echo @home >"$W/btrbk-subvolumes"
run --no-scrub
expect_status 0
expect_output "a backup as of 2020-01-01 00:00"
expect_recorded_as_of 20200101T0000
run status
expect_status 1
expect_output "overdue"

reset "a mount of the disk by another path to its mapping counts, as btrfs may show it as /dev/dm-N"
map_disk
ln -s mapper/backup "$W/dm-0"
mount -t tmpfs -o nosuid,nodev "$W/dm-0" "$W/mnt"
: >"$W/mnt/.backup-disk"
write_record
run status
expect_status 0
expect_output "Backup disk: mounted on $W/mnt"
run close
expect_status 0
expect_commands "$umount" "$lock"
rm "$W/dm-0"

reset "a run refuses a bind mount of a directory on the disk"
map_disk
mount -t tmpfs "$W/mapper/backup" "$W/over/mnt"
mkdir "$W/over/mnt/sub"
mount --bind "$W/over/mnt/sub" "$W/mnt"
run --no-scrub
expect_status 1
expect_commands
expect_output "$W/mapper/backup[/sub] is mounted on $W/mnt"

reset "a copy that isn't read-only isn't recorded"
echo rw >"$W/btrbk-copy"
run --no-scrub
expect_status 1
expect_output "isn't a complete copy of $W/snapshots/@home."
expect_output "it isn't read-only, so the backup isn't recorded"
expect_unrecorded

reset "a copy received from another snapshot isn't recorded"
echo other >"$W/btrbk-copy"
run --no-scrub
expect_status 1
expect_output "its received UUID is uuid-other, not uuid-@home."
expect_unrecorded

reset "a snapshot that was itself received is matched by its received UUID"
echo relay >"$W/btrbk-copy"
run --no-scrub
expect_status 0
expect_recorded

reset "a symlinked scrub stamp doesn't count, and is replaced rather than followed"
borrow
echo secret >"$W/private"
chmod 600 "$W/private"
touch -d '1 day ago' "$W/private"
modified=$(stat -c %Y "$W/private")
ln -s "$W/private" "$stamp"
run
expect_status 0
expect_commands "$btrbk" "$flush" "$scrub"
expect_mode 600 "$W/private"
[[ $(stat -c %Y "$W/private") == "$modified" ]] || fail "touched the symlink's target"
[[ -f $stamp && ! -L $stamp ]] || fail "the stamp isn't a regular file"

reset "a disk's record of a failed scrub that can't be read makes a run scrub, and a clean scrub clears it"
borrow
touch "$stamp"
ln -s nowhere "$failed"
run
expect_status 0
expect_commands "$btrbk" "$flush" "$scrub"
expect_no_output "cannot tell whether the disk records a failed scrub"
[[ ! -e $failed && ! -L $failed ]] || fail "kept the disk's record of the failed scrub"

reset "stamps that aren't regular files don't count, and don't block"
borrow
mkfifo "$stamp"
run
expect_status 0
expect_commands "$btrbk" "$flush" "$scrub"
[[ -f $stamp ]] || fail "didn't replace the scrub stamp"
rm "$W/state/last-backup"
mkfifo "$W/state/last-backup"
run status
expect_status 1
expect_output "Last complete backup: unknown; $W/state/last-backup isn't a regular file"

reset "a stamp that can't be replaced keeps the old one"
borrow
write_record '3 days ago'
# A directory there that isn't empty can't be removed to make way.
mkdir -p "$W/state/last-backup.new/x"
run --no-scrub
expect_status 1
expect_output "cannot record the backup for status"
rm -r "$W/state/last-backup.new"
run status
expect_output "Last complete backup: 3 days ago"

reset "a state directory that is a file is left alone"
borrow
touch "$W/state"
chmod 600 "$W/state"
run --no-scrub
expect_status 1
expect_output "$W/state exists, but isn't a directory"
expect_mode 600 "$W/state"

reset "an existing state directory keeps its mode"
borrow
mkdir -m 700 "$W/state"
run --no-scrub
expect_status 0
expect_recorded
expect_mode 700 "$W/state"

reset "run and open refuse a disk partition path that can't be inspected"
config=$W/config-loop.json
for action in run open; do
	run "$action"
	expect_status 1
	expect_output "cannot tell whether $W/loop/backup exists"
done
expect_commands

reset "open, run, status and close work through a symlinked mount point"
config=$W/config-link.json
run open
expect_status 0
expect_mounted
: >"$W/log"
run --no-scrub
expect_status 0
expect_commands "btrbk -c W/config-link.btrbk --override=timestamp_format=long run --progress W/mnt-link/Host" "btrfs filesystem sync W/mnt-link"
expect_recorded
run status
expect_output "Backup disk: mounted on $W/mnt-link"
: >"$W/log"
run close
expect_status 0
expect_commands "umount W/mnt-link" "$lock"
expect_unmounted
expect_locked

reset "the state directory and stamps are readable whatever root's umask is"
borrow
umask 077
run --scrub
umask 022
expect_status 0
expect_mode 755 "$W/state"
expect_mode 644 "$W/state/last-backup"
expect_mode 644 "$stamp"

reset "the lock file is root's alone, even if it existed"
touch "$W/lock"
chmod 644 "$W/lock"
run close
expect_status 0
expect_mode 600 "$W/lock"

reset "a lock path that is a symlink or a FIFO is refused, without waiting or changing its mode"
echo secret >"$W/private"
chmod 644 "$W/private"
ln -s "$W/private" "$W/lock"
run close
expect_status 1
expect_commands
expect_output "cannot lock $W/lock"
expect_mode 644 "$W/private"
rm "$W/lock"
mkfifo -m 644 "$W/lock"
run close
expect_status 1
expect_output "cannot lock $W/lock"
# With a reader, opening it doesn't fail.
exec 8<>"$W/lock"
run close
exec 8<&-
expect_status 1
expect_commands
expect_output "$W/lock isn't a regular file"
expect_mode 644 "$W/lock"

reset "configuration errors are reported together"
cat >"$W/bad.json" <<JSON
{"device": "relative", "mountPoint": "/mnt/backup/", "target": "/mnt/backup/../etc", "stateDir": "",
 "overdueDays": 0, "other": 1}
JSON
set +e
"$tool" --config "$W/bad.json" status >"$W/out" 2>&1
status=$?
set -e
expect_status 2
for key in device mountPoint target stateDir; do
	expect_output "$key must be an absolute path without empty, . or .. parts"
done
expect_output "overdueDays must be a positive whole number"
expect_output "unknown setting other"
expect_output "mapper is missing"

reset "each subvolume must be one that btrbk names its snapshots after, before opening the disk"
for name in . .. a/b '@*' '@?' '@[ab]'; do
	sed "s|\"@root\"|\"$name\"|" "$W/config.json" >"$W/config-name.json"
	for action in run status; do
		run --config "$W/config-name.json" "$action"
		expect_status 2
		expect_output "subvolumes must be a non-empty list of subvolume names: not . or .., and without /, *, ? or ["
	done
done
expect_commands
expect_locked

reset "the lock file and the state directory must be outside the mount point"
run --config "$W/config-inside.json" status
expect_status 2
expect_output "lockFile must be outside mountPoint"
expect_output "stateDir must be outside mountPoint"

reset "the lock file must be outside the state directory"
run --config "$W/config-lock-state.json" status
expect_status 2
expect_output "lockFile must be outside stateDir"

reset "a later --config overrides an earlier one, and bad arguments are usage errors"
run --config "$W/bad.json" status
expect_status 2
run frob
expect_status 2
expect_output "unexpected argument: frob"

reset "--help shows the usage, once the settings load, which the package build relies on"
run --help
expect_status 0
expect_output "tells what it assumes, how to restore"
run --config "$W/config-inside.json" --help
expect_status 2
expect_output "lockFile must be outside mountPoint"

echo "btrbk-backup: all tests passed"
