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
	# The stub btrbk gives the real one the configurations to read.
	REAL_BTRBK=$(type -P btrbk)
	export W REAL_BTRBK
	mkdir -p "$W"/{stubs,dev,mapper,by-id,mnt,over/mnt,media,snapshots}
	ln -s mnt "$W/mnt-link"
	# pool TARGET: btrbk's configuration of the settings' snapshot directory and
	# subvolumes, sent to TARGET.
	pool() {
		printf '%s\n' "volume $W" "  snapshot_dir snapshots" "  target $1" "  subvolume @home" "  subvolume @root"
	}
	# write_config NAME MOUNTPOINT [TARGET [BTRBK]]: writes NAME.json, and
	# NAME.btrbk, which the real btrbk reads for the stub, from BTRBK, or else
	# the pool's volume. Their timestamp format isn't the one that btrbk-backup
	# reads, which it overrides.
	write_config() {
		local target=${3:-$2/Host}
		printf '%s\n' "timestamp_format short" "${4:-$(pool "$target")}" >"$W/$1.btrbk"
		cat >"$W/$1.json" <<EOF
{
  "device": "$W/dev/backup",
  "mapper": "$W/mapper/backup",
  "mapperId": "$W/by-id/backup",
  "mountPoint": "$2",
  "btrbkConfig": "$W/$1.btrbk",
  "target": "$target",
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
	write_config config-over "$W/over/mnt"
	write_config config-deep "$W/mnt" "$W/mnt/sub/Host"
	write_config config-missing "$W/missing"
	write_config config-stray "$W/mnt" "$W/mnt/Host" "$(pool "$W/elsewhere")"
	# A volume inside the target, whose own target is elsewhere.
	write_config config-spill "$W/mnt" "$W/mnt/Host" "$(
		pool "$W/mnt/Host"
		printf '%s\n' "volume $W/mnt/Host" "  target $W/elsewhere" "  subvolume x"
	)"
	# The same volume, which btrbk selects only once the disk is mounted, as
	# if its configuration changed meanwhile: the stub adds NAME.btrbk.mounted.
	write_config config-wild "$W/mnt"
	printf '%s\n' "volume $W/mnt/Host" "  target $W/elsewhere" "  subvolume x" >"$W/config-wild.btrbk.mounted"
	# As the NixOS module writes nested attribute sets, which btrbk reads a
	# keyword at a time, whatever the indentation: a third subvolume, a volume
	# that takes @root, without a target, and a subvolume below the target.
	write_config config-nested "$W/mnt" "$W/mnt/Host" "$(printf '%s\n' "volume $W" "  snapshot_dir snapshots" \
		"  target $W/mnt/Host" "  subvolume @home" "   subvolume projects" "  subvolume @root")"
	write_config config-nested-volume "$W/mnt" "$W/mnt/Host" "$(printf '%s\n' "volume $W" "  snapshot_dir snapshots" \
		"  target $W/mnt/Host" "  subvolume @home" "   volume $W/data" "    subvolume x" "  subvolume @root")"
	write_config config-target-subvolume "$W/mnt" "$W/mnt/Host" "$(pool "$W/mnt/Host" | sed '3a\   subvolume y')"
	# A volume that the filter selects, with all its targets.
	write_config config-second-target "$W/mnt" "$W/mnt/Host" "$(pool "$W/mnt/Host" |
		sed "s|^volume $W\$|volume $W/mnt/Host|; 3a\  target $W/elsewhere")"
	sed -i "s|\"$W/snapshots\"|\"$W/mnt/Host/snapshots\"|" "$W/config-second-target.json"
	# Another subvolume, whose snapshots btrbk names as @root's.
	write_config config-renamed "$W/mnt" "$W/mnt/Host" "$(pool "$W/mnt/Host" |
		sed 's/@root$/projects\n    snapshot_name @root/')"
	# Wildcard sources, nested as the NixOS module writes them, in either case,
	# and another section for @root.
	write_config config-wildcard "$W/mnt" "$W/mnt/Host" "$(pool "$W/mnt/Host" | sed '4a\   subvolume @down*')"
	write_config config-wildcard-upper "$W/mnt" "$W/mnt/Host" "$(pool "$W/mnt/Host" | sed '4a\   SUBVOLUME @down*')"
	write_config config-duplicate "$W/mnt" "$W/mnt/Host" "$(pool "$W/mnt/Host" | sed '4a\   subvolume @root')"
	# A lock file that nobody can create, not even root.
	write_config config-lockfile "$W/mnt" "$W/mnt/Host" "$(
		echo "lockfile $W/missing/btrbk.lock"
		pool "$W/mnt/Host"
	)"
	# btrbk-backup's own lock file, through a symlink.
	ln -s lock "$W/lock-link"
	write_config config-shared-lock "$W/mnt" "$W/mnt/Host" "$(
		echo "lockfile $W/lock-link"
		pool "$W/mnt/Host"
	)"
	# A lock file in the target, which exists only while the disk is mounted.
	write_config config-disk-lock "$W/mnt" "$W/mnt/Host" "$(
		echo "lockfile $W/mnt/Host/btrbk.lock"
		pool "$W/mnt/Host"
	)"
	# Another subvolume of the same name, below the volume's top level.
	write_config config-staged "$W/mnt" "$W/mnt/Host" "$(pool "$W/mnt/Host" | sed 's|@root$|staging/@root|')"
	# A name with what btrbk reads as a comment, which the settings name in full.
	write_config config-comment "$W/mnt" "$W/mnt/Host" "$(pool "$W/mnt/Host" | sed 's/@root$/@root#2026/')"
	sed -i 's|"@root"|"@root#2026"|' "$W/config-comment.json"
	# btrbk's way to put the snapshots in the volume itself.
	write_config config-no-dir "$W/mnt" "$W/mnt/Host" "$(pool "$W/mnt/Host" | sed 's/snapshot_dir snapshots/snapshot_dir no/')"
	# @home from another host, though with the same paths, and @root to a file.
	write_config config-remote "$W/mnt" "$W/mnt/Host" "$(printf '%s\n' "volume ssh://elsewhere.invalid$W" \
		"  snapshot_dir snapshots" "  target $W/mnt/Host" "  subvolume @home" \
		"volume $W" "  snapshot_dir snapshots" "  target raw $W/mnt/Host" "  subvolume @root")"
	# A name that btrbk quotes in its output.
	write_config config-quote "$W/mnt" "$W/mnt/Host" "$(pool "$W/mnt/Host" | sed "s/@root\$/\"it's\"/")"
	sed -i "s|\"@root\"|\"it's\"|" "$W/config-quote.json"
	# The disk's partition behind a symlink loop, which can't be inspected.
	sed "s|\"$W/dev/backup\"|\"$W/loop/backup\"|" "$W/config.json" >"$W/config-loop.json"
	ln -s loop "$W/loop"
	# The lock file among the state records, as written, and through a symlink
	# to the state directory.
	sed "s|\"$W/lock\"|\"$W/state/last-backup\"|" "$W/config.json" >"$W/config-lock-state.json"
	sed "s|\"$W/lock\"|\"$W/state-link/lock\"|" "$W/config.json" >"$W/config-lock-alias.json"
	ln -s state "$W/state-link"
	# The lock and state below the mount point, else valid.
	sed "s|\"$W/state\"|\"$W/mnt/state\"|; s|\"$W/lock\"|\"$W/mnt\"|" "$W/config.json" >"$W/config-inside.json"
	# The same, through the real path below a symlinked mount point.
	sed "s|\"$W/state\"|\"$W/mnt/state\"|; s|\"$W/lock\"|\"$W/mnt/lock\"|" "$W/config-link.json" >"$W/config-alias.json"
	{
		echo "#!$(type -P bash)"
		cat <<'EOF'
set -euo pipefail
name=${0##*/}
# Commands that only look aren't logged.
case "$name $*" in
"btrfs subvolume "* | "udevadm settle "* | "btrbk "*" list "* | "lsblk "*) ;;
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
# mount_disk POINT [OPTIONS]: mounts the disk, a tmpfs with a file that marks
# it, with the nosuid and nodev among OPTIONS.
mount_disk() {
	local options
	options=$(tr , '\n' <<<"${2:-}" | grep -xE 'nosuid|nodev' | paste -sd ,) || true
	"$REAL_MOUNT" -t tmpfs ${options:+-o "$options"} "$W/mapper/backup" "$1"
	: >"$1/.backup-disk"
}
# Fails unless PATH leads to the disk.
on_disk() {
	[[ -e $1/.backup-disk ]] || { echo "$1 isn't the backup disk" >&2; exit 1; }
}
# With NAME-then, someone outside the run unmounts the disk, which the run
# found mounted, or mounts another filesystem over it, or mounts the disk's
# mapping elsewhere, as a desktop's file manager would, while the command NAME
# runs. They act in the tests' mount namespace, which the run left.
meanwhile() {
	case $(setting "$1-then" -) in
	unmount) nsenter --mount="$OUTER_NS" -- "$REAL_UMOUNT" -l "$W/mnt" ;;
	overmount) nsenter --mount="$OUTER_NS" -- "$REAL_MOUNT" -t tmpfs other "$W/mnt" ;;
	media) nsenter --mount="$OUTER_NS" -- "$REAL_MOUNT" -t tmpfs "$W/mapper/backup" "$W/media" ;;
	esac
}
case $name in
systemd-cryptsetup)
	# attach NAME DEVICE - OPTIONS. udev adds the identity link, which with
	# attach-other leads to another mapping, and with attach-unlinked not yet.
	[[ ! -e $W/fail-attach ]] || exit 1
	: >"$W/mapper/$2"
	if [[ -e $W/attach-unlinked ]]; then
		:
	elif [[ -e $W/attach-other ]]; then
		: >"$W/mapper/other"
		ln -s "$W/mapper/other" "$W/by-id/$2"
	else
		ln -s "$W/mapper/$2" "$W/by-id/$2"
	fi
	# Opened, but fails, as if stopped just after activating the mapping.
	[[ ! -e $W/fail-attach-late ]] || exit 1
	;;
