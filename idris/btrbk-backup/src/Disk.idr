||| The backup disk's state as linear tokens: `Unlocked` while the mapping is
||| open, `Mounted` while it's mounted. Every token must be used exactly once,
||| so the compiler checks that every code path closes the disk again, or
||| leaves it open on purpose. Only this module creates and consumes tokens.
module Disk

import Config
import Control.Linear.LIO
import Data.String
import Exec
import Script.File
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
  ||| With the unique ID of the mount, so that closing unmounts only the mount
  ||| that this run made or found, not one put in its place, even another
  ||| mount of the disk.
  MkMounted : Ownership -> (mountId : Integer) -> Unlocked -@ Mounted

||| A step's result: the disk's new state, or why the step failed along with
||| the state the disk is still in.
public export
data Attempt : (from, to : Type) -> Type where
  Done : to -@ Attempt from to
  Failed : String -> from -@ Attempt from to

||| What closing did, for the summary.
public export
record Closing where
  constructor MkClosing
  ok : Bool
  note : String

leave : Unlocked -@ L IO ()
leave (MkUnlocked _) = pure ()

||| Closes the mapping if this run opened it. cryptsetup closes it by name, so
||| the name must still be the disk's: someone may have closed it meanwhile,
||| and opened another device under the name.
export
covering
lock : Config -> Unlocked -@ L IO Closing
lock cfg (MkUnlocked Borrowed) = pure (MkClosing True "left unlocked, as it was before")
lock cfg (MkUnlocked Owned) = do
  case !(mappingState cfg) of
    NoMapping => pure (MkClosing True "\{cfg.mapper} was closed meanwhile")
    OtherMapping why => pure (MkClosing False "left alone: \{why}")
    OpenAs names => pure (MkClosing False "left alone: \{cfg.mapper} was closed meanwhile, and \{openAs names}")
    OurMapping => do
      say "locking \{mapperName cfg}"
      Right () <- command ["cryptsetup", "close", mapperName cfg]
        | Left err => do
          -- A mount elsewhere, as a desktop's file manager makes, keeps it busy.
          -- `run` sees only its own mount namespace, so it may not find one.
          hint <- case !(mappingMountPoints cfg) of
            Right points@(_ :: _) =>
              pure "; it is mounted on \{joinBy ", " points}, so unmount it there, then run `sudo btrbk-backup close`"
            _ => pure
              "; if it is mounted elsewhere, `btrbk-backup status` shows where: unmount it there, then run `sudo btrbk-backup close`"
          pure (MkClosing False "left unlocked: \{err}\{hint}")
      pure (MkClosing True "locked")

