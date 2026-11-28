||| Backs up btrfs subvolumes to an encrypted USB disk with btrbk.
module Main

import Backup
import Config
import Control.Linear.LIO
import Data.List
import Data.List1
import Data.String
import Exec
import Script.File
import Script.Process
import Status
import System
import System.File
import Text

%default total

data Action = Run ScrubWhen | ShowStatus | Open | Close | Help

usage : String
usage = """
  usage: btrbk-backup [run] [--scrub | --no-scrub]
         btrbk-backup status | open | close

    run     unlock and mount the backup disk, run btrbk, scrub the disk when
            a scrub is due, then unmount and lock it again (the default);
            a disk that it mounts is visible to it alone
    status  show when the last complete backup was, and the state of the disk
    open    unlock and mount the disk, and leave it mounted, to restore files
    close   unmount and lock the disk

  Ctrl-C, Ctrl-\\ or SIGTERM stops a run, which then closes the disk. A SIGINT
  sent to btrbk-backup alone, rather than to its process group, is lost while
  btrbk or a scrub runs.

  Exit status: 0 on success, 1 on failure or an overdue backup, 2 for a usage
  or configuration error, 3 when another btrbk-backup runs, and 128 + n when
  stopped by signal n.
  """

||| A later --config overrides an earlier one, which the Nix wrapper passes.
parseArgs : List String -> Either String (Maybe String, Action)
parseArgs = go Nothing [<]
  where
    action : List String -> Either String Action
    action ["-h"] = Right Help
    action ["--help"] = Right Help
    action ["status"] = Right ShowStatus
    action ["open"] = Right Open
    action ["close"] = Right Close
    action args =
      case filter (/= "run") (take 1 args) ++ drop 1 args of
        [] => Right (Run WhenDue)
        ["--scrub"] => Right (Run Always)
        ["--no-scrub"] => Right (Run Never)
        arg :: _ => Left "unexpected argument: \{arg}"

    go : Maybe String -> SnocList String -> List String -> Either String (Maybe String, Action)
    go _ words ("--config" :: path :: rest) = go (Just path) words rest
    go _ _ ["--config"] = Left "--config needs a path"
    go config words (arg :: rest) = go config (words :< arg) rest
    go config words [] = (config,) <$> action (words <>> [])

exit : Int -> IO a
exit code = case choose (code == 0) of
  Left _ => exitSuccess
  Right _ => exitWith (ExitFailure code)

usageError : String -> IO a
usageError err = do
  say err
  ignore $ fPutStrLn stderr usage
  exit 2

printSummary : Integer -> Outcome -> IO ()
printSummary seconds outcome = do
  let lines = outcome.lines ++ [MkLine "time" True (duration seconds)]
      width = foldr (max . length . label) 0 lines
  putStrLn "\nSummary:"
  for_ lines $ \line => putStrLn "  \{padRight width line.label}  \{line.text}"
  whenJust outcome.signal $ \sig =>
    putStrLn "Stopped by \{signalName sig}, so the remaining steps were skipped."
  fflush stdout

||| Whether all that was written to stdout and stderr got there. C's stdio
||| keeps the error of a failed write, as to a full disk or a closed pipe,
||| which the writes themselves ignore.
delivered : IO Bool
delivered = do
  fflush stdout
  pure (not !(fileError stdout) && not !(fileError stderr))

||| Runs a command that changes the disk: as root, with SIGINT, SIGQUIT,
||| SIGTERM, SIGHUP and SIGPIPE collected rather than fatal, so cleanup still
||| runs, and holding the lock.
covering
privileged : Config -> (summary : Bool) -> L IO Outcome -> IO ()
privileged cfg summary act = do
  when (!effectiveUserId /= 0) $ do
    say "run as root: sudo btrbk-backup"
    exit 1
  case !(resolvedApart cfg) of
    [] => pure ()
    errs => do
      for_ errs $ \err => say "configuration: \{err}"
      exit 2
  -- The Chez runtime ignores SIGPIPE, which children would inherit, breaking
  -- btrbk's `btrfs send | btrfs receive` pipes. Collected, children start with
  -- the default action, and a closed output pipe stops a run like SIGTERM.
  ignore $ collectSignalNumber sigpipe
  ignore $ collectSignal SigINT
  ignore $ collectSignal (SigPosix SigQUIT)
  ignore $ collectSignal (SigPosix SigHUP)
  ignore $ collectSignalNumber sigterm
  Right True <- tryLock cfg.lockFile
    | Right False => do say "another btrbk-backup is running"; exit 3
    | Left err => do say err; exit 1
  start <- time
  outcome <- run act
  -- A signal during cleanup counts too.
  late <- nextCollectedSignal
  let outcome = { signal $= (<|> late) } outcome
  if summary
    then printSummary (!time - start) outcome
    else for_ outcome.lines $ \line => say line.text
  sent <- delivered
  -- A closed output pipe while reporting, so the report didn't arrive.
  unreported <- nextCollectedSignal
  exit $ case outcome.signal <|> unreported of
    Just sig => 128 + sig
    Nothing =>
      if any (\line => not line.ok && line.label == configLabel) outcome.lines then 2
      else if all ok outcome.lines && sent then 0
      else 1

covering
main : IO ()
main = do
  let Right (path, action) = parseArgs (drop 1 !getArgs)
    | Left err => usageError err
  let Just path = path
    | Nothing => case action of
      Help => putStrLn usage
      _ => usageError "--config is missing"
  Right cfg <- loadConfig path
    | Left errs => do
      for_ errs $ \err => say "configuration: \{err}"
      exit 2
  case action of
    Help => putStrLn usage
    ShowStatus => do
      health <- status cfg
      sent <- delivered
      exit (if health.misconfigured then 2 else if health.healthy && sent then 0 else 1)
    Run when => privileged cfg True (backup cfg when)
    Open => privileged cfg False (openDisk cfg)
    Close => privileged cfg False (closeDisk cfg)
