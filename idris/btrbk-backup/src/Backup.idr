||| The run, open and close commands.
module Backup

import Config
import Control.Linear.LIO
import Data.Either
import Data.List
import Data.List1
import Data.Maybe
import Data.String
import Disk
import Exec
import Script.File
import Script.Process
import Script.Time
import Selection
import Snapshot
import State
import System
import System.Directory
import System.File
import Text

%default total

public export
data ScrubWhen = WhenDue | Always | Never

public export
record Line where
  constructor MkLine
  label : String
  ok : Bool
  text : String

||| What a command did, for its summary and exit status.
public export
record Outcome where
  constructor MkOutcome
  lines : List Line
  ||| The SIGINT, SIGTERM or SIGHUP that stopped it.
  signal : Maybe Int

closingLine : Closing -> Line
closingLine c = MkLine "disk" c.ok c.note

||| The label of a line that reports an error in the configuration, which
||| makes the command exit 2.
export
configLabel : String
configLabel = "configuration"

configuration : String -> Line
configuration = MkLine configLabel False

||| The modification time of a stamp file, which is all it records, or Nothing
||| when there is none. statx needs no permission on the file, doesn't follow
||| a symlink, and doesn't open the file, which would block on a FIFO.
covering
stampTime : String -> IO (Either String (Maybe Integer))
stampTime path = do
  Right status <- fileStatus False path
    | Left FileNotFound => pure (Right Nothing)
    | Left err => pure (Left "cannot read \{path}: \{show err}")
  pure $ case status.kind of
    Regular => Right (Just status.modified)
    _ => Left "\{path} isn't a regular file"

||| A local record's time and lines, or Nothing when there is none.
covering
readRecord : String -> IO (Either String (Maybe (Integer, List String)))
readRecord path = do
  Right (status, contents) <- readRegular path
    | Left FileNotFound => pure (Right Nothing)
    | Left err => pure (Left "cannot read \{path}: \{show err}")
  pure $ case contents of
    Just text => Right (Just (status.modified, lines text))
    Nothing => Left "\{path} isn't a regular file"

||| Local, so `status` works without the disk.
backupRecord : Config -> String
backupRecord cfg = "\{cfg.stateDir}/last-backup"

||| What a backup is for, which its record holds: a backup to another disk or
||| target, from another volume or snapshot directory, or of other subvolumes,
||| such as before one was added, isn't one for the current settings. `run`
||| checks that btrbk backs up exactly these, and `status` that it still would.
backupIdentity : Config -> List String
backupIdentity cfg =
  [ "device \{cfg.device}", "target \{cfg.target}", "volume \{cfg.volume}"
  , "snapshotDir \{cfg.snapshotDir}"
  ]
    ++ map ("subvolume " ++) cfg.subvolumes

||| A local copy of the disk's record of a scrub that found uncorrectable
||| errors, so that `status` reports it while the disk is closed. It names the
||| disk, as a new disk starts afresh.
localScrubFailure : Config -> String
localScrubFailure cfg = "\{cfg.stateDir}/scrub-failed"

scrubIdentity : Config -> List String
scrubIdentity cfg = ["device \{cfg.device}"]

||| Made before a scrub starts, and removed once its result is recorded, so
||| that a scrub whose result was lost, as to a power failure, or that ended
||| without one, as when stopped, leaves the disk's health unknown. btrfs
||| reports a stopped scrub alike, whatever it found until then.
localScrubRunning : Config -> String
localScrubRunning cfg = "\{cfg.stateDir}/scrub-running"

||| The disk's record of its last scrub without uncorrectable errors.
scrubStamp : Config -> String
scrubStamp cfg = "\{cfg.mountPoint}/.btrbk-backup-scrub"

||| Made by a scrub that found uncorrectable errors, and removed by a clean one.
failedScrubStamp : Config -> String
failedScrubStamp cfg = "\{cfg.mountPoint}/.btrbk-backup-scrub-failed"

public export
data BackupRecord = NoBackup | OtherSettings | BackupAt Integer