lsblk)
	# --raw --noheadings --output NAME,TYPE DEVICE: the partition, and the
	# disk's mapping, unless stale, as if the disk came back after it was
	# unplugged before it was closed, and the mapping didn't; with open-as,
	# also the disk's mapping under the name in it, as udisks makes. Other
	# arguments fail, as real lsblk may reject them.
	[[ "$*" == "--raw --noheadings --output NAME,TYPE $W/dev/backup" ]] || { echo "lsblk: unexpected arguments: $*" >&2; exit 1; }
	echo "sdz1 part"
	if [[ -e $W/mapper/backup && ! -e $W/stale ]]; then echo "backup crypt"; fi
	if [[ -e $W/open-as ]]; then echo "$(<"$W/open-as") crypt"; fi
	;;
cryptsetup)
	# close NAME, which fails, as real cryptsetup does, while the mapping is
	# mounted anywhere: in the run's mount namespace, or in the tests'.
	if grep -qF " $W/mapper/$2 " /proc/self/mountinfo "$OUTER_MOUNTINFO"; then
		echo "Device $2 is still in use." >&2
		exit 5
	fi
	rm "$W/mapper/$2" "$W/by-id/$2"
	;;
mount)
	# -o OPTIONS SOURCE TARGET. tmpfs takes any source name, but the source
	# must exist. With mount-then swapped, the mapping's name has another
	# disk's mapping once the mount is done, as when someone closed the disk
	# and opened another under the name before the mount.
	[[ -e $3 ]] || { echo "mount: $3: special device does not exist" >&2; exit 32; }
	[[ ! -e $W/fail-mount ]] || exit 32
	pause mount
	mount_disk "$4" "$2"
	case $(setting mount-then -) in
	swapped) rm "$W/by-id/backup" ;;
	# Something mounted over the mount point's parent, so that the mount
	# point can't be inspected, as when that fails.
	hidden) "$REAL_MOUNT" -t tmpfs other "${4%/*}" ;;
	# Something mounted over the disk at once.
	covered) "$REAL_MOUNT" -t tmpfs other "$4" ;;
	esac
	# Mounted, but fails, as if stopped just after the kernel mounted it.
	[[ ! -e $W/fail-mount-late ]] || exit 32
	;;
