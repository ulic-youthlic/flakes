||| What the system shows of the backup disk.
module State

import Config
import Data.Buffer
import Data.List
import Data.List1
import Data.Maybe
import Data.String
import Exec
import Script.File
import Script.Process
import System.File
import Text

%default total

||| Whether a mapping with the disk's name is open, and whether it comes from
||| the disk. OtherMapping says why the disk's state is unclear: the name has a
||| mapping that isn't shown to be the disk's, or the disk's mappings can't be
||| listed. OpenAs has the names of the disk's mappings that someone else
||| opened under other names.
public export
data MappingState = NoMapping | OurMapping | OtherMapping String | OpenAs (List String)

||| As `status` shows it.
export
openAsShort : (names : List String) -> String
openAsShort names = "open as \{joinBy ", " (map ("/dev/mapper/" ++) names)}, not by btrbk-backup"

||| What OpenAs means, for messages.
export
openAs : (names : List String) -> String
openAs names = "the backup disk is \{openAsShort names}"

||| What to do about it, which this tool leaves to the user.
export
closeHint : (names : List String) -> String
closeHint names =
  "once it's unmounted, \{joinBy " and " (map (\n => "`sudo cryptsetup close \{shellWord n}`") names)} closes it"

||| Where the errors that a scrub found are shown. Only with the disk mounted
||| does the mount point lead to it, rather than to the filesystem below.
export
scrubErrors : Config -> (mounted : Bool) -> String
scrubErrors cfg mounted =
  let command = "`sudo btrfs scrub status \{shellWord cfg.mountPoint}`"
  in if mounted then "see \{command}"
     else "see \{command} once `sudo btrbk-backup open` has mounted the disk"

||| What to do about a mapping that `stranded` found.
export
closeFirst : (why : String) -> String
closeFirst why = "\{why}; run `sudo btrbk-backup close`"

||| Whether `path` exists, or why that can't be told, which leaves the disk's
||| state unknown rather than absent.
export
presence : HasIO io => (path : String) -> io (Either String Bool)
presence path = do
  Left err <- pathExists path
    | Right exists => pure (Right exists)
  pure (Left "cannot tell whether \{path} exists: \{show err}")

||| A part of lsblk's raw output: text, or a byte that it escaped.
data Piece = Plain Char | Escaped Bits8

pieces : List Char -> List Piece
pieces ('\\' :: 'x' :: a :: b :: rest) = case (hexDigit a, hexDigit b) of
  (Just x, Just y) => Escaped (cast (x * 16 + y)) :: pieces rest
  _ => Plain '\\' :: pieces ('x' :: a :: b :: rest)
  where
    hexDigit : Char -> Maybe Int
    hexDigit c =
      if isDigit c then Just (ord c - ord '0')
      else if c >= 'a' && c <= 'f' then Just (ord c - ord 'a' + 10)
      else if c >= 'A' && c <= 'F' then Just (ord c - ord 'A' + 10)
      else Nothing
pieces (c :: rest) = Plain c :: pieces rest
pieces [] = []

||| A field of `lsblk --raw`, which writes the bytes of spaces and other
||| unsafe characters, and of every non-ASCII one in the C locale, as \xHH.
unescapeRaw : HasIO io => (field : String) -> io String
unescapeRaw field = do
  let ps = pieces (unpack field)
      size = sum (map width ps)
  Just buffer <- newBuffer (max size 1)
    | Nothing => pure field
  ignore $ foldlM (put buffer) 0 ps
  getString buffer 0 size
  where
    width : Piece -> Int
    width (Plain c) = stringByteLength (singleton c)
    width (Escaped _) = 1

    put : Buffer -> Int -> Piece -> io Int
    put buffer at (Plain c) = do
      setString buffer at (singleton c)
      pure (at + stringByteLength (singleton c))
    put buffer at (Escaped byte) = do
      setBits8 buffer at byte
      pure (at + 1)

||| The names of the LUKS mappings on the disk's device, as lsblk lists the
||| device and what is on it.
covering
cryptMappings : HasIO io => Config -> io (Either String (List String))
cryptMappings cfg = do
  res <- commandOutput ["lsblk", "--raw", "--noheadings", "--output", "NAME,TYPE", cfg.device]
  case res of
    Right (Exited 0, text) => Right <$> traverse unescapeRaw (mapMaybe crypt (lines text))
    _ => pure (Left (fromMaybe "" (failure "lsblk" (map fst res))))
  where
    crypt : String -> Maybe String
    crypt line = case words line of
      [name, "crypt"] => Just name
      _ => Nothing