||| When the newest backup that reached the disk was taken, if it was one for
||| the current settings.
export
covering
lastBackup : Config -> IO (Either String BackupRecord)
lastBackup cfg = do
  Right found <- readRecord (backupRecord cfg)
    | Left err => pure (Left err)
  pure $ Right $ case found of
    Nothing => NoBackup
    Just (t, identity) => if identity == backupIdentity cfg then BackupAt t else OtherSettings

||| When the local record at `path` was made for the configured disk.
covering
localRecord : Config -> (path : String) -> IO (Either String (Maybe Integer))
localRecord cfg path = do
  Right found <- readRecord path
    | Left err => pure (Left err)
  pure $ Right $ case found of
    Just (t, identity) => if identity == scrubIdentity cfg then Just t else Nothing
    Nothing => Nothing

||| When a scrub of the configured disk found uncorrectable errors, by the
||| local copy of its record.
export
covering
localFailure : Config -> IO (Either String (Maybe Integer))
localFailure cfg = localRecord cfg (localScrubFailure cfg)

||| What the last scrub found, and when it ran, or when one started whose
||| result isn't recorded.
public export
data ScrubRecord = NoScrub | Clean Integer | Unfinished Integer | Uncorrectable Integer

||| What the local records tell of the disk's scrubs, which is all `status`
||| knows of them while the disk is closed: a failure, or a scrub without a
||| recorded result.
export
covering
localScrub : Config -> IO (Either String ScrubRecord)
localScrub cfg = do
  -- The record of the scrub running first: `scrub` removes it only after it
  -- has recorded a failure, or removed the records of earlier ones, so when
  -- it is gone, the failure record read next is current, though a scrub ends
  -- meanwhile.
  Right running <- localRecord cfg (localScrubRunning cfg)
    | Left err => pure (Left err)
  Right failed <- localFailure cfg
    | Left err => pure (Left err)
  pure $ Right $ case (failed, running) of
    (Just f, _) => Uncorrectable f
    (Nothing, Just r) => Unfinished r
    (Nothing, Nothing) => NoScrub

||| What the last scrub found, by the disk's records and the local ones. A
||| failure stays on record until a clean scrub removes it, whatever the times
||| of the records, which a clock set back would put out of order, so that
||| later runs and `status` keep reporting it.
export
covering
lastScrub : Config -> IO (Either String ScrubRecord)
lastScrub cfg = do
  Right clean <- stampTime (scrubStamp cfg)
    | Left err => pure (Left err)
  Right failed <- stampTime (failedScrubStamp cfg)
    | Left err => pure (Left err)
  Right local <- localScrub cfg
    | Left err => pure (Left err)
  pure $ Right $ case (failed, local, clean) of
    (Just f, _, _) => Uncorrectable f
    (Nothing, NoScrub, Just c) => Clean c
    (Nothing, _, _) => local

||| Creates a directory whose parent exists, or checks that it is one. True
||| when it created it. With a mode, the directory has it from the start,
||| whatever the umask; else the one the umask leaves.
ensureDir : (mode : Maybe Int) -> String -> IO (Either String Bool)
ensureDir mode dir = do
  Left err <- maybe (createDir dir) (createDirectory dir) mode
    | Right () => do say "created \{dir}"; pure (Right True)
  case err of
    FileExists => do
      Right status <- fileStatus True dir
        | Left err => pure (Left "cannot inspect \{dir}: \{show err}")
      pure $ case status.kind of
        Directory => Right False
        _ => Left "\{dir} exists, but isn't a directory"
    _ => pure (Left "cannot create \{dir}: \{show err}")

||| Creates the state directory if needed, with a mode that lets `status` read
||| it as any user, whatever umask root has under sudo. It has it from the
||| start, as an existing directory keeps its own, which may be shared: one
||| that a crash left with another mode would keep that.
ensureStateDir : Config -> IO (Either String ())
ensureStateDir cfg = map (const ()) <$> ensureDir (Just 0o755) cfg.stateDir

