||| libc file operations that base lacks, reporting errors as base does.
module Script.File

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
