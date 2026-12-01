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
  signal : Maybe Int

closingLine : Closing -> Line
closingLine c = MkLine "disk" c.ok c.note

||| The time of a stamp file, which records nothing else.
covering
stampTime : String -> IO (Either String (Maybe Integer))
stampTime path = do
  Right status <- fileStatus False path
    | Left FileNotFound => pure (Right Nothing)
    | Left err => pure (Left "cannot read \{path}: \{show err}")
  pure $ case status.kind of
    Regular => Right (Just status.modified)
    _ => Left "\{path} isn't a regular file"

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

||| The settings that a backup record holds. A record for other settings
||| doesn't count.
backupIdentity : Config -> List String
backupIdentity cfg =
  [ "device \{cfg.device}", "target \{cfg.target}", "volume \{cfg.volume}"
  , "snapshotDir \{cfg.snapshotDir}"
  ]
    ++ map ("subvolume " ++) cfg.subvolumes

||| A local copy of the disk's failed-scrub record, for `status` while the
||| disk is closed. It names the disk, so that a new disk starts afresh.
localScrubFailure : Config -> String
localScrubFailure cfg = "\{cfg.stateDir}/scrub-failed"

scrubIdentity : Config -> List String
scrubIdentity cfg = ["device \{cfg.device}"]

||| Exists from a scrub's start until its result is recorded, so that a scrub
||| whose result was lost, or that was stopped, leaves the disk's health
||| unknown. btrfs reports a stopped scrub alike, whatever it found.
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

||| The time of the local record at `path`, or Nothing when there is none, or
||| it names another disk.
covering
localRecord : Config -> (path : String) -> IO (Either String (Maybe Integer))
localRecord cfg path = do
  Right found <- readRecord path
    | Left err => pure (Left err)
  pure $ Right $ case found of
    Just (t, identity) => if identity == scrubIdentity cfg then Just t else Nothing
    Nothing => Nothing

export
covering
localFailure : Config -> IO (Either String (Maybe Integer))
localFailure cfg = localRecord cfg (localScrubFailure cfg)

||| What the last scrub found, with when it ran. Unfinished has when a scrub
||| whose result isn't recorded started.
public export
data ScrubRecord = NoScrub | Clean Integer | Unfinished Integer | Uncorrectable Integer

||| The local records, all that `status` knows while the disk is closed: a
||| failure, or a scrub without a recorded result.
export
covering
localScrub : Config -> IO (Either String ScrubRecord)
localScrub cfg = do
  -- The running record first: `scrub` removes it only after it has recorded
  -- a failure, or cleared earlier ones, so once it is gone, the failure
  -- record read next is current, though a scrub ends meanwhile.
  Right running <- localRecord cfg (localScrubRunning cfg)
    | Left err => pure (Left err)
  Right failed <- localFailure cfg
    | Left err => pure (Left err)
  pure $ Right $ case (failed, running) of
    (Just f, _) => Uncorrectable f
    (Nothing, Just r) => Unfinished r
    (Nothing, Nothing) => NoScrub

||| What the last scrub found, by the disk's records and the local ones. A
||| failure record wins until a clean scrub removes it, whatever the times.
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

||| Creates `dir`, or checks that it is a directory; True when it created it.
||| A mode applies whatever the umask.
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

||| Readable by `status` as any user, whatever umask root has under sudo. The
||| mode is set at creation, as an existing directory keeps its own.
ensureStateDir : Config -> IO (Either String ())
ensureStateDir cfg = map (const ()) <$> ensureDir (Just 0o755) cfg.stateDir

removeIfThere : String -> IO (Either String ())
removeIfThere file = do
  Left err <- removeFile file
    | Right () => pure (Right ())
  case err of
    FileNotFound => pure (Right ())
    _ => pure (Left "cannot remove \{file}: \{show err}")

removeRecord : String -> IO (Either String ())
removeRecord path = do
  Right () <- removeIfThere path
    | Left err => pure (Left err)
  Left err <- syncDirectory (parentDir path)
    | Right () => pure (Right ())
  pure $ case err of
    FileNotFound => Right ()
    _ => Left "cannot sync \{parentDir path}: \{show err}"

||| Atomically replaces the record at `path` with one that holds `contents`,
||| modified at `time`, in seconds since the epoch, or now. Any user can read
||| it, and a record reported as written survives a crash.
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

||| The override names the snapshots in the format that Snapshot reads,
||| whatever the configuration sets.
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

||| The `key: value` lines of `btrfs subvolume show`.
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