||| Removes a file, if there is one.
removeIfThere : String -> IO (Either String ())
removeIfThere file = do
  Left err <- removeFile file
    | Right () => pure (Right ())
  case err of
    FileNotFound => pure (Right ())
    _ => pure (Left "cannot remove \{file}: \{show err}")

||| Removes a record, if there is one, and syncs its directory, so that the
||| removal survives a crash.
removeRecord : String -> IO (Either String ())
removeRecord path = do
  Right () <- removeIfThere path
    | Left err => pure (Left err)
  Left err <- syncDirectory (parentDir path)
    | Right () => pure (Right ())
  pure $ case err of
    FileNotFound => Right ()
    _ => Left "cannot sync \{parentDir path}: \{show err}"

||| Replaces a record with one that holds `contents`, modified now, or at
||| `time`, in seconds since the epoch. The new file is created beside it,
||| which follows no symlink the disk could hold, then renamed over it, so the
||| old one stays until the new one is complete. Its mode lets `status` read it
||| as any user, whatever umask root has under sudo. Both the file and the
||| rename are synced, so a record reported as written survives a crash.
stamp : (time : Maybe Integer) -> (contents : List String) -> String -> IO (Either String ())
stamp time contents path = do
  let new = "\{path}.new"
  Right () <- removeIfThere new
    | Left err => pure (Left err)
  Right () <- createNew new (unlines contents) 0o644 time
    | Left err => pure (Left "cannot create \{new}: \{show err}")
  Right () <- rename new path
    | Left err => pure (Left "cannot replace \{path}: \{show err}")
  Right () <- syncDirectory (parentDir path)
    | Left err => pure (Left "cannot sync \{parentDir path}: \{show err}")
  pure (Right ())

data Transfer = Complete | Partial | Aborted

||| Checks that btrbk would back up exactly what btrbk-backup checks and
||| records: each subvolume, under btrbk's default snapshot name, to the
||| target, and nothing else. btrbk's filter also matches volumes and
||| subvolumes, and then selects all of their targets, so a configuration whose
||| volume lies inside the target would select other targets as well. A
||| filter that selects nothing, which btrbk exits 2 for, other sends, or
||| missing ones, are errors in btrbk's configuration.
|||
||| Unless it's a dry run, btrbk takes the lock file that its configuration
||| may name, as it would to run, and exits 3 when it can't: it can't open
||| it, another btrbk runs, or the lock file is btrbk-backup's own, under any
||| name, which it holds. A dry run opens nothing, and lists all the same.
export
covering
selection : Config -> (dryRun : Bool) -> IO (Either (List Line) ())
selection cfg dryRun = do
  Right text <- readFile cfg.btrbkConfig
    | Left err => pure (Left [MkLine "target" False "cannot read \{cfg.btrbkConfig}: \{show err}"])
  [] <- pure (wildcards text)
    | wild => pure $ Left $ map
      (\line => configuration "btrbk's configuration has a wildcard source, and btrbk-backup needs each by name: \{line}")
      wild
  res <- commandOutput $
    ["btrbk", "-c", cfg.btrbkConfig] ++ (if dryRun then ["--dry-run"] else [])
      ++ ["--format=raw", "list", "config", cfg.target]
  pure $ case res of
    Right (Exited 0, text) => case sends text of
      Nothing => Left [MkLine "target" False "cannot read the output of `btrbk list config`"]
      Just ss => case differences cfg ss of
        [] => Right ()
        diffs => Left (map configuration diffs)
    Right (Exited 2, _) =>
      Left [configuration "btrbk list exited with status 2, as its configuration has an error, or no target \{cfg.target}; see its output above"]
    Right (Exited 3, _) => Left [MkLine "target" False
      "btrbk can't take its lock file (see its output above): it can't open it, another btrbk is running, or it's btrbk-backup's own, \{cfg.lockFile}"]
    Right (ended, _) => Left [MkLine "target" False "\{fromMaybe "" (failure "btrbk list" (Right ended))}; see its output above"]
    Left err => Left [MkLine "target" False (fromMaybe "" (failure "btrbk list" (Left err)))]

