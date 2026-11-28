||| Local time, which base can't convert.
module Script.Time

import Data.Buffer

%default total

public export
record LocalTime where
  constructor MkLocalTime
  year, month, day, hour, minute : Int

%foreign "C:mktime, libc 6"
prim__mktime : Buffer -> PrimIO Int64

||| Seconds since the epoch of a local time, by mktime(3), which works out
||| whether daylight saving time applies. Nothing for a time it can't
||| represent.
export
localEpoch : HasIO io => LocalTime -> io (Maybe Integer)
localEpoch t = do
  -- glibc's struct tm on 64-bit Linux
  Just tm <- newBuffer 56
    | Nothing => pure Nothing
  setInt32 tm 0 0 -- tm_sec
  setInt32 tm 4 (cast t.minute)
  setInt32 tm 8 (cast t.hour)
  setInt32 tm 12 (cast t.day)
  setInt32 tm 16 (cast (t.month - 1))
  setInt32 tm 20 (cast (t.year - 1900))
  setInt32 tm 24 0 -- tm_wday, which mktime ignores
  setInt32 tm 28 0 -- tm_yday, likewise
  setInt32 tm 32 (-1) -- tm_isdst: unknown
  setInt32 tm 36 0 -- padding
  setInt64 tm 40 0 -- tm_gmtoff
  setInt64 tm 48 0 -- tm_zone
  epoch <- primIO (prim__mktime tm)
  pure (if epoch == -1 then Nothing else Just (cast epoch))
