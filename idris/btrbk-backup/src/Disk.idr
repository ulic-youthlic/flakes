||| The disk's state as linear tokens, `Unlocked` and `Mounted`, which only
||| this module creates and consumes, so that the compiler checks that every
||| path closes the disk again, or leaves it open on purpose.
module Disk

import Config
import Control.Linear.LIO
import Data.String
import Exec
import Script.Process
import State
import System
import System.File
import Text

%default total

||| Whether this run opened the disk, and so closes it again.
data Ownership = Owned | Borrowed

export
data Unlocked : Type where
  MkUnlocked : Ownership -> Unlocked

export
data Mounted : Type where
  MkMounted : Ownership -> Unlocked -@ Mounted

||| A step's result: the disk's new state, or why the step failed along with
||| the state the disk is still in.
public export
data Attempt : (from, to : Type) -> Type where
  Done : to -@ Attempt from to
  Failed : String -> from -@ Attempt from to

public export
record Closing where
  constructor MkClosing
  ok : Bool
  note : String

leave : Unlocked -@ L IO ()
leave (MkUnlocked _) = pure ()

||| Closes the mapping if this run opened it.
export
covering
lock : Config -> Unlocked -@ L IO Closing
lock cfg (MkUnlocked Borrowed) = pure (MkClosing True "left unlocked, as it was before")
lock cfg (MkUnlocked Owned) = do
  say "locking \{mapperName cfg}"
  Right () <- command ["cryptsetup", "close", mapperName cfg]
    | Left err => pure (MkClosing False "left unlocked: \{err}; `sudo btrbk-backup close` locks it once nothing uses it")
  pure (MkClosing True "locked")

||| Unlocks the disk, or borrows the mapping if it's open already.
export
covering
unlock : Config -> L1 IO (Attempt () Unlocked)
unlock cfg = do
  Right False <- mapped cfg
    | Right True => do
      say "\{cfg.mapper} is unlocked already, and stays unlocked"
      pure1 (Done (MkUnlocked Borrowed))
    | Left err => pure1 (Failed err ())
  Right True <- presence cfg.device
    | Right False => pure1 (Failed "the backup disk is not connected: \{cfg.device} is missing" ())
    | Left err => pure1 (Failed err ())
  say "unlocking \{cfg.device}"
  -- With the FIDO2 token if one is enrolled, else the passphrase after 10
  -- seconds.
  attached <- command
    [ "systemd-cryptsetup", "attach", mapperName cfg, cfg.device, "-"
    , "fido2-device=auto,token-timeout=10"
    ]
  -- So that udev has made the mapping's path, which the mount takes.
  ignore $ runCommand ["udevadm", "settle", "--timeout=10"]
  Right isMapped <- mapped cfg
    | Left err => pure1 (Failed err ())
  case (attached, isMapped) of
    (Right (), True) => pure1 (Done (MkUnlocked Owned))
    (Right (), False) => pure1 (Failed "systemd-cryptsetup succeeded, but \{cfg.mapper} is missing" ())
    (Left err, False) => pure1 (Failed err ())
    -- It opened the disk before it failed, as when stopped by Ctrl-C.
    (Left err, True) => do
      closing <- lock cfg (MkUnlocked Owned)
      pure1 (Failed "\{err}, though it had unlocked the disk; closing it again: \{closing.note}" ())

||| Unmounts the disk. Tries three times, as a process may still be finishing
||| with the disk, then lists the processes that use it.
covering
unmount : Config -> IO (Either String ())
unmount cfg = do
  say "unmounting \{cfg.mountPoint}"
  go 3
  where
    go : Nat -> IO (Either String ())
    go tries = do
      Left err <- command ["umount", cfg.mountPoint]
        | Right () => pure (Right ())
      case tries of
        S (S k) => do
          say "\{err}; retrying in 2 seconds"
          sleep 2
          go (S k)
        _ => do
          say "processes using \{cfg.mountPoint}:"
          ignore $ runCommand ["fuser", "-vm", cfg.mountPoint]
          pure (Left err)

||| Mounts the disk, or borrows the mount if it's mounted already. subvolid=5
||| mounts the filesystem's root, whatever its default subvolume; nosuid and
||| nodev keep the setuid files and device nodes in the backups inert.
export
covering
mount : Config -> Unlocked -@ L1 IO (Attempt Unlocked Mounted)
mount cfg u = do
  Right state <- mountState cfg
    | Left err => pure1 (Failed err u)
  case state of
    MountedHere => do
      say "\{cfg.mountPoint} is mounted already, and stays mounted"
      pure1 (Done (MkMounted Borrowed u))
    MountedOther source =>
      pure1 (Failed "\{source} is mounted on \{cfg.mountPoint}, not the backup disk" u)
    NotMounted => do
      say "mounting on \{cfg.mountPoint}"
      Right () <- command
        ["mount", "-o", "noatime,nosuid,nodev,compress=zstd,subvolid=5", cfg.mapper, cfg.mountPoint]
        | Left err => do
          -- It mounted the disk before it failed, as when stopped by Ctrl-C.
          Right MountedHere <- mountState cfg
            | _ => pure1 (Failed err u)
          Right () <- liftIO (unmount cfg)
            | Left err' => pure1 (Failed "\{err}, though it had mounted the disk, which stays mounted: \{err'}" u)
          pure1 (Failed "\{err}, though it had mounted the disk, which is unmounted again" u)
      pure1 (Done (MkMounted Owned u))

||| Unmounts and locks what this run opened.
export
covering
close : Config -> Mounted -@ L IO Closing
close cfg (MkMounted Borrowed u) = do
  leave u
  pure (MkClosing True "left mounted, as it was before")
close cfg (MkMounted Owned u) = do
  Right () <- liftIO (unmount cfg)
    | Left err => do
      leave u
      pure (MkClosing False "not unmounted: \{err}; `sudo btrbk-backup close` closes the disk once nothing uses it")
  closing <- lock cfg u
  pure ({ note $= ("unmounted, " ++) } closing)

||| Leaves the disk mounted after the run.
export
keepOpen : Mounted -@ L IO ()
keepOpen (MkMounted _ u) = leave u

public export
data Found : Type where
  FoundMounted : Mounted -@ Found
  FoundUnlocked : Unlocked -@ Found
  FoundLocked : Found

||| Takes charge of the disk as it is, so that closing unmounts and locks it.
||| Another filesystem on the mount point stays.
export
covering
adopt : Config -> L1 IO (Attempt () Found)
adopt cfg = do
  Right state <- mountState cfg
    | Left err => pure1 (Failed err ())
  Right isMapped <- mapped cfg
    | Left err => pure1 (Failed err ())
  case (isMapped, state) of
    (_, MountedHere) => pure1 (Done (FoundMounted (MkMounted Owned (MkUnlocked Owned))))
    (True, _) => pure1 (Done (FoundUnlocked (MkUnlocked Owned)))
    (False, _) => pure1 (Done FoundLocked)