||| Limited to the target that passed the checks, if btrbk's configuration has
||| others. btrbk exits 2 when it has no such target. The override names the
||| snapshots in the format that Snapshot reads, whatever the configuration
||| sets in any section, as btrbk looks up an override before them.
runBtrbk : Config -> IO (Line, Transfer)
runBtrbk cfg = do
  say "running btrbk"
  res <- runCommand
    ["btrbk", "-c", cfg.btrbkConfig, "--override=timestamp_format=long", "run", "--progress", cfg.target]
  pure $ case res of
    Right (Exited 0) => (MkLine "btrbk" True "done", Complete)
    -- btrbk carried on with the other subvolumes.
    Right (Exited 10) => (MkLine "btrbk" False "some subvolumes failed; see btrbk's output above", Partial)
    _ => (MkLine "btrbk" False "\{fromMaybe "" (failure "btrbk" res)}; see its output above", Aborted)

||| The `key: value` lines of `btrfs subvolume show`, such as UUID, Received
||| UUID and Flags.
covering
subvolumeInfo : (path : String) -> IO (Either String (List (String, String)))
subvolumeInfo path = do
  res <- commandOutput ["btrfs", "subvolume", "show", path]
  pure $ case res of
    Right (Exited 0, text) => Right (mapMaybe field (lines text))
    Right (ended, _) => Left (fromMaybe "" (failure "btrfs subvolume show" (Right ended)))
    Left err => Left (fromMaybe "" (failure "btrfs subvolume show" (Left err)))
  where
    field : String -> Maybe (String, String)
    field line = case split (== ':') line of
      _ ::: [] => Nothing
      key ::: rest => Just (trim key, trim (joinBy ":" rest))

||| Checks that `copy` is a complete receive of `snapshot`: read-only, and
||| with the UUID that send gave it, which is the snapshot's received UUID if
||| it has one, else its own. A name alone could be an interrupted receive, or
||| any directory.
covering
received : (snapshot : String) -> (copy : String) -> IO (Either String ())
received snapshot copy = do
  Right local <- subvolumeInfo snapshot
    | Left err => pure (Left err)
  Right remote <- subvolumeInfo copy
    | Left err => pure (Left err)
  let sent = case lookup "Received UUID" local of
        Just "-" => lookup "UUID" local
        Nothing => lookup "UUID" local
        uuid => uuid
      incomplete = "\{copy} isn't a complete copy of \{snapshot}"
  pure $ case (sent, lookup "Received UUID" remote, words <$> lookup "Flags" remote) of
    (Just uuid, Just uuid', Just flags) =>
      if uuid' /= uuid then Left "\{incomplete}: its received UUID is \{uuid'}, not \{uuid}"
      else if not (elem "readonly" flags) then Left "\{incomplete}: it isn't read-only"
      else Right ()
    _ => Left "btrfs subvolume show didn't report the UUIDs and flags of \{snapshot} and \{copy}"