umount)
	# With busy, fails as if busy. umount-then also makes the disk go, or
	# something else take its place, or mounts the disk again, or makes it go
	# and closes its mapping, or also opens another device under its name, as
	# if someone did so meanwhile.
	busy=$(setting busy 0)
	if ((busy > 0)); then
		echo $((busy - 1)) >"$W/busy"
		case $(setting umount-then -) in
		gone) "$REAL_UMOUNT" "$1" ;;
		replaced)
			"$REAL_UMOUNT" "$1"
			"$REAL_MOUNT" -t tmpfs other "$1"
			;;
		remounted)
			"$REAL_UMOUNT" "$1"
			mount_disk "$1"
			;;
		closed | swapped)
			"$REAL_UMOUNT" "$1"
			rm "$W/mapper/backup" "$W/by-id/backup"
			if [[ $(setting umount-then -) == swapped ]]; then : >"$W/mapper/backup"; fi
			;;
		esac
		echo "umount: $1: target is busy." >&2
		exit 32
	fi
	"$REAL_UMOUNT" "$1"
	;;
btrbk)
	# -c CONFIG [--override=timestamp_format=long] run --progress FILTER, or -c
	# CONFIG ARGS... list config FILTER, which the real btrbk gets as it is but
	# for CONFIG: it lists what FILTER selects, or exits 2 when it selects
	# nothing. CONFIG.mounted adds to CONFIG once the disk is mounted. btrbk also
	# exits 1 on SIGINT.
	trap 'echo "btrbk: caught SIGINT" >&2; exit 1' INT
	filter=${*: -1}
	config=$2
	if [[ -e $W/mnt/.backup-disk && -e $2.mounted ]]; then
		config=$W/btrbk-mounted.conf
		cat "$2" "$2.mounted" >"$config"
	fi
	if [[ " $* " == *" list config "* ]]; then
		# Waits as list-mounted when it lists again with the disk mounted.
		if [[ -e $W/mnt/.backup-disk ]]; then pause list-mounted; else pause list; fi
		exec "$REAL_BTRBK" -c "$config" "${@:3}"
	fi
	# Takes the lock file that CONFIG may name, as `btrbk run` does.
	sends=$("$REAL_BTRBK" -c "$config" --format=raw list config "$filter") || exit
	pause btrbk
	# Snapshots each source, or those that btrbk-subvolumes names, then sends
	# them unless target retention wouldn't keep them. A copy has the
	# snapshot's UUID as its received UUID, and is read-only. btrbk-copy spoils
	# that: `rw` leaves copies writable, `other` gives them another UUID,
	# `relay` makes the snapshots look received themselves, `link` puts the
	# copies elsewhere behind a symlink, and `mounted` on a filesystem mounted
	# where each copy should be.
	# Names the snapshots as the override says, or else in the short format
	# that the configurations set, which btrbk-backup can't read.
	if [[ " $* " == *" --override=timestamp_format=long "* ]]; then
		now=$(date +%Y%m%dT%H%M)
	else
		now=$(date +%Y%m%d)
	fi
	copy=$(setting btrbk-copy good)
	only=$(setting btrbk-subvolumes "")
	while read -r send; do
		[[ -n $send ]] || continue
		# The fields, which btrbk quotes as the shell reads them.
		eval "$send"
		if [[ -n $only && " $only " != *" $snapshot_name "* ]]; then continue; fi
		snapshot=$snapshot_name.$now
		mkdir -p "$snapshot_path/$snapshot"
		uuid=uuid-$snapshot
		if [[ $copy == relay ]]; then
			uuid=origin-$snapshot
			echo "$uuid" >"$snapshot_path/$snapshot/.received"
		fi
		if [[ -e $W/btrbk-unsent ]]; then continue; fi
		target=$target_path
		mkdir -p "$target"
		case $copy in
		link)
			mkdir -p "$W/elsewhere/$snapshot"
			ln -s "$W/elsewhere/$snapshot" "$target/$snapshot"
			;;
		mounted)
			mkdir -p "$target/$snapshot"
			"$REAL_MOUNT" -t tmpfs copy "$target/$snapshot"
			;;
		*) mkdir -p "$target/$snapshot" ;;
		esac
		if [[ $copy == other ]]; then uuid=uuid-other; fi
		echo "$uuid" >"$target/$snapshot/.received"
		if [[ $copy != rw ]]; then : >"$target/$snapshot/.readonly"; fi
	done <<<"$sends"
	meanwhile btrbk
	exit "$(setting btrbk-exit 0)"
	;;
btrfs)
	case $1 in
	scrub)
		# scrub start -B PATH
		meanwhile scrub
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
		meanwhile flush
		on_disk "$3"
		exit "$(setting flush-exit 0)"
		;;
	esac
	;;
esac
EOF
	} >"$W/stubs/stub"
	chmod +x "$W/stubs/stub"
	for command in systemd-cryptsetup cryptsetup mount umount btrbk btrfs fuser udevadm lsblk; do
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
OUTER_NS=/proc/$$/ns/mnt
OUTER_MOUNTINFO=/proc/$$/mountinfo
export W OUTER_NS OUTER_MOUNTINFO
# Shared, as systemd makes them, so that mounts would propagate between this
# namespace and a run's, unless the run makes its own private.
mount --make-rshared /

