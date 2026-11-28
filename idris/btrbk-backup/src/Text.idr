||| Formatting for messages.
module Text

import Data.String
import Script.File

%default total

export
day : Integer
day = 86400

plural : Integer -> String -> String
plural 1 unit = "1 \{unit}"
plural n unit = "\{show n} \{unit}s"

||| A time span in its largest whole unit, from minutes to days.
period : (seconds : Integer) -> String
period s =
  if s < 3600 then plural (s `div` 60) "minute"
  else if s < 2 * day then plural (s `div` 3600) "hour"
  else plural (s `div` day) "day"

||| How long ago something happened, `seconds` before now.
export
ago : (seconds : Integer) -> String
ago s = if s < 60 then "just now" else "\{period s} ago"

||| A record's time `seconds` after now, which means that the clock has gone
||| back since it was made.
export
ahead : (seconds : Integer) -> String
ahead s = "unknown; the record is \{if s < 60 then "under a minute" else period s} in the future"

export
duration : (seconds : Integer) -> String
duration s =
  if s < 60 then "\{show s} s"
  else if s < 3600 then "\{show (s `div` 60)} min \{show (s `mod` 60)} s"
  else "\{show (s `div` 3600)} h \{show ((s `div` 60) `mod` 60)} min"

||| Bytes in GiB or TiB, with one decimal.
export
bytes : Integer -> String
bytes n =
  let gib = 1024 * 1024 * 1024
      (unit, size) = if n >= 1024 * gib then ("TiB", 1024 * gib) else ("GiB", gib)
      tenths = n * 10 `div` size
  in "\{show (tenths `div` 10)}.\{show (tenths `mod` 10)} \{unit}"

||| A backup disk with less free space than this, in percent, gets a warning.
lowSpace : Integer
lowSpace = 10

||| The free space on a filesystem, and whether it's low.
export
freeSpace : Space -> (String, Bool)
freeSpace space =
  let percent = if space.size == 0 then 0 else space.available * 100 `div` space.size
  in ("\{bytes space.available} of \{bytes space.size} free (\{show percent}%)", percent < lowSpace)

export
signalName : Int -> String
signalName 1 = "SIGHUP"
signalName 2 = "SIGINT"
signalName 3 = "SIGQUIT"
signalName 13 = "SIGPIPE"
signalName 15 = "SIGTERM"
signalName n = "signal \{show n}"

export
padRight : Nat -> String -> String
padRight width s = s ++ replicate (width `minus` length s) ' '

||| `word` as the shell reads it, for the commands that messages suggest: as it
||| is when it's plain, else in single quotes.
export
shellWord : String -> String
shellWord word =
  if word /= "" && all plain (unpack word) then word
  else "'\{pack (concatMap quoted (unpack word))}'"
  where
    plain : Char -> Bool
    plain c = isAlphaNum c || elem c (unpack "/._-+,:@%=")

    quoted : Char -> List Char
    quoted '\'' = unpack "'\\''"
    quoted c = [c]
