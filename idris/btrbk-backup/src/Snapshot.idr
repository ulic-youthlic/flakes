||| btrbk's snapshot names, with timestamp_format long.
module Snapshot

import Data.List
import Data.String
import Script.Time

%default total

public export
record Snapshot where
  constructor MkSnapshot
  name : String
  ||| Local time, as `YYYY-MM-DD hh:mm`, which sorts as the times do.
  taken : String
  time : LocalTime

||| A snapshot's creation time, and the number btrbk appends when it takes
||| more than one in a minute.
record Stamp where
  constructor MkStamp
  year, month, day, hour, minute, serial : Int

key : Stamp -> List Int
key s = [s.year, s.month, s.day, s.hour, s.minute, s.serial]

dropPrefix : List Char -> List Char -> Maybe (List Char)
dropPrefix [] rest = Just rest
dropPrefix (p :: ps) (c :: cs) = if p == c then dropPrefix ps cs else Nothing
dropPrefix _ [] = Nothing

number : List Char -> Maybe Int
number [] = Nothing
number digits = if all isDigit digits then parsePositive (pack digits) else Nothing

||| Reads `<subvolume>.YYYYMMDDThhmm`, optionally followed by `_N`.
parseName : (subvolume : String) -> (name : String) -> Maybe Stamp
parseName subvolume name = do
  rest <- dropPrefix (unpack subvolume ++ ['.']) (unpack name)
  let (date, rest) = splitAt 8 rest
  'T' :: rest <- Just rest
    | _ => Nothing
  let (time, rest) = splitAt 4 rest
  serial <- case rest of
    [] => Just 0
    '_' :: digits => number digits
    _ => Nothing
  guard (length date == 8 && length time == 4)
  year <- number (take 4 date)
  month <- number (take 2 (drop 4 date))
  day <- number (drop 6 date)
  hour <- number (take 2 time)
  minute <- number (drop 2 time)
  guard (1 <= month && month <= 12 && 1 <= day && day <= 31 && hour <= 23 && minute <= 59)
  pure (MkStamp year month day hour minute serial)

snapshot : (name : String) -> Stamp -> Snapshot
snapshot name s =
  MkSnapshot name
    "\{pad 4 s.year}-\{pad 2 s.month}-\{pad 2 s.day} \{pad 2 s.hour}:\{pad 2 s.minute}"
    (MkLocalTime s.year s.month s.day s.hour s.minute)
  where
    pad : Nat -> Int -> String
    pad width n = let digits = show n in replicate (width `minus` length digits) '0' ++ digits

||| The newest of `names` that is a snapshot of `subvolume`.
export
newest : (subvolume : String) -> (names : List String) -> Maybe Snapshot
newest subvolume names =
  map snd $ foldr newer Nothing $
    mapMaybe (\name => (\s => (key s, snapshot name s)) <$> parseName subvolume name) names
  where
    newer : (List Int, Snapshot) -> Maybe (List Int, Snapshot) -> Maybe (List Int, Snapshot)
    newer x Nothing = Just x
    newer x (Just y) = Just (if fst x > fst y then x else y)
