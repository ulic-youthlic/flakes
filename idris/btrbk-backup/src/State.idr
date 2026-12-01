||| What the system shows of the backup disk. As only btrbk-backup opens,
||| mounts and closes the disk, the mapping's name and what is mounted on the
||| mount point tell its state.
module State

import Config
import Data.List
import Data.List1
import Data.Maybe
import Data.String
import Script.File
import System.File
import Text

%default total

||| Where the errors that a scrub found are shown. The mount point leads to
||| the disk only while it is mounted.
export
scrubErrors : Config -> (mounted : Bool) -> String
scrubErrors cfg mounted =
  let command = "`sudo btrfs scrub status \{shellWord cfg.mountPoint}`"
  in if mounted then "see \{command}"
     else "see \{command} once `sudo btrbk-backup open` has mounted the disk"

||| Whether `path` exists. An error leaves the disk's state unknown.
export
presence : HasIO io => (path : String) -> io (Either String Bool)
presence path = do
  Left err <- pathExists path
    | Right exists => pure (Right exists)
  pure (Left "cannot tell whether \{path} exists: \{show err}")

||| Whether the disk is unlocked.
export
mapped : HasIO io => Config -> io (Either String Bool)
mapped cfg = presence cfg.mapper

public export
data MountState = NotMounted | MountedHere | MountedOther String

||| Decodes mountinfo's \NNN octal escapes, which it uses for spaces, tabs,
||| newlines and backslashes.
unescape : List Char -> List Char
unescape [] = []
unescape ('\\' :: rest) = case rest of
  a :: b :: c :: rest' =>
    if all isOctDigit [a, b, c]
      then chr (digit a * 64 + digit b * 8 + digit c) :: unescape rest'
      else '\\' :: unescape rest
  _ => '\\' :: unescape rest
  where
    digit : Char -> Int
    digit c = ord c - ord '0'
unescape (c :: rest) = c :: unescape rest

record Mount where
  constructor MkMount
  ||| The directory of the filesystem that is mounted, which is / unless a
  ||| bind mount picked a subdirectory.
  root : String
  point : String
  source : String

mounts : String -> List Mount
mounts text = mapMaybe entry (lines text)
  where
    decode : String -> String
    decode = pack . unescape . unpack

    entry : String -> Maybe Mount
    entry line = case words line of
      _ :: _ :: _ :: root :: point :: _ :: rest => case dropWhile (/= "-") rest of
        _ :: _ :: source :: _ => Just (MkMount (decode root) (decode point) (decode source))
        _ => Nothing
      _ => Nothing

||| Whether a mount's source is the disk's mapping: by its path, or by another
||| path to the same device, as btrfs may show it as /dev/dm-N.
covering
isMapping : HasIO io => Config -> (source : String) -> io Bool
isMapping cfg source =
  if source == cfg.mapper then pure True
  else if not (isPrefixOf "/" source) then pure False
  else do
    Right device <- realPath source
      | Left _ => pure False
    Right mapping <- realPath cfg.mapper
      | Left _ => pure False
    pure (device == mapping)

||| What is mounted on the mount point, whose symlinks mountinfo resolves: the
||| last mount there, which is on top. A bind mount of a subdirectory shows as
||| SOURCE[/dir], as in findmnt, and the disk counts only when mounted whole.
export
covering
mountState : HasIO io => Config -> io (Either String MountState)
mountState cfg = do
  Right point <- realPath cfg.mountPoint
    | Left err => pure (Left "cannot resolve \{cfg.mountPoint}: \{show err}")
  Right text <- readFile "/proc/self/mountinfo"
    | Left err => pure (Left "cannot read /proc/self/mountinfo: \{show err}")
  case last' (filter (\m => m.point == point) (mounts text)) of
    Nothing => pure (Right NotMounted)
    Just m => do
      ours <- isMapping cfg m.source
      pure $ Right $ case (ours, m.root) of
        (True, "/") => MountedHere
        (_, "/") => MountedOther m.source
        _ => MountedOther "\{m.source}[\{m.root}]"
