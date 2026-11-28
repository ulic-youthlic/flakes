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

||| What the last scrub found, and False when it found uncorrectable errors,
||| its result isn't recorded, or its record can't be read or is dated in the
||| future, which could hide them. `mounted` says whether the disk is.
scrubLine : Config -> (mounted : Bool) -> (now : Integer) -> Either String ScrubRecord -> (String, Bool)
scrubLine cfg mounted now found = case found of
  Left err => ("unknown; \{err}", False)
  Right NoScrub => ("none", True)
  Right (Clean t) =>
    if t > now then (ahead (t - now), False)
    else ("\{ago (now - t)}, without uncorrectable errors", True)
  Right (Unfinished t) => ("unknown; \{unfinished (now - t)}", False)
  Right (Uncorrectable t) =>
    let which = if t > now then "at an unknown time" else ago (now - t)
    in ("\{which}, found uncorrectable errors; \{scrubErrors cfg mounted}", False)

||| The disk's state, and False when it couldn't be established, the last
||| scrub failed, or a mount of the disk lacks nosuid or nodev.
covering
disk : Config -> IO Bool
disk cfg = do
  Right state <- mountState cfg
    | Left err => closed "unknown; \{err}" False
  mapping <- mappingState cfg
  shown <- case (mapping, state) of
    (OtherMapping why, _) => closed "unknown; \{why}" False
    (OpenAs names, _) => closed (openAsShort names) True
    (OurMapping, _) => do
      Right Nothing <- stranded cfg
        | Right (Just why) => closed "unknown; \{closeFirst why}" False
        | Left err => closed "unknown; \{err}" False
      case state of
        MountedOther source => do
          Right points <- mappingMountPoints cfg
            | Left err => closed "unknown; \{err}" False
          closed "\{unlocked points}; \{source} is mounted on \{cfg.mountPoint}" True
        NotMounted => do
          Right points <- mappingMountPoints cfg
            | Left err => closed "unknown; \{err}" False
          closed (unlocked points) True
        MountedHere _ => do
          putStrLn "Backup disk: mounted on \{cfg.mountPoint}"
          let (text, ok) = scrubLine cfg True !time !(lastScrub cfg)
          putStrLn "Last scrub: \{text}"
          Right space <- fileSystemSpace cfg.mountPoint
            | Left err => do
              putStrLn "Space: unknown; \{show err}"
              pure False
          putStrLn "Space: \{fst (freeSpace space)}"
          pure ok
    (NoMapping, MountedOther source) => closed "not mounted; \{source} is mounted on \{cfg.mountPoint}" True
    (NoMapping, MountedHere _) => closed "unknown; \{staleMount cfg}" False
    (NoMapping, NotMounted) => do
      Right connected <- presence cfg.device
        | Left err => closed "unknown; \{err}" False
      closed (if connected then "connected, locked" else "not connected") True
  -- As `run` refuses such mounts of the disk, wherever they are, and they
  -- show the backups whoever opened the disk.
  exposed <- case mapping of
    OurMapping => mountOptions []
    OpenAs names => mountOptions names
    _ => pure True
  pure (shown && exposed)
  where
    ||| False if a mount of the disk, or of its mappings `others`, lacks nosuid
    ||| or nodev, or the mounts can't be read.
    mountOptions : (others : List String) -> IO Bool
    mountOptions others = do
      Right ms@(_ :: _) <- exposingMounts cfg others
        | Right [] => pure True
        | Left err => do putStrLn "Mount options: unknown; \{err}"; pure False
      putStrLn "Mount options: \{exposure ms}"
      pure False

    ||| The unlocked disk, with where else it is mounted, as a desktop's file
    ||| manager mounts it.
    unlocked : (points : List String) -> String
    unlocked [] = "unlocked, not mounted"
    unlocked points = "unlocked, mounted on \{joinBy ", " points}, not on \{cfg.mountPoint}"

    ||| A disk not mounted here, whose scrubs only the local records tell of.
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

||| What `status` found.
public export
record Health where
  constructor MkHealth
  ||| The last complete backup for the current settings isn't overdue, btrbk
  ||| would still back up exactly what it holds, the disk's state is known,
  ||| no mount of it lacks nosuid or nodev, and the last scrub, which while
  ||| the disk is closed only the local records tell of, found no
  ||| uncorrectable errors, and has a recorded result.
  healthy : Bool
  ||| btrbk's configuration is one that `run` refuses.
  misconfigured : Bool

||| What btrbk would back up, as `run` checks it before it opens the disk. Its
||| record holds what was checked, so it stays a backup of that, but `run`
||| would refuse to make another. As wildcard sources are refused, which only
||| root can expand, btrbk lists the same without root.
covering
configured : Config -> IO Health
configured cfg = do
  Left lines <- selection cfg True
    | Right () => pure (MkHealth True False)
  for_ lines $ \line =>
    putStrLn "Configuration: \{if line.label == configLabel then "" else "unknown; "}\{line.text}"
  pure (MkHealth False (any (\line => line.label == configLabel) lines))

export
covering
status : Config -> IO Health
status cfg = do
  now <- time
  recorded <- lastBackup cfg
  let (text, ok) = the (String, Bool) $ case recorded of
        Left err => ("unknown; \{err}", False)
        Right NoBackup => ("none recorded", False)
        Right OtherSettings => ("none recorded for the current disk, target and source", False)
        Right (BackupAt t) =>
          let age = now - t
          in if age < 0 then (ahead (negate age), False)
            else if age > cfg.overdueDays * day then ("\{ago age}, overdue", False)
            else (ago age, True)
  putStrLn "Last complete backup: \{text} (overdue after \{show cfg.overdueDays} days)"
  configuration <- configured cfg
  scrubbed <- disk cfg
  pure ({ healthy $= (&& ok && scrubbed) } configuration)