||| When the backup on the disk was taken: the oldest of the subvolumes' newest
||| local snapshots, provided they were all received on the disk. btrbk sends
||| only the snapshots that target_preserve keeps, so it can exit 0 without
||| sending this run's, and it may not have snapshotted every subvolume.
covering
recoveryPoint : Config -> IO (Either String Snapshot)
recoveryPoint cfg = do
  Right local <- listDir cfg.snapshotDir
    | Left err => pure (Left "cannot read \{cfg.snapshotDir}: \{show err}")
  Right sent <- listDir cfg.target
    | Left err => pure (Left "cannot read \{cfg.target}: \{show err}")
  let found : String -> Either String Snapshot
      found subvolume = case newest subvolume local of
        Just snapshot => if snapshot.name `elem` sent then Right snapshot else Left subvolume
        Nothing => Left subvolume
  case partitionEithers (map found cfg.subvolumes) of
    ([], snapshots) => do
      checks <- traverse check snapshots
      pure $ do
        sequence_ checks
        maybe (Left "there are no subvolumes") Right (head' (sortBy (comparing (.taken)) snapshots))
    (missing, _) => pure (Left "the newest snapshots of \{joinBy ", " missing} aren't on the disk")
  where
    ||| The copy itself must be on the disk, as `btrfs subvolume show` follows
    ||| a symlink, and would show a copy on any disk mounted below.
    check : Snapshot -> IO (Either String ())
    check s = do
      let copy = "\{cfg.target}/\{s.name}"
      Right () <- directoryOnDisk cfg copy
        | Left err => pure (Left err)
      received "\{cfg.snapshotDir}/\{s.name}" copy

||| Records the backup for `status`, if each subvolume's newest snapshot
||| reached the disk.
covering
recordBackup : Config -> IO Line
recordBackup cfg = do
  Right snapshot <- recoveryPoint cfg
    | Left err => pure (MkLine "record" False "\{err}, so the backup isn't recorded")
  Just taken <- localEpoch snapshot.time
    | Nothing => pure (MkLine "record" False "cannot convert \{snapshot.taken} to a time")
  Right () <- ensureStateDir cfg
    | Left err => pure (MkLine "record" False err)
  Right () <- stamp (Just taken) (backupIdentity cfg) (backupRecord cfg)
    | Left err => pure (MkLine "record" False "cannot record the backup for status: \{err}")
  pure (MkLine "record" True "a backup as of \{snapshot.taken}")

||| Records locally that a scrub of the disk found uncorrectable errors, now
||| or at `time`.
recordLocally : Config -> (time : Maybe Integer) -> IO (Either String ())
recordLocally cfg time = do
  Right () <- ensureStateDir cfg
    | Left err => pure (Left err)
  stamp time (scrubIdentity cfg) (localScrubFailure cfg)

||| btrfs scrub exits 0 also when it corrected errors, and 3 when some were
||| uncorrectable. A failure is also recorded locally, for `status` to report
||| while the disk is closed. Until the result is recorded, the local record
||| of the scrub running stays, and if it can't be made, the scrub is skipped.
covering
scrub : Config -> IO Line
scrub cfg = do
  Right () <- started
    | Left err => pure (MkLine "scrub" False "skipped, as recording that it started failed: \{err}")
  say "scrubbing \{cfg.mountPoint}, which reads all of its data"
  res <- runCommand ["btrfs", "scrub", "start", "-B", cfg.mountPoint]
  case res of
    Right (Exited 0) => do
      let found = "no uncorrectable errors"
      Right () <- stamp Nothing [] (scrubStamp cfg)
        | Left err => pure (MkLine "scrub" False "\{found}, but recording it failed: \{err}")
      Right () <- removeRecord (failedScrubStamp cfg)
        | Left err => pure (MkLine "scrub" False "\{found}, but clearing an earlier scrub's failure failed: \{err}")
      Right () <- removeRecord (localScrubFailure cfg)
        | Left err => pure (MkLine "scrub" False "\{found}, but clearing an earlier scrub's failure failed: \{err}")
      Right () <- removeRecord (localScrubRunning cfg)
        | Left err => pure (MkLine "scrub" False "\{found}, but recording it failed: \{err}")
      pure (MkLine "scrub" True found)
    Right (Exited 3) => do
      onDisk <- stamp Nothing [] (failedScrubStamp cfg)
      local <- recordLocally cfg Nothing
      -- The local record of the failure supersedes that of the scrub running.
      finished <- case local of
        Right () => removeRecord (localScrubRunning cfg)
        Left _ => pure (Right ())
      let unrecorded = case lefts [onDisk, local, finished] of
            [] => ""
            errs => ", and recording that failed: \{joinBy "; " errs}"
      pure (MkLine "scrub" False "found uncorrectable errors; \{scrubErrors cfg False}\{unrecorded}")
    _ => pure $ MkLine "scrub" False
      "\{fromMaybe "" (failure "btrfs scrub" res)}, so whether the disk has uncorrectable errors is unknown until a scrub finishes"
  where
    started : IO (Either String ())
    started = do
      Right () <- ensureStateDir cfg
        | Left err => pure (Left err)
      stamp Nothing (scrubIdentity cfg) (localScrubRunning cfg)

||| A scrub whose result isn't recorded, which leaves the disk's health
||| unknown.
export
unfinished : (since : Integer) -> String
unfinished since =
  let which = if since < 0 then "at an unknown time" else ago since
  in "a scrub started \{which} has no recorded result"

||| The failure that a scrub with uncorrectable errors left on record.
uncorrectable : Config -> (since : Integer) -> Line
uncorrectable cfg since =
  let which = if since < 0 then "a scrub" else "the scrub \{ago since}"
  in MkLine "scrub" False
       "\{which} found uncorrectable errors; \{scrubErrors cfg False}, and run `sudo btrbk-backup run --scrub` once they are dealt with"

||| A scrub left out, which still fails the run while the last one found
||| uncorrectable errors, or one has no recorded result.
covering
skipScrub : Config -> (why : String) -> IO Line
skipScrub cfg why = do
  now <- time
  pure $ case !(lastScrub cfg) of
    Right (Uncorrectable t) => uncorrectable cfg (now - t)
    Right (Unfinished t) => MkLine "scrub" False "\{why}, but \{unfinished (now - t)}"
    Right _ => MkLine "scrub" True why
    Left err => MkLine "scrub" False "\{why}, but \{err}"

||| Until a clean scrub, a failed one fails each run, due or not.
covering
scrubStep : Config -> ScrubWhen -> IO Line
scrubStep cfg Never = skipScrub cfg "skipped (--no-scrub)"
scrubStep cfg Always = scrub cfg
scrubStep cfg WhenDue = do
  now <- time
  Right found <- lastScrub cfg
    | Left err => do
      say "\{err}, so a scrub is due"
      scrub cfg
  case found of
    NoScrub => scrub cfg
    Unfinished t => do
      say "\{unfinished (now - t)}, so a scrub is due"
      scrub cfg
    Clean t => if due (now - t) then scrub cfg else pure (notDue (now - t))
    Uncorrectable t => if due (now - t) then scrub cfg else pure (uncorrectable cfg (now - t))
  where
    -- A record in the future means that the clock has gone back since.
    due : Integer -> Bool
    due since = since < 0 || since >= cfg.scrubIntervalDays * day

    notDue : Integer -> Line
    notDue since = MkLine "scrub" True
      "not due; the last one was \{ago since}, and they run every \{show cfg.scrubIntervalDays} days"

||| Copies the disk's record of a scrub that found uncorrectable errors to the
||| local one, with its time, when that is missing, as after the state
||| directory was restored, so that `status` reports it once the disk is
||| closed. Each command that has the disk mounted does so. A failing line
||| when that fails, and with `unreadable`, when the records can't be read,
||| which leaves unknown whether a copy is needed. `run` leaves those to its
||| scrub step, which reports them, or scrubs.
covering
keepFailureLocally : Config -> (unreadable : Bool) -> IO (List Line)
keepFailureLocally cfg unreadable = do
  Right (Just t) <- stampTime (failedScrubStamp cfg)
    | Right Nothing => pure []
    | Left err => unknown "cannot tell whether the disk records a failed scrub: \{err}"
  Right Nothing <- localFailure cfg
    | Right (Just _) => pure []
    | Left err => unknown "cannot tell whether \{cfg.stateDir} has the disk's record of a failed scrub: \{err}"
  Left err <- recordLocally cfg (Just t)
    | Right () => pure []
  pure [MkLine "scrub" False "cannot copy the disk's record of a failed scrub to \{cfg.stateDir}: \{err}"]
  where
    unknown : String -> IO (List Line)
    unknown why = pure (if unreadable then [MkLine "scrub" False why] else [])

||| Writes what btrbk received to the disk, reporting write errors that would
||| otherwise surface only at unmount, or not at all for a disk left mounted.
flush : Config -> IO (List Line)
flush cfg = do
  say "flushing \{cfg.mountPoint}"
  Right () <- command ["btrfs", "filesystem", "sync", cfg.mountPoint]
    | Left err => pure [MkLine "flush" False err]
  pure []

spaceLine : Config -> IO Line
spaceLine cfg = do
  Right space <- fileSystemSpace cfg.mountPoint
    | Left err => pure (MkLine "space" False "unknown: \{show err}")
  let (text, low) = freeSpace space
  pure (MkLine "space" True (if low then "low, only \{text}" else text))

||| The directories from the mount point down to the target's parent, which
||| `consistent` puts below the mount point.
targetParents : Config -> List String
targetParents cfg =
  let below = substr (length cfg.mountPoint + 1) (length cfg.target) cfg.target
  in map (joinBy "/" . (cfg.mountPoint ::)) (drop 1 (inits (init (split (== '/') below))))

||| The steps that need the disk mounted. As the run has a mount namespace of
||| its own, nothing else can unmount the disk or mount another filesystem in
||| its place meanwhile. Each signal check is a point where a collected signal
||| stops the run, before cleanup.
covering
work : Config -> ScrubWhen -> IO Outcome
work cfg when = do
  -- Before anything is written to the disk, as every mount of it shows the
  -- backups. Its own mount has the options, but one that it found, or one
  -- elsewhere, may lack them.
  Right [] <- exposingMounts cfg []
    | Right ms => pure (MkOutcome [MkLine "disk" False "not backed up, as it is \{exposure ms}"] Nothing)
    | Left err => pure (MkOutcome [MkLine "disk" False "not backed up, as \{err}"] Nothing)
  -- So that btrbk writes to the disk, and the snapshots checked are there.
  -- Each directory on the way must be one, not a symlink, which could lead
  -- off the disk, or elsewhere on it, such as to another host's backups,
  -- whose snapshots btrbk's retention would then delete. The parents first,
  -- as creating the target would follow a symlink there.
  Right () <- directories (targetParents cfg)
    | Left err => pure (MkOutcome [MkLine "target" False err] Nothing)
  Right _ <- ensureDir Nothing cfg.target
    | Left err => pure (MkOutcome [MkLine "target" False err] Nothing)
  Right () <- directoryOnDisk cfg cfg.target
    | Left err => pure (MkOutcome [MkLine "target" False err] Nothing)
  -- Again, just before btrbk runs, as its configuration may have changed
  -- while unlocking waited for a FIDO2 token or a passphrase. Now btrbk
  -- takes its lock file too, which may be on the disk, as it would to run.
  Right () <- selection cfg False
    | Left lines => pure (MkOutcome lines Nothing)
  -- For a signal since the disk was mounted, before the transfer starts.
  Nothing <- nextCollectedSignal
    | sig => pure (MkOutcome [] sig)
  (btrbk, transfer) <- runBtrbk cfg
  flushed <- flush cfg
  recorded <- case (transfer, flushed) of
    (Complete, []) => pure <$> recordBackup cfg
    _ => pure []
  let sent = btrbk :: flushed ++ recorded
  Nothing <- nextCollectedSignal
    | sig => pure (MkOutcome sent sig)
  -- A Ctrl-C while a command runs reaches only the command, so a failed flush
  -- may be the user stopping the run.
  scrubbed <- case (transfer, flushed) of
    (Aborted, _) => skipScrub cfg "skipped, as btrbk failed"
    (_, _ :: _) => skipScrub cfg "skipped, as the flush failed"
    _ => scrubStep cfg when
  Nothing <- nextCollectedSignal
    | sig => pure (MkOutcome (sent ++ [scrubbed]) sig)
  space <- spaceLine cfg
  pure (MkOutcome (sent ++ [scrubbed, space]) Nothing)
  where
    directories : List String -> IO (Either String ())
    directories [] = pure (Right ())
    directories (dir :: dirs) = do
      Right () <- directoryOnDisk cfg dir
        | Left err => pure (Left err)
      directories dirs

||| `run`: backs up to the disk, then closes what this run opened. It works in
||| a mount namespace of its own, so a disk that it mounts is visible to it and
||| the commands it runs alone, and that mount ends with the run.
export
covering
backup : Config -> ScrubWhen -> L IO Outcome
backup cfg when = do
  Right () <- privateMounts
    | Left err => pure (MkOutcome [MkLine "disk" False "cannot get a mount namespace of its own: \{show err}"] Nothing)
  -- So that a configuration that backs up anything else is refused before
  -- the disk is opened. It is checked again before btrbk runs.
  Right () <- liftIO (selection cfg True)
    | Left lines => pure (MkOutcome lines Nothing)
  Nothing <- nextCollectedSignal
    | sig => pure (MkOutcome [] sig)
  Done u <- unlock cfg
    | Failed err () => pure (MkOutcome [MkLine "disk" False err] Nothing)
  Nothing <- nextCollectedSignal
    | sig => do
      closing <- lock cfg u
      pure (MkOutcome [closingLine closing] sig)
  Done m <- mount cfg True u
    | Failed err u => do
      closing <- lock cfg u
      pure (MkOutcome [MkLine "disk" False err, closingLine closing] Nothing)
  kept <- liftIO (keepFailureLocally cfg False)
  outcome <- liftIO (work cfg when)
  closing <- close cfg m
  pure ({ lines $= (\ls => kept ++ ls ++ [closingLine closing]) } outcome)

||| `open`: unlocks and mounts the disk, and leaves it so. It says where before
||| it lets go of the disk, so that when that can't be said, as the output pipe
||| has closed, or its disk is full, it closes the disk again.
export
covering
openDisk : Config -> L IO Outcome
openDisk cfg = do
  Done u <- unlock cfg
    | Failed err () => pure (MkOutcome [MkLine "disk" False err] Nothing)
  Nothing <- nextCollectedSignal
    | sig => do
      closing <- lock cfg u
      pure (MkOutcome [closingLine closing] sig)
  Done m <- mount cfg False u
    | Failed err u => do
      closing <- lock cfg u
      pure (MkOutcome [MkLine "disk" False err, closingLine closing] Nothing)
  Nothing <- nextCollectedSignal
    | sig => do
      closing <- close cfg m
      pure (MkOutcome [closingLine closing] sig)
  kept <- liftIO (keepFailureLocally cfg True)
  exposed <- liftIO unsafe
  Right () <- tell "mounted on \{cfg.mountPoint}; run `sudo btrbk-backup close` when done"
    | Left err => do
      closing <- close cfg m
      let unsaid = MkLine "disk" False "cannot say where the disk is mounted: \{show err}"
      -- A closed pipe raises SIGPIPE too.
      pure (MkOutcome (kept ++ exposed ++ [unsaid, closingLine closing]) !nextCollectedSignal)
  Nothing <- nextCollectedSignal
    | sig => do
      closing <- close cfg m
      pure (MkOutcome (kept ++ exposed ++ [closingLine closing]) sig)
  keepOpen m
  pure (MkOutcome (kept ++ exposed) Nothing)
  where
    ||| Mounts that this run found, here or elsewhere, may lack the options
    ||| that it would use.
    unsafe : IO (List Line)
    unsafe = do
      Right ms@(_ :: _) <- exposingMounts cfg []
        | Right [] => pure []
        | Left err => pure [MkLine "disk" False err]
      pure [MkLine "disk" False (exposure ms)]

||| `close`: unmounts and locks the disk, whoever opened it.
export
covering
closeDisk : Config -> L IO Outcome
closeDisk cfg = do
  Done found <- adopt cfg
    | Failed err () => pure (MkOutcome [MkLine "disk" False err] Nothing)
  case found of
    FoundMounted m => do
      kept <- liftIO (keepFailureLocally cfg True)
      closing <- close cfg m
      pure (MkOutcome (kept ++ [closingLine closing]) Nothing)
    FoundUnlocked u => do
      closing <- lock cfg u
      pure (MkOutcome [closingLine closing] Nothing)
    FoundLocked => pure (MkOutcome [MkLine "disk" True "closed already"] Nothing)