reset() {
	test=$1
	config=$W/config.json
	# A mount on over hides one on over/mnt.
	for point in over over/mnt mnt media; do
		while mountpoint -q "$W/$point"; do umount -R "$W/$point"; done
	done
	rm -rf "$W"/{busy,fail-attach,fail-attach-late,attach-other,attach-unlinked,open-as,stale,fail-mount,fail-mount-late,state,lock} "$W"/*-then
	rm -rf "$W"/{btrbk-exit,btrbk-unsent,btrbk-subvolumes,btrbk-copy,scrub-exit,flush-exit}
	rm -rf "$W"/{elsewhere,private}
	rm -rf "$W"/*-{wait,started,continue} "$W"/{mapper,by-id,snapshots}/*
	touch "$W/dev/backup"
	: >"$W/log"
	: >"$W/out"
}

# Opens the disk as if someone had before the run. udev links the identity to
# the mapping.
map_disk() {
	touch "$W/mapper/backup"
	ln -s "$W/mapper/backup" "$W/by-id/backup"
}

# Opens and mounts the disk as if someone had before the run.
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
mount="mount -o noatime,nosuid,nodev,compress=zstd,subvolid=5 W/by-id/backup W/mnt"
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

reset "a mount that something covers at once says how to unmount the disk that it may leave"
echo covered >"$W/mount-then"
run open
expect_status 1
expect_output "mount succeeded, but $W/mnt doesn't show the backup disk; the disk may still be mounted on $W/mnt, and \`sudo umount $W/mnt\` unmounts it"

reset "a run's mount that something covers at once ends with the run"
echo covered >"$W/mount-then"
run
expect_status 1
expect_output "mount succeeded, but $W/mnt doesn't show the backup disk; the disk may still be mounted on $W/mnt until this ends, where no one else sees it"
expect_no_output "sudo umount"
expect_unmounted

reset "run and open undo their mount of a disk that the mapping's name no longer leads to, and leave the mapping"
echo swapped >"$W/mount-then"
for action in run open; do
	run "$action"
	expect_status 1
	expect_output "$W/mnt doesn't show the backup disk: $W/mapper/backup is open, but isn't the backup disk's mapping: $W/by-id/backup is missing"
	expect_unmounted
	expect_unlocked
	rm "$W/mapper/backup"
done
expect_commands "$attach" "$mount" "$umount" "$attach" "$mount" "$umount"

reset "an attach that fails after unlocking the disk locks it again"
touch "$W/fail-attach-late"
run
expect_status 1
expect_commands "$attach" "$lock"
expect_output "though it had unlocked the disk; closing it again: locked"
expect_locked

reset "an attach that fails before udev shows the mapping to be the disk's says that it stays open"
touch "$W/fail-attach-late" "$W/attach-unlinked"
run
expect_status 1
expect_commands "$attach"
expect_output "systemd-cryptsetup exited with status 1, and $W/mapper/backup is open, but isn't the backup disk's mapping: $W/by-id/backup is missing; it stays open, as this run may not have opened it; \`sudo cryptsetup close backup\` closes it"
expect_unlocked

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
# The mount point leads to the disk's scrub status now.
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

reset "status counts a clean scrub dated in the future as unknown, as it could hide a failed one"
borrow
run --scrub
expect_status 0
touch -d '30 days' "$stamp"
run status
expect_status 1
expect_output "Last scrub: unknown; the record is "
expect_output "days in the future"
touch "$stamp"
run status
expect_status 0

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
# Only the disk's mount leads to its scrub status, not the bare mount point.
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
	rm -rf "$W/state/scrub-failed" "$W/mapper/backup" "$W/by-id/backup"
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

reset "a busy disk that someone unmounts meanwhile is locked, without another unmount"
echo 1 >"$W/busy"
echo gone >"$W/umount-then"
run --no-scrub
expect_status 0
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount" "$lock"
expect_output "$W/mnt isn't mounted any more"
expect_locked

reset "a busy disk that something else replaces meanwhile is left, as is the other mount"
echo 1 >"$W/busy"
echo replaced >"$W/umount-then"
run --no-scrub
expect_status 1
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount"
expect_output "other is mounted on $W/mnt now; that mount is left alone"
expect_unlocked

reset "a busy disk that is mounted again meanwhile is left, as that mount isn't this run's"
echo 1 >"$W/busy"
echo remounted >"$W/umount-then"
run --no-scrub
expect_status 1
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount"
expect_output "the disk was mounted on $W/mnt again meanwhile; that mount is left alone"
expect_unlocked

reset "a filesystem mounted over the disk outside the run doesn't reach it"
echo overmount >"$W/btrbk-then"
run
expect_status 0
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$scrub" "$umount" "$lock"
expect_no_output "isn't the backup disk"
expect_recorded
[[ ! -e $stamp ]] || fail "recorded the scrub on the filesystem mounted over the disk"
expect_locked

reset "a disk that the run found mounted stays the run's, though unmounted outside it meanwhile"
borrow
echo unmount >"$W/flush-then"
run
expect_status 0
expect_commands "$btrbk" "$flush" "$scrub"
expect_no_output "isn't the backup disk"
expect_output "no uncorrectable errors"
[[ ! -e $stamp ]] || fail "recorded the scrub below the mount point"

reset "a scrub failure is recorded though the disk is unmounted outside the run meanwhile"
borrow
echo unmount >"$W/scrub-then"
echo 3 >"$W/scrub-exit"
run
expect_status 1
expect_commands "$btrbk" "$flush" "$scrub"
expect_no_output "recording that failed"
[[ ! -e $failed ]] || fail "recorded the failed scrub below the mount point"
[[ -e $W/state/scrub-failed ]] || fail "didn't record the failed scrub locally"

reset "a mapping that someone closed meanwhile isn't closed again"
echo 1 >"$W/busy"
echo closed >"$W/umount-then"
run --no-scrub
expect_status 0
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount"
expect_output "$W/mapper/backup was closed meanwhile"

reset "another device opened under the mapping's name meanwhile is left open"
echo 1 >"$W/busy"
echo swapped >"$W/umount-then"
run --no-scrub
expect_status 1
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount"
expect_output "left alone: $W/mapper/backup is open, but isn't the backup disk's mapping"
expect_unlocked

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

reset "open reports a mount it finds without nosuid or nodev, and leaves it mounted"
map_disk
mount -t tmpfs -o nosuid "$W/mapper/backup" "$W/mnt"
: >"$W/mnt/.backup-disk"
run open
expect_status 1
expect_commands
expect_output "mounted on $W/mnt without nodev, so the setuid files and device nodes in the backups work there; \`sudo mount -o remount,nosuid,nodev $W/mnt\` makes them inert"
expect_mounted

reset "a run refuses a mount it finds without nosuid or nodev before it writes to the disk, and leaves it mounted"
map_disk
mount -t tmpfs -o nosuid "$W/mapper/backup" "$W/mnt"
: >"$W/mnt/.backup-disk"
run --no-scrub
expect_status 1
expect_commands
expect_output "not backed up, as it is mounted on $W/mnt without nodev, so the setuid files and device nodes in the backups work there; \`sudo mount -o remount,nosuid,nodev $W/mnt\` makes them inert"
expect_mounted
[[ ! -e $W/mnt/Host ]] || fail "created the target"

reset "a run refuses to back up to a disk that is mounted elsewhere without nosuid or nodev"
map_disk
mount -t tmpfs "$W/mapper/backup" "$W/media"
run --no-scrub
expect_status 1
expect_commands "$mount" "$umount"
expect_output "not backed up, as it is mounted on $W/media without nosuid and nodev, so the setuid files and device nodes in the backups work there; \`sudo mount -o remount,nosuid,nodev $W/media\` makes them inert"
expect_unmounted
expect_unlocked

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

reset "open says that the disk may still be mounted when it can't inspect the mount point after mounting"
config=$W/config-over.json
echo hidden >"$W/mount-then"
run open
expect_status 1
expect_output "the disk may still be mounted on $W/over/mnt, and \`sudo umount $W/over/mnt\` unmounts it"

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

reset "status shows where else the disk's mapping is mounted, as by a file manager"
map_disk
mount -t tmpfs "$W/mapper/backup" "$W/media"
run status
expect_output "Backup disk: unlocked, mounted on $W/media, not on $W/mnt"
# Also with another filesystem on the mount point.
mount -t tmpfs other "$W/mnt"
run status
expect_output "Backup disk: unlocked, mounted on $W/media, not on $W/mnt; other is mounted on $W/mnt"

reset "close says where else the disk is mounted when that keeps it from locking"
map_disk
mount -t tmpfs "$W/mapper/backup" "$W/media"
run close
expect_status 1
expect_commands "$lock"
expect_output "it is mounted on $W/media, so unmount it there, then run \`sudo btrbk-backup close\`"
expect_unlocked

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

reset "a run that a mount outside its namespace keeps from locking the disk says how to find that mount"
echo media >"$W/btrbk-then"
run --no-scrub
expect_status 1
expect_commands "$attach" "$mount" "$btrbk" "$flush" "$umount" "$lock"
expect_output "if it is mounted elsewhere, \`btrbk-backup status\` shows where: unmount it there, then run \`sudo btrbk-backup close\`"
expect_unlocked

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

reset "status fails on a mount of the disk without nosuid or nodev, here or elsewhere, which a run refuses"
write_record
map_disk
mount -t tmpfs -o nodev "$W/mapper/backup" "$W/mnt"
run status
expect_status 1
expect_output "Mount options: mounted on $W/mnt without nosuid, so the setuid files and device nodes in the backups work there; \`sudo mount -o remount,nosuid,nodev $W/mnt\` makes them inert"
mount -t tmpfs "$W/mapper/backup" "$W/media"
run status
expect_status 1
expect_output "Mount options: mounted on $W/mnt without nosuid; on $W/media without nosuid and nodev, so the setuid files and device nodes in the backups work there; \`sudo mount -o remount,nosuid,nodev <point>\` on each makes them inert"
umount "$W/mnt"
mount -t tmpfs -o nosuid,nodev "$W/mapper/backup" "$W/mnt"
run status
expect_status 1
expect_output "Mount options: mounted on $W/media without nosuid and nodev"
expect_no_output "on $W/mnt without"
umount "$W/media"
run status
expect_status 0
expect_no_output "Mount options"

reset "status fails on a mount without nosuid or nodev of the disk that someone else opened under another name"
write_record
echo luks-6511 >"$W/open-as"
mount -t tmpfs /dev/mapper/luks-6511 "$W/media"
run status
expect_status 1
expect_output "Backup disk: open as /dev/mapper/luks-6511, not by btrbk-backup"
expect_output "Mount options: mounted on $W/media without nosuid and nodev"
mount -o remount,bind,nosuid,nodev "$W/media"
run status
expect_status 0
expect_no_output "Mount options"

reset "the names of the disk's other mappings are read as lsblk escapes them, with spaces and non-ASCII characters"
write_record
# As lsblk --raw shows "Backup Disk" in any locale, and "Bäckup" in the C one.
printf '%s\n' 'Backup\x20Disk' >"$W/open-as"
mount -t tmpfs "/dev/mapper/Backup Disk" "$W/media"
run status
expect_status 1
expect_output "Backup disk: open as /dev/mapper/Backup Disk, not by btrbk-backup"
expect_output "Mount options: mounted on $W/media without nosuid and nodev"
run
expect_status 1
expect_output "\`sudo cryptsetup close 'Backup Disk'\` closes it"
umount "$W/media"
printf '%s\n' 'B\xc3\xa4ckup' >"$W/open-as"
mount -t tmpfs "/dev/mapper/Bäckup" "$W/media"
run status
expect_status 1
expect_output "Backup disk: open as /dev/mapper/Bäckup, not by btrbk-backup"
expect_output "Mount options: mounted on $W/media without nosuid and nodev"

reset "the commands that messages suggest quote paths that the shell would split"
mkdir "$W/Ben's disk"
write_record
map_disk
mount -t tmpfs "$W/mapper/backup" "$W/Ben's disk"
run status
expect_status 1
expect_output "\`sudo mount -o remount,nosuid,nodev '$W/Ben'\''s disk'\` makes them inert"
# The shell gives the command the path as one argument.
hint=$(grep -o "sudo mount -o remount[^\`]*" "$W/out")
# shellcheck disable=SC2329 # The eval calls it.
mount() { printf '%s\n' "$@" >"$W/hint-args"; }
eval "${hint#sudo }"
unset -f mount
diff <(printf '%s\n' -o remount,nosuid,nodev "$W/Ben's disk") "$W/hint-args" || fail "the hint splits the path"
umount "$W/Ben's disk"

reset "status fails when it can't establish the disk's state, though the backup is recent"
write_record
run status
expect_status 0
run --config "$W/config-missing.json" status
expect_status 1
expect_output "Backup disk: unknown; cannot resolve $W/missing"
touch "$W/mapper/backup"
run status
expect_status 1
expect_output "Backup disk: unknown; $W/mapper/backup is open, but isn't the backup disk's mapping"
rm "$W/mapper/backup"
mount -t tmpfs "$W/mapper/backup" "$W/mnt"
run status
expect_status 1
expect_output "Backup disk: unknown; $W/mnt is mounted from $W/mapper/backup, which doesn't exist"

reset "a disk that someone else opened under another name isn't taken for locked, and is left alone"
echo luks-6511 >"$W/open-as"
run
expect_status 1
expect_commands
expect_output "the backup disk is open as /dev/mapper/luks-6511, not by btrbk-backup; once it's unmounted, \`sudo cryptsetup close luks-6511\` closes it"
run close
expect_status 1
expect_commands
expect_output "the backup disk is open as /dev/mapper/luks-6511, not by btrbk-backup"
write_record
run status
expect_status 0
expect_output "Backup disk: open as /dev/mapper/luks-6511, not by btrbk-backup"

reset "a run refuses an open mapping whose partition is missing, which close closes"
map_disk
rm "$W/dev/backup"
run
expect_status 1
expect_commands
expect_output "$W/mapper/backup is open, but $W/dev/backup is missing"
run close
expect_status 0
expect_commands "$lock"
expect_locked

reset "status reports an open mapping whose partition is missing, mounted or not"
write_record
map_disk
rm "$W/dev/backup"
run status
expect_status 1
expect_output "Backup disk: unknown; $W/mapper/backup is open, but $W/dev/backup is missing; run \`sudo btrbk-backup close\`"
mount -t tmpfs -o nosuid,nodev "$W/mapper/backup" "$W/mnt"
run status
expect_status 1
expect_output "Backup disk: unknown; $W/mapper/backup is open, but $W/dev/backup is missing"
expect_no_output "Space"

reset "a mapping that outlived a disk unplugged before it was closed isn't taken for the disk's once the disk is back, and close closes it"
write_record
map_disk
touch "$W/stale"
run status
expect_status 1
expect_output "Backup disk: unknown; $W/mapper/backup is open, but not on $W/dev/backup, as the disk was unplugged before it was closed; run \`sudo btrbk-backup close\`"
run
expect_status 1
expect_commands
expect_output "$W/mapper/backup is open, but not on $W/dev/backup, as the disk was unplugged before it was closed; run \`sudo btrbk-backup close\`"
expect_unlocked
run close
expect_status 0
expect_commands "$lock"
expect_locked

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

reset "SIGTERM while btrbk's targets are listed stops the run before the disk is opened"
start_waiting list --no-scrub
kill -TERM "$pid"
finish_waiting list
expect_status 143
expect_commands
expect_output "Stopped by SIGTERM"
expect_unrecorded
expect_locked

reset "SIGTERM while btrbk's targets are listed again, with the disk mounted, stops the run before btrbk"
start_waiting list-mounted --no-scrub
kill -TERM "$pid"
finish_waiting list-mounted
expect_status 143
expect_commands "$attach" "$mount" "$umount" "$lock"
expect_output "Stopped by SIGTERM"
expect_unrecorded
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

reset "a run refuses a target that a symlink leads off the disk"
borrow
mkdir "$W/elsewhere"
ln -s "$W/elsewhere" "$W/mnt/Host"
run --no-scrub
expect_status 1
expect_commands
expect_output "$W/mnt/Host is a symlink"

reset "a run refuses a target that a symlink leads elsewhere on the disk, such as to another host's backups"
borrow
mkdir "$W/mnt/Other"
ln -s Other "$W/mnt/Host"
run --no-scrub
expect_status 1
expect_commands
expect_output "$W/mnt/Host is a symlink"
[[ -z $(ls -A "$W/mnt/Other") ]] || fail "btrbk sent to the directory the symlink leads to"
# The same for a directory on the way to the target.
config=$W/config-deep.json
ln -s Other "$W/mnt/sub"
mkdir "$W/mnt/Other/Host"
run --no-scrub
expect_status 1
expect_commands
expect_output "$W/mnt/sub is a symlink"
[[ -z $(ls -A "$W/mnt/Other/Host") ]] || fail "btrbk sent to the directory the symlink leads to"

reset "a run refuses a target on a filesystem mounted below the mount point"
borrow
mkdir "$W/mnt/Host"
mount -t tmpfs other "$W/mnt/Host"
run --no-scrub
expect_status 1
expect_commands
expect_output "$W/mnt/Host is on another filesystem than the backup disk"

reset "a run checks the target's parent before creating the target"
config=$W/config-deep.json
borrow
mkdir "$W/elsewhere"
ln -s "$W/elsewhere" "$W/mnt/sub"
run --no-scrub
expect_status 1
expect_commands
expect_output "$W/mnt/sub is a symlink"
[[ ! -e $W/elsewhere/Host ]] || fail "created the target off the disk"

reset "status and run see past a backup mount that a mount above hides"
config=$W/config-over.json
map_disk
mount -t tmpfs -o nosuid,nodev "$W/mapper/backup" "$W/over/mnt"
mount -t tmpfs other "$W/over"
mkdir "$W/over/mnt"
run status
expect_output "Backup disk: unlocked, not mounted"
run --no-scrub
expect_status 0
expect_commands "mount -o noatime,nosuid,nodev,compress=zstd,subvolid=5 W/by-id/backup W/over/mnt" \
	"btrbk -c W/config-over.btrbk --override=timestamp_format=long run --progress W/over/mnt/Host" "btrfs filesystem sync W/over/mnt" "umount W/over/mnt"

reset "a run refuses a bind mount of a directory on the disk"
map_disk
mount -t tmpfs "$W/mapper/backup" "$W/over/mnt"
mkdir "$W/over/mnt/sub"
mount --bind "$W/over/mnt/sub" "$W/mnt"
run --no-scrub
expect_status 1
expect_commands
expect_output "$W/mapper/backup[/sub] is mounted on $W/mnt"

reset "a run refuses a mapping that unlocking doesn't show to be the disk's, and leaves it open"
touch "$W/attach-other"
run
expect_status 1
expect_commands "$attach"
expect_output "$W/mapper/backup is open, but isn't the backup disk's mapping"
expect_output "it stays open"
expect_unlocked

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

reset "a run refuses btrbk's configuration without the checked target, before opening the disk, as a configuration error"
config=$W/config-stray.json
run --no-scrub
expect_status 2
expect_commands
expect_output "btrbk list exited with status 2, as its configuration has an error, or no target $W/mnt/Host"
[[ ! -e $W/elsewhere ]] || fail "btrbk sent to the unchecked target"
expect_locked

reset "a run refuses a btrbk filter that also selects another target, before opening the disk, as a configuration error"
config=$W/config-spill.json
run --no-scrub
expect_status 2
expect_commands
unchecked_x="btrbk would back up $W/mnt/Host/x to $W/elsewhere, with snapshots named $W/mnt/Host/x.<time>, which btrbk-backup doesn't check"
expect_output "$unchecked_x"
[[ ! -e $W/elsewhere ]] || fail "btrbk sent to the unchecked target"
expect_locked

reset "a run checks btrbk's selection again once the disk is mounted, which is a configuration error too"
config=$W/config-wild.json
run --no-scrub
expect_status 2
expect_commands "$attach" "$mount" "$umount" "$lock"
expect_output "$unchecked_x"
[[ ! -e $W/elsewhere ]] || fail "btrbk sent to the unchecked target"
expect_locked

# refused NAME MESSAGE...: a run with NAME.json and NAME.btrbk stops before
# opening the disk, with configuration errors that include each MESSAGE.
refused() {
	config=$W/$1.json
	shift
	run --no-scrub
	expect_status 2
	expect_commands
	for message; do
		expect_output "configuration  $message"
	done
	expect_locked
}

reset "a run refuses what btrbk's nested sections would back up, or not, as the NixOS module writes them"
refused config-nested \
	"btrbk would back up $W/projects to $W/mnt/Host, with snapshots named $W/snapshots/projects.<time>, which btrbk-backup doesn't check"
refused config-nested-volume "btrbk wouldn't back up @root to $W/mnt/Host with snapshots named $W/snapshots/@root.<time>"
refused config-target-subvolume \
	"btrbk would back up $W/y to $W/mnt/Host, with snapshots named $W/snapshots/y.<time>, which btrbk-backup doesn't check"

reset "a run refuses a subvolume that btrbk reads by another name, or names after another"
refused config-comment \
	"btrbk would back up $W/@root to $W/mnt/Host, with snapshots named $W/snapshots/@root.<time>, which btrbk-backup doesn't check" \
	"btrbk wouldn't back up @root#2026 to $W/mnt/Host with snapshots named $W/snapshots/@root#2026.<time>"
refused config-renamed \
	"btrbk would back up $W/projects to $W/mnt/Host, with snapshots named $W/snapshots/@root.<time>, which btrbk-backup doesn't check"

reset "a run refuses another target of what it backs up"
refused config-second-target \
	"btrbk would back up $W/mnt/Host/@home to $W/elsewhere, with snapshots named $W/mnt/Host/snapshots/@home.<time>, which btrbk-backup doesn't check"

reset "a run refuses another subvolume of the same name"
refused config-staged \
	"btrbk would back up $W/staging/@root to $W/mnt/Host, with snapshots named $W/snapshots/@root.<time>, which btrbk-backup doesn't check" \
	"btrbk wouldn't back up @root to $W/mnt/Host with snapshots named $W/snapshots/@root.<time>"

reset "a run refuses a subvolume that btrbk would make two snapshots of"
refused config-duplicate "btrbk's configuration names $W/@root more than once for $W/mnt/Host"

reset "run and status refuse a wildcard source, which btrbk can't expand without root, in either case"
write_record
for keyword in subvolume SUBVOLUME; do
	name="config-wildcard"
	if [[ $keyword == SUBVOLUME ]]; then name="config-wildcard-upper"; fi
	wildcard="btrbk's configuration has a wildcard source, and btrbk-backup needs each by name: $keyword @down*"
	refused "$name" "$wildcard"
	run status
	expect_status 2
	expect_output "Last complete backup: just now"
	expect_output "Configuration: $wildcard"
done

reset "a run stops before btrbk runs, and closes the disk, when btrbk can't take its lock file, here btrbk-backup's own"
config=$W/config-shared-lock.json
run --no-scrub
expect_status 1
expect_commands "$attach" "$mount" "$umount" "$lock"
expect_output "btrbk can't take its lock file (see its output above): it can't open it, another btrbk is running, or it's btrbk-backup's own, $W/lock"
expect_unrecorded
expect_locked
write_record
run status
expect_status 0

reset "btrbk's lock file may be on the disk, which a run takes only once it's mounted"
config=$W/config-disk-lock.json
run --no-scrub
expect_status 0
expect_commands "$attach" "$mount" "${btrbk/config/config-disk-lock}" "$flush" "$umount" "$lock"
expect_recorded
expect_locked

reset "status needs no access to the lock file that btrbk's configuration names"
write_record
run --config "$W/config-lockfile.json" status
expect_status 0
expect_no_output "Configuration:"

reset "status reports a configuration that a run refuses, though its backup is recent"
write_record
run --config "$W/config-nested.json" status
expect_status 2
expect_output "Last complete backup: just now"
expect_output "Configuration: btrbk would back up $W/projects to $W/mnt/Host, with snapshots named $W/snapshots/projects.<time>, which btrbk-backup doesn't check"
run status
expect_status 0
expect_no_output "Configuration:"

reset "a run refuses snapshots outside the snapshot directory"
refused config-no-dir \
	"btrbk would back up $W/@home to $W/mnt/Host, with snapshots named $W/@home.<time>, which btrbk-backup doesn't check" \
	"btrbk wouldn't back up @home to $W/mnt/Host with snapshots named $W/snapshots/@home.<time>"

reset "a run refuses a source on another host, and a target that receives files"
refused config-remote \
	"btrbk would back up ssh://elsewhere.invalid$W/@home to $W/mnt/Host, with snapshots named $W/snapshots/@home.<time>, which btrbk-backup doesn't check" \
	"btrbk would back up $W/@root to $W/mnt/Host as a raw target, with snapshots named $W/snapshots/@root.<time>, which btrbk-backup doesn't check"

reset "a subvolume whose name btrbk quotes is backed up"
config=$W/config-quote.json
run --no-scrub
expect_status 0
grep -qxF "subvolume it's" "$W/state/last-backup" || fail "didn't record the backup of it's"

reset "run, open and close refuse a disk partition path that can't be inspected"
config=$W/config-loop.json
for action in run open close; do
	run "$action"
	expect_status 1
	expect_output "cannot tell whether $W/loop/backup exists"
done
expect_commands

reset "a copy behind a symlink isn't recorded"
borrow
echo link >"$W/btrbk-copy"
run --no-scrub
expect_status 1
expect_output "$W/mnt/Host/@home."
expect_output "is a symlink, so the backup isn't recorded"
expect_unrecorded

reset "a copy on a filesystem mounted below the target isn't recorded"
borrow
echo mounted >"$W/btrbk-copy"
run --no-scrub
expect_status 1
expect_output "is on another filesystem than the backup disk, so the backup isn't recorded"
expect_unrecorded

reset "records in the future are unknown, and make a scrub due"
write_record '+84 hours'
borrow
touch -d '+84 hours' "$stamp"
run status
expect_status 1
expect_output "Last complete backup: unknown; the record is 3 days in the future"
expect_output "Last scrub: unknown; the record is 3 days in the future"
run
expect_status 0
expect_commands "$btrbk" "$flush" "$scrub"

reset "run and close refuse a mapping with the disk's name from another disk"
touch "$W/mapper/backup"
run
expect_status 1
expect_commands
expect_output "$W/mapper/backup is open, but isn't the backup disk's mapping"
mount -t tmpfs "$W/mapper/backup" "$W/mnt"
run close
expect_status 1
expect_commands
expect_output "isn't the backup disk's mapping"
expect_mounted
expect_unlocked
run status
expect_output "Backup disk: unknown; $W/mapper/backup is open, but isn't the backup disk's mapping"
expect_no_output "Last scrub"
expect_no_output "Space"

reset "run and close refuse a mapping that the disk's identity link doesn't lead to"
touch "$W/mapper/backup" "$W/mapper/other"
ln -s "$W/mapper/other" "$W/by-id/backup"
run
expect_status 1
expect_commands
expect_output "$W/mapper/backup is open, but isn't the backup disk's mapping: it is"
mount -t tmpfs "$W/mapper/backup" "$W/mnt"
run close
expect_status 1
expect_commands
expect_mounted
expect_unlocked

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

reset "the lock file and the state directory must be outside the mount point where they lead"
config=$W/config-alias.json
run
expect_status 2
expect_commands
expect_output "lockFile must be outside mountPoint, but $W/mnt/lock leads to"
expect_output "stateDir must be outside mountPoint, but $W/mnt/state leads to"

reset "the lock file must be outside the state directory, as written and where it leads"
run --config "$W/config-lock-state.json" status
expect_status 2
expect_output "lockFile must be outside stateDir"
mkdir "$W/state"
config=$W/config-lock-alias.json
run
expect_status 2
expect_commands
expect_output "lockFile must be outside stateDir, but $W/state-link/lock leads to $W/state/lock, inside $W/state"

reset "a later --config overrides an earlier one, and bad arguments are usage errors"
run --config "$W/bad.json" status
expect_status 2
run frob
expect_status 2
expect_output "unexpected argument: frob"

reset "--help shows the usage"
run --help
expect_status 0
expect_output 'Ctrl-C, Ctrl-\ or SIGTERM stops a run'

echo "btrbk-backup: all tests passed"