||| Unlocks the disk, or borrows the mapping if it's open already.
export
covering
unlock : Config -> L1 IO (Attempt () Unlocked)
unlock cfg = do
  mapping <- mappingState cfg
  Right connected <- presence cfg.device
    | Left err => pure1 (Failed err ())
  case (mapping, connected) of
    (OtherMapping why, _) => pure1 (Failed why ())
    (OpenAs names, _) => pure1 (Failed "\{openAs names}; \{closeHint names}" ())
    (OurMapping, _) => do
      Right Nothing <- stranded cfg
        | Right (Just why) => pure1 (Failed (closeFirst why) ())
        | Left err => pure1 (Failed err ())
      say "\{cfg.mapper} is unlocked already, and stays unlocked"
      pure1 (Done (MkUnlocked Borrowed))
    (NoMapping, False) => pure1 (Failed "the backup disk is not connected: \{cfg.device} is missing" ())
    (NoMapping, True) => do
      say "unlocking \{cfg.device}"
      -- With the FIDO2 token if one is enrolled, else the passphrase after 10
      -- seconds.
      attached <- command
        [ "systemd-cryptsetup", "attach", mapperName cfg, cfg.device, "-"
        , "fido2-device=auto,token-timeout=10"
        ]
      -- attach succeeds too when a mapping with the name has appeared since
      -- the check, and udev may add the identity link only after it returns.
      ignore $ runCommand ["udevadm", "settle", "--timeout=10"]
      mapping <- mappingState cfg
      Right () <- pure attached
        | Left err => case mapping of
          -- It opened the disk before it failed, as when stopped by Ctrl-C.
          OurMapping => do
            closing <- lock cfg (MkUnlocked Owned)
            pure1 (Failed "\{err}, though it had unlocked the disk; closing it again: \{closing.note}" ())
          NoMapping => pure1 (Failed err ())
          -- It may have opened it, before udev added the identity link.
          OpenAs names => pure1 (Failed "\{err}, and \{openAs names}; \{closeHint names}" ())
          OtherMapping why => pure1 (Failed "\{err}, and \{leftOpen why}" ())
      case mapping of
        OurMapping => pure1 (Done (MkUnlocked Owned))
        NoMapping => pure1 (Failed "systemd-cryptsetup succeeded, but \{cfg.mapper} is missing" ())
        OpenAs names => pure1 (Failed "systemd-cryptsetup succeeded, but \{openAs names}" ())
        OtherMapping why => pure1 (Failed (leftOpen why) ())
  where
    ||| A mapping under the disk's name that isn't shown to be the disk's,
    ||| which the run leaves alone.
    leftOpen : (why : String) -> String
    leftOpen why =
      "\{why}; it stays open, as this run may not have opened it; `sudo cryptsetup close \{shellWord (mapperName cfg)}` closes it"

||| Unmounts the mount with unique ID `id`. Before each try, checks that the
||| mount point still shows it, as someone may have unmounted it, or mounted
||| the disk again or something else there, meanwhile. Tries three times, as a
||| process may still be finishing with the disk, then lists the processes that
||| use it.
covering
unmount : Config -> (id : Integer) -> IO (Either String ())
unmount cfg id = do
  say "unmounting \{cfg.mountPoint}"
  go 3
  where
    ||| True while the mount is there to unmount.
    present : IO (Either String Bool)
    present = do
      Right now <- mountNow cfg id
        | Left err => pure (Left err)
      pure $ case now of
        StillMounted => Right True
        Unmounted => Right False
        Replaced why => Left "\{why}; that mount is left alone"

    go : Nat -> IO (Either String ())
    go tries = do
      Right True <- present
        | Right False => do
          say "\{cfg.mountPoint} isn't mounted any more"
          pure (Right ())
        | Left err => pure (Left err)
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

