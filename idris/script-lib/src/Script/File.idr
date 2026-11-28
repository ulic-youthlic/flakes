||| libc file operations that base lacks, reporting errors as base does. The
||| flag values and struct layouts are those of x86-64 Linux with glibc; other
||| architectures number some open(2) flags differently.
module Script.File

import Data.Buffer
import System.File

%default total

%foreign "C:rename, libc 6"
prim__rename : String -> String -> PrimIO Int

||| Calls rename(2), which replaces an existing `to` atomically. Both paths
||| must be on the same filesystem.
export
rename : HasIO io => (from : String) -> (to : String) -> io (Either FileError ())
rename from to = do
  res <- primIO (prim__rename from to)
  if res == 0 then pure (Right ()) else returnError

%foreign "C:access, libc 6"
prim__access : String -> Int -> PrimIO Int

||| Whether `path` exists, following symlinks, or why that can't be told, as
||| when a directory on the way can't be searched. Unlike base's `exists`, it
||| doesn't open the file, so it works on devices the user can't read.
export
pathExists : HasIO io => (path : String) -> io (Either FileError Bool)
pathExists path = do
  0 <- primIO (prim__access path 0)
    | _ => do
      Left err <- returnError {a = ()}
        | Right () => pure (Right False)
      pure $ case err of
        FileNotFound => Right False
        -- ENOTDIR: a part of the path is a file.
        GenericFileError 20 => Right False
        _ => Left err
  pure (Right True)

%foreign "C:realpath, libc 6"
prim__realpath : String -> Buffer -> PrimIO AnyPtr

||| Calls realpath(3), which resolves symlinks, `.` and `..`. The path must
||| exist.
export
realPath : HasIO io => (path : String) -> io (Either FileError String)
realPath path = do
  -- PATH_MAX
  Just buf <- newBuffer 4096
    | Nothing => pure (Left (GenericFileError 12)) -- ENOMEM
  res <- primIO (prim__realpath path buf)
  if prim__nullAnyPtr res /= 0
    then returnError
    else Right <$> getString buf 0 !(terminator buf 0 4096)
  where
    ||| The offset of the first NUL byte.
    terminator : Buffer -> (offset : Int) -> Nat -> io Int
    terminator _ offset Z = pure offset
    terminator buf offset (S k) =
      if !(getBits8 buf offset) == 0 then pure offset else terminator buf (offset + 1) k

%foreign "C:open, libc 6"
prim__open : String -> Int -> Int -> PrimIO Int

%foreign "C:fchmod, libc 6"
prim__fchmod : Int -> Int -> PrimIO Int

%foreign "C:close, libc 6"
prim__close : Int -> PrimIO Int

%foreign "C:flock, libc 6"
prim__flock : Int -> Int -> PrimIO Int

||| A filesystem's size and the space unprivileged users can still write, in
||| bytes.
public export
record Space where
  constructor MkSpace
  size : Integer
  available : Integer

%foreign "C:statvfs, libc 6"
prim__statvfs : String -> Buffer -> PrimIO Int

||| Calls statvfs(3) on any path in the filesystem.
export
fileSystemSpace : HasIO io => (path : String) -> io (Either FileError Space)
fileSystemSpace path = do
  -- glibc's struct statvfs on 64-bit Linux
  Just buf <- newBuffer 112
    | Nothing => pure (Left (GenericFileError 12)) -- ENOMEM
  0 <- primIO (prim__statvfs path buf)
    | _ => returnError
  fragment <- getBits64 buf 8
  blocks <- getBits64 buf 16
  available <- getBits64 buf 32
  pure $ Right $ MkSpace (cast (fragment * blocks)) (cast (fragment * available))

%foreign "C:futimens, libc 6"
prim__futimens : Int -> Buffer -> PrimIO Int

%foreign "C:write, libc 6"
prim__write : Int -> Buffer -> Bits64 -> PrimIO Int64

%foreign "C:fsync, libc 6"
prim__fsync : Int -> PrimIO Int

