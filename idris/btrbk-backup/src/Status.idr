||| `status`: when the last complete backup was taken, and the disk's state.
||| Needs no root and no disk, as `run` records each backup whose snapshots all
||| reached the disk.
module Status

import Backup
import Config
import Data.String
import Script.File
import State
import System
import System.File
import Text

%default total

||| What the last scrub found; False when it found uncorrectable errors, or
||| its result is unknown.
scrubLine : Config -> (mounted : Bool) -> (now : Integer) -> Either String ScrubRecord -> (String, Bool)
scrubLine cfg mounted now found = case found of
  Left err => ("unknown; \{err}", False)
  Right NoScrub => ("none", True)
  Right (Clean t) => ("\{ago (now - t)}, without uncorrectable errors", True)
  Right (Unfinished t) => ("unknown; \{unfinished (now - t)}", False)
  Right (Uncorrectable t) =>
    ("\{ago (now - t)}, found uncorrectable errors; \{scrubErrors cfg mounted}", False)

||| The disk's state; False when it is unknown, or the last scrub failed.
covering
disk : Config -> IO Bool
disk cfg = do
  Right state <- mountState cfg
    | Left err => closed "unknown; \{err}" False
  Right isMapped <- mapped cfg
    | Left err => closed "unknown; \{err}" False
  case (isMapped, state) of
    (_, MountedHere) => do
      putStrLn "Backup disk: mounted on \{cfg.mountPoint}"
      let (text, ok) = scrubLine cfg True !time !(lastScrub cfg)
      putStrLn "Last scrub: \{text}"
      Right space <- fileSystemSpace cfg.mountPoint
        | Left err => do
          putStrLn "Space: unknown; \{show err}"
          pure False
      putStrLn "Space: \{fst (freeSpace space)}"
      pure ok
    (True, _) => closed "unlocked, not mounted" True
    (False, _) => do
      Right connected <- presence cfg.device
        | Left err => closed "unknown; \{err}" False
      closed (if connected then "connected, locked" else "not connected") True
  where
    ||| A disk not mounted, whose scrubs only the local records tell of.
    closed : (state : String) -> (known : Bool) -> IO Bool
    closed state known = do
      putStrLn "Backup disk: \{state}"
      now <- time
      scrubbed <- case !(localScrub cfg) of
        Right NoScrub => pure True
        found => do
          let (text, ok) = scrubLine cfg False now found
          putStrLn "Last scrub: \{text}"
          pure ok
      pure (known && scrubbed)

||| True when the last complete backup for the current settings is recent, the
||| disk's state is known, and the last scrub has a result without
||| uncorrectable errors.
export
covering
status : Config -> IO Bool
status cfg = do
  now <- time
  recorded <- lastBackup cfg
  let (text, ok) = the (String, Bool) $ case recorded of
        Left err => ("unknown; \{err}", False)
        Right NoBackup => ("none recorded", False)
        Right OtherSettings => ("none recorded for the current disk, target and source", False)
        Right (BackupAt t) =>
          let age = now - t
          in if age > cfg.overdueDays * day then ("\{ago age}, overdue", False) else (ago age, True)
  putStrLn "Last complete backup: \{text} (overdue after \{show cfg.overdueDays} days)"
  scrubbed <- disk cfg
  pure (ok && scrubbed)