||| The mapping comes from the disk when the identity link, which udev names
||| after the LUKS header, leads to the same device as the mapping's name. The
||| link merely existing could mean that another mapping has it.
export
covering
mappingState : HasIO io => Config -> io MappingState
mappingState cfg = do
  Right mapped <- presence cfg.mapper
    | Left err => pure (OtherMapping err)
  if not mapped then elsewhere else do
    let notOurs = "\{cfg.mapper} is open, but isn't the backup disk's mapping"
    Right device <- realPath cfg.mapper
      | Left err => pure (OtherMapping "\{notOurs}: cannot resolve it: \{show err}")
    Right identity <- realPath cfg.mapperId
      | Left FileNotFound => pure (OtherMapping "\{notOurs}: \{cfg.mapperId} is missing")
      | Left err => pure (OtherMapping "\{notOurs}: cannot resolve \{cfg.mapperId}: \{show err}")
    pure $ if device == identity then OurMapping
      else OtherMapping "\{notOurs}: it is \{device}, but \{cfg.mapperId} leads to \{identity}"
  where
    ||| Without a mapping under the disk's name, the disk may still be open under
    ||| another, as udisks opens it as luks-<UUID> for a desktop's file manager.
    elsewhere : io MappingState
    elsewhere = do
      Right connected <- presence cfg.device
        | Left err => pure (OtherMapping err)
      if not connected then pure NoMapping else do
        Right names <- cryptMappings cfg
          | Left err => pure (OtherMapping "cannot tell whether the backup disk is open under another name: \{err}")
        pure $ case names of
          [] => NoMapping
          _ => OpenAs names

||| A mapping of the disk's that outlived it: the disk was unplugged before it
||| was closed, and is missing, or is back under another device node, which
||| the mapping isn't on. Nothing when the disk is there with the mapping on
||| it. Only `close` can close such a mapping.
export
covering
stranded : HasIO io => Config -> io (Either String (Maybe String))
stranded cfg = do
  Right connected <- presence cfg.device
    | Left err => pure (Left err)
  if not connected then pure (Right (Just "\{cfg.mapper} is open, but \{cfg.device} is missing")) else do
    Right names <- cryptMappings cfg
      | Left err => pure (Left "cannot tell whether \{cfg.mapper} is on \{cfg.device}: \{err}")
    pure $ Right $ if elem (mapperName cfg) names then Nothing
      else Just "\{cfg.mapper} is open, but not on \{cfg.device}, as the disk was unplugged before it was closed"

||| MountedHere has the mount's IDs. Only the unique one tells this mount from
||| a later mount of the disk.
public export
data MountState = NotMounted | MountedHere MountIds | MountedOther String

||| Why a mount whose source names the mapping, which doesn't exist, isn't the
||| disk.
export
staleMount : Config -> String
staleMount cfg = "\{cfg.mountPoint} is mounted from \{cfg.mapper}, which doesn't exist"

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
  id : Integer
  ||| The directory of the filesystem that is mounted, which is / unless a
  ||| bind mount picked a subdirectory.
  root : String
  point : String
  ||| The mount's own options, such as nosuid, not the filesystem's.
  options : List String
  source : String

||| The lines of /proc/self/mountinfo.
mounts : String -> List Mount
mounts text = mapMaybe entry (lines text)
  where
    decode : String -> String
    decode = pack . unescape . unpack

    entry : String -> Maybe Mount
    entry line = case words line of
      id :: _ :: _ :: root :: point :: options :: rest => case dropWhile (/= "-") rest of
        _ :: _ :: source :: _ =>
          (\n => MkMount n (decode root) (decode point) (forget (split (== ',') options)) (decode source))
            <$> parseInteger id
        _ => Nothing
      _ => Nothing

||| The mount that `path` reaches. mountinfo also lists the mounts that others
||| hide, under the paths they used to be visible at, so only the mount's ID
||| tells which one a path reaches.
covering
listedMount : HasIO io => (path : String) -> (id : Integer) -> io (Either String Mount)
listedMount path id = do
  Right text <- readFile "/proc/self/mountinfo"
    | Left err => pure (Left "cannot read /proc/self/mountinfo: \{show err}")
  pure $ case find (\m => m.id == id) (mounts text) of
    Just m => Right m
    Nothing => Left "the mount that holds \{path} isn't in /proc/self/mountinfo"

||| Whether a mount's source names one of the mappings `names`: by one of
||| `paths`, or as /dev/dm-N, as btrfs shows its devices, whose mapping name is
||| in sysfs. The source is compared as text, never resolved: a user can give
||| a FUSE mount any source, such as a path through their own symlinks, or
||| into a filesystem that never answers.
covering
isNamed : HasIO io => (names : List String) -> (paths : List String) -> (source : String) -> io Bool
isNamed names paths source =
  if elem source paths
    then pure True
    else case (isPrefixOf "/dev/dm-" source, unpack (substr 8 (length source) source)) of
      (True, digits@(_ :: _)) =>
        if not (all isDigit digits) then pure False else do
          Right name <- readFile "/sys/class/block/dm-\{pack digits}/dm/name"
            | Left _ => pure False
          pure (elem (trim name) names)
      _ => pure False

||| Whether a mount's source names the disk's mapping, by one of its two
||| paths, or as /dev/dm-N.
covering
isMapping : HasIO io => Config -> (source : String) -> io Bool
isMapping cfg = isNamed [mapperName cfg] [cfg.mapper, cfg.mapperId]