||| Checks that `copy` is a complete receive of `snapshot`, as a name alone
||| could be an interrupted receive: read-only, with the snapshot's received
||| UUID as its own, or else the snapshot's UUID.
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
    check : Snapshot -> IO (Either String ())
    check s = received "\{cfg.snapshotDir}/\{s.name}" "\{cfg.target}/\{s.name}"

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

||| Records locally a failed scrub, at `time` or now.
recordLocally : Config -> (time : Maybe Integer) -> IO (Either String ())
recordLocally cfg time = do
  Right () <- ensureStateDir cfg
    | Left err => pure (Left err)
  stamp time (scrubIdentity cfg) (localScrubFailure cfg)

||| btrfs scrub exits 0 also when it corrected errors, and 3 when some were
||| uncorrectable.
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

export
unfinished : (since : Integer) -> String
unfinished since = "a scrub started \{ago since} has no recorded result"

uncorrectable : Config -> (since : Integer) -> Line
uncorrectable cfg since = MkLine "scrub" False
  "the scrub \{ago since} found uncorrectable errors; \{scrubErrors cfg False}, and run `sudo btrbk-backup run --scrub` once they are dealt with"

||| A skipped scrub still fails the run while the last one found uncorrectable
||| errors, or has no recorded result.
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
    due : Integer -> Bool
    due since = since >= cfg.scrubIntervalDays * day

    notDue : Integer -> Line
    notDue since = MkLine "scrub" True
      "not due; the last one was \{ago since}, and they run every \{show cfg.scrubIntervalDays} days"

||| Copies the disk's failed-scrub record, with its time, to the state
||| directory when that lacks it, as after it was restored. With `unreadable`,
||| records that can't be read give a failing line; `run` leaves those to its
||| scrub step.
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

||| Reports write errors that would otherwise surface only at unmount, or not
||| at all for a disk left mounted.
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

||| The steps that need the disk mounted. A collected signal stops the run at
||| each signal check; the caller then closes the disk.
covering
work : Config -> ScrubWhen -> IO Outcome
work cfg when = do
  -- btrbk needs the target to exist.
  Right _ <- ensureDir Nothing cfg.target
    | Left err => pure (MkOutcome [MkLine "target" False err] Nothing)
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

||| `run`. It works in a mount namespace of its own, so that its mount of the
||| disk is visible only to it and its commands, and ends with it.
export
covering
backup : Config -> ScrubWhen -> L IO Outcome
backup cfg when = do
  Right () <- privateMounts
    | Left err => pure (MkOutcome [MkLine "disk" False "cannot get a mount namespace of its own: \{show err}"] Nothing)
  Nothing <- nextCollectedSignal
    | sig => pure (MkOutcome [] sig)
  Done u <- unlock cfg
    | Failed err () => pure (MkOutcome [MkLine "disk" False err] Nothing)
  Nothing <- nextCollectedSignal
    | sig => do
      closing <- lock cfg u
      pure (MkOutcome [closingLine closing] sig)
  Done m <- mount cfg u
    | Failed err u => do
      closing <- lock cfg u
      pure (MkOutcome [MkLine "disk" False err, closingLine closing] Nothing)
  kept <- liftIO (keepFailureLocally cfg False)
  outcome <- liftIO (work cfg when)
  closing <- close cfg m
  pure ({ lines $= (\ls => kept ++ ls ++ [closingLine closing]) } outcome)

||| `open`. It says where the disk is mounted before it lets go of the disk,
||| and closes the disk again when that can't be said.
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
  Done m <- mount cfg u
    | Failed err u => do
      closing <- lock cfg u
      pure (MkOutcome [MkLine "disk" False err, closingLine closing] Nothing)
  Nothing <- nextCollectedSignal
    | sig => do
      closing <- close cfg m
      pure (MkOutcome [closingLine closing] sig)
  kept <- liftIO (keepFailureLocally cfg True)
  Right () <- tell "mounted on \{cfg.mountPoint}; run `sudo btrbk-backup close` when done"
    | Left err => do
      closing <- close cfg m
      let unsaid = MkLine "disk" False "cannot say where the disk is mounted: \{show err}"
      -- A closed pipe raises SIGPIPE too.
      pure (MkOutcome (kept ++ [unsaid, closingLine closing]) !nextCollectedSignal)
  Nothing <- nextCollectedSignal
    | sig => do
      closing <- close cfg m
      pure (MkOutcome (kept ++ [closingLine closing]) sig)
  keepOpen m
  pure (MkOutcome kept Nothing)

||| `close`: unmounts and locks the disk, whether `open` or an interrupted
||| run left it open.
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