||| Creates `path` with `contents` and `mode`, whatever the umask, modified at
||| `modified`, in seconds since the epoch, if given, else now. Fails with
||| FileExists if anything is there, even a dangling symlink, and writes and
||| sets the mode and time through the descriptor it created, so it never
||| changes another file. The file is on disk when it returns, though its
||| directory entry is only once the directory is synced.
export
createNew : HasIO io => (path : String) -> (contents : String) -> (mode : Int) ->
            (modified : Maybe Integer) -> io (Either FileError ())
createNew path contents mode modified = do
  -- struct timespec[2], access and modification time
  Just times <- newBuffer 32
    | Nothing => pure (Left (GenericFileError 12)) -- ENOMEM
  for_ modified $ \t => do
    setInt64 times 0 (cast t)
    setInt64 times 8 0
    setInt64 times 16 (cast t)
    setInt64 times 24 0
  let size = stringByteLength contents
  Just text <- newBuffer (max size 1)
    | Nothing => pure (Left (GenericFileError 12))
  setString text 0 contents
  -- O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC
  fd <- primIO (prim__open path 524481 mode)
  if fd < 0 then returnError else do
    0 <- primIO (prim__fchmod fd mode)
      | _ => failWith fd
    written <- if size == 0 then pure 0 else cast {to = Int} <$> primIO (prim__write fd text (cast size))
    if written < 0 then failWith fd else do
      -- A short write to a new regular file means that the disk is full.
      if written /= size then closing fd (Left (GenericFileError 28)) else do -- ENOSPC
        -- After the write, which sets the modification time.
        0 <- maybe (pure 0) (const $ primIO (prim__futimens fd times)) modified
          | _ => failWith fd
        0 <- primIO (prim__fsync fd)
          | _ => failWith fd
        0 <- primIO (prim__close fd)
          | _ => returnError
        pure (Right ())
  where
    closing : Int -> Either FileError () -> io (Either FileError ())
    closing fd err = do
      ignore $ primIO (prim__close fd)
      pure err

    failWith : Int -> io (Either FileError ())
    failWith fd = do
      err <- returnError
      closing fd err

||| Calls fsync(2) on the directory `path`, so that the entries created,
||| renamed or removed in it survive a crash.
export
syncDirectory : HasIO io => (path : String) -> io (Either FileError ())
syncDirectory path = do
  -- O_RDONLY | O_DIRECTORY | O_CLOEXEC
  fd <- primIO (prim__open path 589824 0)
  if fd < 0 then returnError else do
    res <- primIO (prim__fsync fd)
    synced <- if res == 0 then pure (Right ()) else returnError
    ignore $ primIO (prim__close fd)
    pure synced

%foreign "C:umask, libc 6"
prim__umask : Int -> PrimIO Int

%foreign "C:mkdir, libc 6"
prim__mkdir : String -> Int -> PrimIO Int

||| Creates the directory `path` with `mode`, whatever the umask, so that it
||| never has another, as it would until a chmod(2) after mkdir(2). Fails with
||| FileExists if anything is there.
export
createDirectory : HasIO io => (path : String) -> (mode : Int) -> io (Either FileError ())
createDirectory path mode = do
  -- The umask is the process's; the scripts are single-threaded.
  saved <- primIO (prim__umask 0)
  res <- primIO (prim__mkdir path mode)
  created <- if res == 0 then pure (Right ()) else returnError
  ignore $ primIO (prim__umask saved)
  pure created

public export
data FileKind = Regular | Directory | Symlink | Special

||| What statx(2) says about a file.
public export
record FileStatus where
  constructor MkFileStatus
  kind : FileKind
  owner : Int
  ||| Seconds since the epoch.
  modified : Integer
  ||| The ID of the mount that holds the file, as in /proc/self/mountinfo.
  mountId : Integer

%foreign "C:statx, libc 6"
prim__statx : Int -> String -> Int -> Int -> Buffer -> PrimIO Int