||| What is mounted on the mount point, and visible there. The disk counts only
||| when its whole filesystem is mounted, not a subdirectory bound there, which
||| findmnt shows as SOURCE[/dir]. mountinfo has mount points with symlinks
||| resolved.
export
covering
mountState : HasIO io => Config -> io (Either String MountState)
mountState cfg = do
  Right point <- realPath cfg.mountPoint
    | Left err => pure (Left "cannot resolve \{cfg.mountPoint}: \{show err}")
  Right ids <- mountIds cfg.mountPoint
    | Left err => pure (Left "cannot identify the mount on \{cfg.mountPoint}: \{show err}")
  Right mount <- listedMount cfg.mountPoint ids.listed
    | Left err => pure (Left err)
  if mount.point /= point then pure (Right NotMounted) else do
    ours <- isMapping cfg mount.source
    pure $ Right $ case (ours, mount.root) of
      (True, "/") => MountedHere ids
      (_, "/") => MountedOther mount.source
      _ => MountedOther "\{mount.source}[\{mount.root}]"

||| Whether the mount point still shows a mount, by its unique ID: someone may
||| have unmounted it, or mounted the disk again or something else there.
public export
data MountNow = StillMounted | Unmounted | Replaced String

export
covering
mountNow : HasIO io => Config -> (id : Integer) -> io (Either String MountNow)
mountNow cfg id = do
  Right state <- mountState cfg
    | Left err => pure (Left err)
  pure $ Right $ case state of
    MountedHere ids =>
      if ids.unique == id then StillMounted
      else Replaced "the disk was mounted on \{cfg.mountPoint} again meanwhile"
    NotMounted => Unmounted
    MountedOther source => Replaced "\{source} is mounted on \{cfg.mountPoint} now"

||| The mounts of the disk's mapping, or of its mappings under the names
||| `others`, as udisks opens it, wherever they are, that lack nosuid or
||| nodev, with those they lack. Each shows the backups that it holds, with
||| their setuid files and device nodes working without them.
export
covering
exposingMounts : HasIO io => Config -> (others : List String) ->
                 io (Either String (List (String, List String)))
exposingMounts cfg others = do
  Right text <- readFile "/proc/self/mountinfo"
    | Left err => pure (Left "cannot read /proc/self/mountinfo: \{show err}")
  Right . nub <$> exposing (mounts text)
  where
    exposing : List Mount -> io (List (String, List String))
    exposing [] = pure []
    exposing (m :: ms) = do
      ours <- isNamed (mapperName cfg :: others)
        (cfg.mapper :: cfg.mapperId :: map ("/dev/mapper/" ++) others) m.source
      rest <- exposing ms
      pure $ case filter (not . (`elem` m.options)) ["nosuid", "nodev"] of
        missing@(_ :: _) => if ours then (m.point, missing) :: rest else rest
        [] => rest

||| What `exposingMounts` found, and how to make the files inert.
export
exposure : List (String, List String) -> String
exposure ms =
  let found = joinBy "; on " (map (\(point, missing) => "\{point} without \{joinBy " and " missing}") ms)
      fix = case ms of
        [(point, _)] => "`sudo mount -o remount,nosuid,nodev \{shellWord point}` makes them inert"
        _ => "`sudo mount -o remount,nosuid,nodev <point>` on each makes them inert"
  in "mounted on \{found}, so the setuid files and device nodes in the backups work there; \{fix}"

||| Where else the disk's mapping is mounted, as a desktop's file manager
||| mounts it below /run/media. A mount on the mount point that another hides
||| doesn't count.
export
covering
mappingMountPoints : HasIO io => Config -> io (Either String (List String))
mappingMountPoints cfg = do
  Right here <- realPath cfg.mountPoint
    | Left err => pure (Left "cannot resolve \{cfg.mountPoint}: \{show err}")
  Right text <- readFile "/proc/self/mountinfo"
    | Left err => pure (Left "cannot read /proc/self/mountinfo: \{show err}")
  Right . filter (/= here) . nub <$> points (mounts text)
  where
    points : List Mount -> io (List String)
    points [] = pure []
    points (m :: ms) = do
      ours <- isMapping cfg m.source
      rest <- points ms
      pure (if ours then m.point :: rest else rest)

||| The listed ID of the backup disk's mount on the mount point, to compare
||| with the mounts of paths below at the same time.
covering
diskMount : HasIO io => Config -> io (Either String Integer)
diskMount cfg = do
  Right (MountedHere disk) <- mountState cfg
    | Right _ => pure (Left "the backup disk isn't mounted on \{cfg.mountPoint}")
    | Left err => pure (Left err)
  pure (Right disk.listed)

||| Checks that `path` itself is a directory on the backup disk: not a symlink,
||| nor where another filesystem is mounted.
export
covering
directoryOnDisk : HasIO io => Config -> (path : String) -> io (Either String ())
directoryOnDisk cfg path = do
  Right disk <- diskMount cfg
    | Left err => pure (Left err)
  Right status <- fileStatus False path
    | Left err => pure (Left "cannot inspect \{path}: \{show err}")
  pure $ case status.kind of
    Directory =>
      if status.mountId == disk then Right ()
      else Left "\{path} is on another filesystem than the backup disk"
    Symlink => Left "\{path} is a symlink"
    _ => Left "\{path} isn't a directory"
