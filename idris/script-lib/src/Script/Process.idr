||| Process and signal operations that base lacks or can't report fully.
module Script.Process

import Data.Buffer
import Data.Maybe
import Script.File
import System
import System.Errno
import System.Escape
import System.File
import public System.Signal

%default total

||| How a command ended: its exit status, or the signal that killed it.
public export
data Termination = Exited Int | Killed Int

%foreign "C:system, libc 6"
prim__system : String -> PrimIO Int

||| system(3) ignores SIGINT and SIGQUIT while the command runs, so a Ctrl-C
||| reaches only the command and the shell that runs it. Like a shell, this
||| passes the signal on when it killed that shell: a collected one is then
||| collected, else it is fatal. The shell's traps make it wait for the
||| command, then die of the signal, as the command may catch it and exit, as
||| btrbk does. Without them, it would exec the command, or die at once, while
||| the command still runs. It dumps no core on SIGQUIT.
shell : HasIO io => (command : String) -> io (Either FileError Termination)
shell command = do
  let traps = "trap 'trap - INT; kill -INT $$' INT; trap 'trap - QUIT; ulimit -c 0; kill -QUIT $$' QUIT; "
  status <- primIO (prim__system (traps ++ command))
  if status == -1 then returnError else do
    let ended = case status `mod` 128 of
          0 => Exited ((status `div` 256) `mod` 256)
          sig => Killed sig
    case ended of
      Killed 2 => ignore $ raiseSignal SigINT
      Killed 3 => ignore $ raiseSignal (SigPosix SigQUIT)
      _ => pure ()
    pure (Right ended)

||| Runs a command through the shell, like base's `system`, which reports every
||| signal death as -1. While the command runs, SIGINT and SIGQUIT are ignored,
||| and passed on if they reached the shell, and other collected signals wait.
||| As the shell waits for the command, a command killed by another signal n
||| shows as Exited (128 + n), and only SIGINT and SIGQUIT as Killed.
export
runCommand : HasIO io => List String -> io (Either FileError Termination)
runCommand = shell . escapeCmd

%foreign "C:mkstemp, libc 6"
prim__mkstemp : Buffer -> PrimIO Int

%foreign "C:unlink, libc 6"
prim__unlink : Buffer -> PrimIO Int

%foreign "C:close, libc 6"
prim__close : Int -> PrimIO Int

||| An open file that no name leads to: made in $TMPDIR or /tmp, readable by
||| this user alone, and unlinked at once, so that no one can put another file
||| in its place.
tempDescriptor : HasIO io => io (Either FileError Int)
tempDescriptor = do
  dir <- fromMaybe "/tmp" <$> getEnv "TMPDIR"
  let template = "\{dir}/script-XXXXXX"
      size = stringByteLength template
  Just path <- newBuffer (size + 1)
    | Nothing => pure (Left (GenericFileError 12)) -- ENOMEM
  setString path 0 template
  setBits8 path size 0
  fd <- primIO (prim__mkstemp path)
  if fd < 0 then returnError else do
    0 <- primIO (prim__unlink path)
      | _ => do
        err <- returnError
        ignore $ primIO (prim__close fd)
        pure err
    pure (Right fd)

||| Runs a command like `runCommand`, and returns what it wrote to standard
||| output. base's `run` would abort the process when a signal kills the
||| command. The output goes to a file that only a descriptor the command
||| inherits leads to, which /bin/sh, bash on NixOS, can name above 9.
export
covering
commandOutput : HasIO io => List String -> io (Either FileError (Termination, String))
commandOutput cmd = do
  Right fd <- tempDescriptor
    | Left err => pure (Left err)
  ended <- shell "\{escapeCmd cmd} >&\{show fd}"
  output <- readDescriptor fd
  ignore $ primIO (prim__close fd)
  pure [| (,) ended output |]

%foreign "C:unshare, libc 6"
prim__unshare : Int -> PrimIO Int

%foreign "C:mount, libc 6"
prim__mount : String -> String -> AnyPtr -> Int -> AnyPtr -> PrimIO Int

||| Moves the process into a mount namespace of its own, whose mounts are
||| private: mounts and unmounts elsewhere no longer reach it, nor its own
||| elsewhere, and they end with the process and the commands it runs. Needs
||| CAP_SYS_ADMIN, and a process with one thread, as only the calling thread
||| moves.
export
privateMounts : HasIO io => io (Either FileError ())
privateMounts = do
  -- CLONE_NEWNS
  0 <- primIO (prim__unshare 0x20000)
    | _ => returnError
  -- MS_REC | MS_PRIVATE on /, whose mounts are copies of the old namespace's
  -- that systemd makes shared, which would still propagate.
  0 <- primIO (prim__mount "none" "/" prim__getNullAnyPtr 0x44000 prim__getNullAnyPtr)
    | _ => returnError
  pure (Right ())

%foreign "C:geteuid, libc 6"
prim__geteuid : PrimIO Int

export
effectiveUserId : HasIO io => io Int
effectiveUserId = primIO prim__geteuid

-- Signal numbers base's Signal type lacks. They are the same on every Linux
-- architecture.

public export
sigpipe : Int
sigpipe = 13

public export
sigterm : Int
sigterm = 15

%foreign "C:collect_signal, libidris2_support, idris_signal.h"
prim__collectSignal : Int -> PrimIO Int

%foreign "C:handle_next_collected_signal, libidris2_support, idris_signal.h"
prim__handleNextCollectedSignal : PrimIO Int

signalResult : HasIO io => Int -> io (Either SignalError ())
signalResult 0 = pure (Right ())
signalResult _ = Left . Error <$> getErrno

||| base's `collectSignal` by number. Commands the process runs start with the
||| signal's default action, since exec(2) resets caught signals, but keep
||| ignored ones ignored.
export
collectSignalNumber : HasIO io => (signal : Int) -> io (Either SignalError ())
collectSignalNumber sig = primIO (prim__collectSignal sig) >>= signalResult

||| base's `handleNextCollectedSignal` by number, which also reports the
||| signals base's Signal type lacks.
export
nextCollectedSignal : HasIO io => io (Maybe Int)
nextCollectedSignal = do
  sig <- primIO prim__handleNextCollectedSignal
  pure (if sig < 0 then Nothing else Just sig)