||| Mounts the disk, or borrows the mount if it's mounted already. It mounts
||| the identity link, which leads to the disk's mapping whatever happened to
||| the name since it was unlocked. subvolid=5 mounts the filesystem's root,
||| whatever its default subvolume; nosuid and nodev keep the setuid files and
||| device nodes in the backups inert while the disk is open for restoring.
||| `ownNamespace` says whether this is in a mount namespace of the process's
||| own, whose mounts end with it.
export
covering
mount : Config -> (ownNamespace : Bool) -> Unlocked -@ L1 IO (Attempt Unlocked Mounted)
mount cfg ownNamespace u = do
  Right state <- mountState cfg
    | Left err => pure1 (Failed err u)
  case state of
    MountedHere ids => do
      say "\{cfg.mountPoint} is mounted already, and stays mounted"
      verified Borrowed ids.unique u
    MountedOther source =>
      pure1 (Failed "\{source} is mounted on \{cfg.mountPoint}, not the backup disk" u)
    NotMounted => do
      say "mounting on \{cfg.mountPoint}"
      Right () <- command
        ["mount", "-o", "noatime,nosuid,nodev,compress=zstd,subvolid=5", cfg.mapperId, cfg.mountPoint]
        | Left err => do
          -- It mounted the disk before it failed, as when stopped by Ctrl-C.
          Right (MountedHere ids) <- mountState cfg
            | _ => pure1 (Failed err u)
          Right () <- liftIO (unmount cfg ids.unique)
            | Left err' => pure1 (Failed "\{err}, though it had mounted the disk, which stays mounted: \{err'}" u)
          pure1 (Failed "\{err}, though it had mounted the disk, which is unmounted again" u)
      Right (MountedHere ids) <- mountState cfg
        | Right _ => pure1 (Failed "mount succeeded, but \{cfg.mountPoint} doesn't show the backup disk; \{stillMounted}" u)
        | Left err => pure1 (Failed "mount succeeded, but \{err}; \{stillMounted}" u)
      verified Owned ids.unique u
  where
    ||| The disk that a mount whose result can't be confirmed leaves behind.
    stillMounted : String
    stillMounted =
      if ownNamespace then "the disk may still be mounted on \{cfg.mountPoint} until this ends, where no one else sees it"
      else "the disk may still be mounted on \{cfg.mountPoint}, and `sudo umount \{shellWord cfg.mountPoint}` unmounts it"

    describe : MappingState -> String
    describe NoMapping = "\{cfg.mapper} is gone"
    describe OurMapping = "\{cfg.mapper} is the disk's mapping"
    describe (OtherMapping why) = why
    describe (OpenAs names) = "\{cfg.mapper} is gone, and \{openAs names}"

    ||| The mount shows the mapping's name, which someone may have given to
    ||| another disk since it was unlocked. A mounted mapping can't be closed,
    ||| so the name now stays with what was mounted, and must still be the
    ||| disk's. This run's own mount of something else is undone.
    verified : Ownership -> (id : Integer) -> Unlocked -@ L1 IO (Attempt Unlocked Mounted)
    verified ownership id u = do
      OurMapping <- mappingState cfg
        | other => do
          let why = "\{cfg.mountPoint} doesn't show the backup disk: \{describe other}"
          case ownership of
            Borrowed => pure1 (Failed why u)
            Owned => do
              Right () <- liftIO (unmount cfg id)
                | Left err => pure1 (Failed "\{why}; it stays mounted: \{err}" u)
              pure1 (Failed why u)
      pure1 (Done (MkMounted ownership id u))

||| Unmounts and locks what this run opened.
export
covering
close : Config -> Mounted -@ L IO Closing
close cfg (MkMounted Borrowed _ u) = do
  leave u
  pure (MkClosing True "left mounted, as it was before")
close cfg (MkMounted Owned id u) = do
  Right () <- liftIO (unmount cfg id)
    | Left err => do
      leave u
      pure (MkClosing False "not unmounted: \{err}; `sudo btrbk-backup close` closes the disk once nothing uses it")
  closing <- lock cfg u
  pure ({ note $= ("unmounted, " ++) } closing)

||| Leaves the disk mounted after the run.
export
keepOpen : Mounted -@ L IO ()
keepOpen (MkMounted _ _ u) = leave u

public export
data Found : Type where
  FoundMounted : Mounted -@ Found
  FoundUnlocked : Unlocked -@ Found
  FoundLocked : Found

||| Takes charge of the disk as it is, so that closing it unmounts and locks it
||| although this run didn't open it.
export
covering
adopt : Config -> L1 IO (Attempt () Found)
adopt cfg = do
  Right state <- mountState cfg
    | Left err => pure1 (Failed err ())
  mapping <- mappingState cfg
  case (mapping, state) of
    (OtherMapping why, _) => pure1 (Failed why ())
    (OpenAs names, _) => pure1 (Failed "\{openAs names}; \{closeHint names}" ())
    (OurMapping, MountedHere ids) => pure1 (Done (FoundMounted (MkMounted Owned ids.unique (MkUnlocked Owned))))
    -- Another filesystem on the mount point stays; locking fails while the
    -- disk is mounted elsewhere.
    (OurMapping, _) => pure1 (Done (FoundUnlocked (MkUnlocked Owned)))
    (NoMapping, MountedHere _) => pure1 (Failed (staleMount cfg) ())
    (NoMapping, _) => pure1 (Done FoundLocked)
