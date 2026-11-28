||| Messages and commands, as every step reports them.
module Exec

import Script.Process
import System.File

%default total

||| Progress and errors go to stderr, which is unbuffered, so they stay in
||| order with the commands' own output.
export
say : HasIO io => String -> io ()
say msg = ignore $ fPutStrLn stderr "btrbk-backup: \{msg}"

||| As `say`, for a message that must arrive, such as where a disk left open
||| is: why it couldn't be written, as to a full disk or a closed pipe.
export
tell : HasIO io => String -> io (Either FileError ())
tell msg = fPutStrLn stderr "btrbk-backup: \{msg}"

||| Why a command didn't succeed, or Nothing when it did.
export
failure : (name : String) -> Either FileError Termination -> Maybe String
failure _ (Right (Exited 0)) = Nothing
failure name (Right (Exited n)) = Just "\{name} exited with status \{show n}"
failure name (Right (Killed sig)) = Just "\{name} was killed by signal \{show sig}"
failure name (Left err) = Just "cannot run \{name}: \{show err}"

||| Runs a command, and says why it failed.
export
command : HasIO io => List String -> io (Either String ())
command [] = pure (Right ())
command cmd@(name :: _) = maybe (Right ()) Left . failure name <$> runCommand cmd