statusAt : HasIO io => (dir : Int) -> (path : String) -> (flags : Int) -> io (Either FileError FileStatus)
statusAt dir path flags = do
  -- struct statx
  Just buf <- newBuffer 256
    | Nothing => pure (Left (GenericFileError 12)) -- ENOMEM
  -- STATX_TYPE | STATX_UID | STATX_MTIME | STATX_MNT_ID
  0 <- primIO (prim__statx dir path flags 0x1049 buf)
    | _ => returnError
  mask <- getBits32 buf 0
  owner <- getBits32 buf 20
  mode <- getBits16 buf 28
  modified <- getInt64 buf 112
  mountId <- getBits64 buf 144
  -- Linux before 5.8 doesn't report the mount.
  if (cast {to = Integer} mask `div` 0x1000) `mod` 2 == 0
    then pure (Left (GenericFileError 95)) -- EOPNOTSUPP
    else pure $ Right $
      MkFileStatus (kind (cast mode `div` 0o10000)) (cast owner) (cast modified) (cast mountId)
  where
    ||| From the S_IFMT bits.
    kind : Integer -> FileKind
    kind 0o10 = Regular
    kind 0o04 = Directory
    kind 0o12 = Symlink
    kind _ = Special

||| Calls statx(2), which needs no permission on the file itself, and doesn't
||| open it. With `follow`, a final symlink is followed; without, it is the
||| file described.
export
fileStatus : HasIO io => (follow : Bool) -> (path : String) -> io (Either FileError FileStatus)
fileStatus follow path =
  -- AT_FDCWD, and AT_SYMLINK_NOFOLLOW
  statusAt (-100) path (if follow then 0 else 0x100)

%foreign "C:lseek, libc 6"
prim__lseek : Int -> Int64 -> Int -> PrimIO Int64

%foreign "C:read, libc 6"
prim__read : Int -> Buffer -> Bits64 -> PrimIO Int64

||| What the file open as `fd` holds, read from its start.
export
covering
readDescriptor : HasIO io => (fd : Int) -> io (Either FileError String)
readDescriptor fd = do
  -- SEEK_END, then SEEK_SET
  size <- cast {to = Int} <$> primIO (prim__lseek fd 0 2)
  0 <- cast {to = Int} <$> primIO (prim__lseek fd 0 0)
    | _ => returnError
  if size < 0 then returnError else do
    Just text <- newBuffer (max size 1)
      | Nothing => pure (Left (GenericFileError 12)) -- ENOMEM
    Just chunk <- newBuffer 4096
      | Nothing => pure (Left (GenericFileError 12))
    Right filled <- fill text chunk 0 size
      | Left err => pure (Left err)
    Right <$> getString text 0 filled
  where
    ||| Reads up to `left` more bytes into `text` at `offset`, and returns how
    ||| many it holds then.
    fill : Buffer -> Buffer -> (offset : Int) -> (left : Int) -> io (Either FileError Int)
    fill text chunk offset left =
      if left <= 0 then pure (Right offset) else do
        n <- cast {to = Int} <$> primIO (prim__read fd chunk (cast (min left 4096)))
        if n < 0 then returnError
          else if n == 0 then pure (Right offset)
          else do
            copyData chunk 0 n text offset
            fill text chunk (offset + n) (left - n)

||| What `path` holds, with its status, if it is a regular file, else only its
||| status. Doesn't follow a final symlink, nor wait on a FIFO, so a file put
||| in its place can't redirect or block the read.
export
covering
readRegular : HasIO io => (path : String) -> io (Either FileError (FileStatus, Maybe String))
readRegular path = do
  Right status <- fileStatus False path
    | Left err => pure (Left err)
  case status.kind of
    Regular => do
      -- O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
      fd <- primIO (prim__open path 657408 0)
      if fd < 0 then returnError else do
        -- The file opened, which may have replaced the one described.
        Right status <- statusAt fd "" 0x1000
          | Left err => closing fd (Left err)
        case status.kind of
          Regular => do
            text <- readDescriptor fd
            closing fd ((status,) . Just <$> text)
          _ => closing fd (Right (status, Nothing))
    _ => pure (Right (status, Nothing))
  where
    closing : Int -> a -> io a
    closing fd res = do
      ignore $ primIO (prim__close fd)
      pure res

