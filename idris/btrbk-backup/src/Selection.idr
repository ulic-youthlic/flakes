||| What btrbk would back up, as `btrbk --format=raw list config` lists it. Only
||| btrbk itself can tell: it reads its configuration a keyword at a time,
||| whatever the indentation, so that a `subvolume` or `volume` line anywhere
||| starts a new section, and a `#` anywhere outside quotes starts a comment.
module Selection

import Config
import Data.List
import Data.String

%default total

||| One source and target that btrbk would back up and send to.
public export
record Send where
  constructor MkSend
  ||| The source subvolume, as a URL.
  source : String
  snapshotPath : String
  snapshotName : String
  target : String
  targetType : String

data Reading = InKey | Unquoted | InSingle | InDouble

||| The `key=value` fields of a line of btrbk's raw output. btrbk quotes each
||| value as a shell would read it: format in double quotes, the others in
||| single quotes, with each ' in them as '\''.
rawFields : String -> Maybe (List (String, String))
rawFields line = go InKey [<] "" [<] (unpack line)
  where
    value : SnocList Char -> String
    value chars = pack (chars <>> [])

    go : Reading -> (chars : SnocList Char) -> (key : String) -> SnocList (String, String)
      -> List Char -> Maybe (List (String, String))
    go InKey [<] _ fields [] = Just (fields <>> [])
    go InKey [<] key fields (' ' :: cs) = go InKey [<] key fields cs
    go InKey chars _ fields ('=' :: cs) = go Unquoted [<] (value chars) fields cs
    go InKey chars key fields (c :: cs) = go InKey (chars :< c) key fields cs
    go Unquoted chars key fields [] = Just ((fields :< (key, value chars)) <>> [])
    go Unquoted chars key fields (' ' :: cs) = go InKey [<] "" (fields :< (key, value chars)) cs
    go Unquoted chars key fields ('\'' :: cs) = go InSingle chars key fields cs
    go Unquoted chars key fields ('"' :: cs) = go InDouble chars key fields cs
    go Unquoted chars key fields ('\\' :: c :: cs) = go Unquoted (chars :< c) key fields cs
    go InSingle chars key fields ('\'' :: cs) = go Unquoted chars key fields cs
    go InSingle chars key fields (c :: cs) = go InSingle (chars :< c) key fields cs
    go InDouble chars key fields ('"' :: cs) = go Unquoted chars key fields cs
    go InDouble chars key fields (c :: cs) = go InDouble (chars :< c) key fields cs
    go _ _ _ _ _ = Nothing

||| Reads `btrbk --format=raw list config`'s output, or Nothing for a line it
||| can't read.
export
sends : (output : String) -> Maybe (List Send)
sends output = traverse send (filter (/= "") (lines output))
  where
    send : String -> Maybe Send
    send line = do
      fields <- rawFields line
      "config" <- lookup "format" fields
        | _ => Nothing
      let field = \key => lookup key fields
      [| MkSend (field "source_url") (field "snapshot_path")
           (field "snapshot_name") (field "target_url") (field "target_type") |]

||| A send that btrbk-backup checks: of one of the volume's subvolumes that it
||| names, under btrbk's default name, which is the subvolume's, into the
||| snapshot directory, and received as a subvolume on the target. The URLs
||| name a remote host as ssh://, so they match only local paths.
checked : Config -> Send -> Bool
checked cfg s =
  elem s.snapshotName cfg.subvolumes && s.source == "\{cfg.volume}/\{s.snapshotName}"
    && s.snapshotPath == cfg.snapshotDir && s.target == cfg.target
    && s.targetType == "send-receive"

||| How btrbk's sends differ from those that btrbk-backup checks: each must be
||| one of them, and each subvolume must have exactly one. btrbk refuses to
||| make the same snapshot twice, but only once the disk is open.
export
differences : Config -> List Send -> List String
differences cfg ss = nub (map unchecked (filter (not . checked cfg) ss) ++ mapMaybe count cfg.subvolumes)
  where
    unchecked : Send -> String
    unchecked s =
      let kind = if s.targetType == "send-receive" then "" else " as a \{s.targetType} target"
      in "btrbk would back up \{s.source} to \{s.target}\{kind}, with snapshots named \{s.snapshotPath}/\{s.snapshotName}.<time>, which btrbk-backup doesn't check"

    count : String -> Maybe String
    count name = case filter (\s => checked cfg s && s.snapshotName == name) ss of
      [] => Just "btrbk wouldn't back up \{name} to \{cfg.target} with snapshots named \{cfg.snapshotDir}/\{name}.<time>"
      [_] => Nothing
      _ => Just "btrbk's configuration names \{cfg.volume}/\{name} more than once for \{cfg.target}"

||| The lines of btrbk's configuration that declare a wildcard source. btrbk
||| takes a line's first word as its keyword, in any case or indentation, and
||| finds the subvolumes that a `subvolume` with a * matches by listing the
||| filesystem, which needs root: without it, btrbk warns, and leaves them out,
||| so `status` couldn't tell what `run` would back up. A * in a comment counts
||| too.
export
wildcards : (configuration : String) -> List String
wildcards text = filter wild (map trim (lines text))
  where
    wild : String -> Bool
    wild line =
      let (keyword, rest) = span (\c => isAlpha c || c == '_') (unpack line)
      in toLower (pack keyword) == "subvolume" && elem '*' rest