||| The IDs of a mount: the one /proc/self/mountinfo lists, which a later mount
||| can take once this one is gone, and one that is never reused.
public export
record MountIds where
  constructor MkMountIds
  listed : Integer
  unique : Integer

||| The IDs of the mount that holds the file open as `fd`. The unique ID needs
||| Linux 6.8 or later.
idsOf : HasIO io => (fd : Int) -> io (Either FileError MountIds)
idsOf fd = do
  -- AT_EMPTY_PATH: the descriptor's own file
  listed <- statusAt fd "" 0x1000
  unique <- uniqueId
  pure [| MkMountIds ((.mountId) <$> listed) unique |]
  where
    uniqueId : io (Either FileError Integer)
    uniqueId = do
      Just buf <- newBuffer 256
        | Nothing => pure (Left (GenericFileError 12)) -- ENOMEM
      -- STATX_MNT_ID_UNIQUE
      0 <- primIO (prim__statx fd "" 0x1000 0x4000 buf)
        | _ => returnError
      mask <- getBits32 buf 0
      if (cast {to = Integer} mask `div` 0x4000) `mod` 2 == 0
        then pure (Left (GenericFileError 95)) -- EOPNOTSUPP
        else Right . cast <$> getBits64 buf 144

||| The IDs of the mount that holds `path`, following a final symlink. Both
||| come from one open of the path, so they are of the same mount.
export
mountIds : HasIO io => (path : String) -> io (Either FileError MountIds)
mountIds path = do
  -- O_PATH | O_CLOEXEC, which needs no permission on the file
  fd <- primIO (prim__open path 2621440 0)
  if fd < 0 then returnError else do
    ids <- idsOf fd
    ignore $ primIO (prim__close fd)
    pure ids

%foreign "C:geteuid, libc 6"
prim__geteuid : PrimIO Int

||| Opens `path`, creating it if needed, and takes an exclusive flock(2) on it
||| without waiting. Returns False when another process holds the lock. An
||| existing file must be this user's own regular file, so that a symlink or
||| FIFO planted there can't redirect or block it; its mode becomes 0600, as
||| any process that can open it can take the lock. The lock lasts until the
||| process and the commands it started, which inherit the descriptor, have
||| exited.
export
tryLock : HasIO io => (path : String) -> io (Either String Bool)
tryLock path = do
  -- O_WRONLY | O_CREAT | O_NONBLOCK | O_NOFOLLOW, which fails on a symlink,
  -- and on a FIFO without a reader instead of waiting for one
  fd <- primIO (prim__open path 133185 0o600)
  if fd < 0 then failed !returnError else do
    -- AT_EMPTY_PATH: the descriptor's own file
    Right status <- statusAt fd "" 0x1000
      | Left err => closing fd (failed (Left err))
    case status.kind of
      Regular =>
        if status.owner /= !(primIO prim__geteuid)
          then closing fd (pure (Left "\{path} belongs to another user"))
          else do
            -- open(2) leaves the mode of an existing file alone.
            0 <- primIO (prim__fchmod fd 0o600)
              | _ => closing fd (failed !returnError)
            -- LOCK_EX | LOCK_NB
            0 <- primIO (prim__flock fd 6)
              | _ => do
                err <- returnError
                ignore $ primIO (prim__close fd)
                -- EWOULDBLOCK, as returnError numbers errnos
                case err of
                  Left (GenericFileError 11) => pure (Right False)
                  _ => failed err
            pure (Right True)
      _ => closing fd (pure (Left "\{path} isn't a regular file"))
  where
    failed : Either FileError () -> io (Either String Bool)
    failed (Left err) = pure (Left "cannot lock \{path}: \{show err}")
    failed (Right ()) = pure (Left "cannot lock \{path}")

    closing : Int -> io (Either String Bool) -> io (Either String Bool)
    closing fd result = do
      res <- result
      ignore $ primIO (prim__close fd)
      pure res
