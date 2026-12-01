||| The tool's settings, which Nix writes as JSON.
module Config

import Data.List
import Data.List1
import Data.Maybe
import Data.String
import Data.Validated
import Language.JSON
import System.File

%default total

public export
record Config where
  constructor MkConfig
  ||| The backup disk's LUKS partition.
  device : String
  ||| The unlocked disk, /dev/mapper/<name>.
  mapper : String
  mountPoint : String
  btrbkConfig : String
  ||| btrbk's target directory on the backup disk.
  target : String
  ||| btrbk's volume, which holds the subvolumes.
  volume : String
  ||| Where btrbk keeps each subvolume's latest snapshot.
  snapshotDir : String
  ||| The subvolumes, in the volume's top level.
  subvolumes : List String
  ||| The local records that `status` reads.
  stateDir : String
  lockFile : String
  scrubIntervalDays : Integer
  overdueDays : Integer

export
baseName : String -> String
baseName path = last (split (== '/') path)

||| The directory that holds an absolute path other than /.
export
parentDir : String -> String
parentDir path = case init (split (== '/') path) of
  [""] => "/"
  parts => joinBy "/" parts

||| The mapping's name, as cryptsetup takes it.
export
mapperName : Config -> String
mapperName cfg = baseName cfg.mapper

||| Paths are compared as strings, as in the check that target is inside
||| mountPoint, so they must be in their one plain form.
absolutePath : JSON -> Maybe String
absolutePath (JString path) = case split (== '/') path of
  "" ::: parts@(_ :: _) => if all plain parts then Just path else Nothing
  _ => Nothing
  where
    plain : String -> Bool
    plain part = not (part `elem` ["", ".", ".."])
absolutePath _ = Nothing

||| Each a single subvolume in btrbk's volume, as btrbk gives its snapshots
||| the name of the last part of a subvolume's path, and of the volume itself
||| for ".", and takes *, ? and [ as wildcards.
subvolumeNames : JSON -> Maybe (List String)
subvolumeNames (JArray names@(_ :: _)) = traverse name names
  where
    name : JSON -> Maybe String
    name (JString s) =
      if elem s ["", ".", ".."] || any (`elem` unpack s) ['/', '*', '?', '[']
        then Nothing
        else Just s
    name _ = Nothing
subvolumeNames _ = Nothing

days : JSON -> Maybe Integer
days (JNumber d) =
  let n = the Integer (cast d)
  in if n > 0 && cast n == d then Just n else Nothing
days _ = Nothing

keys : List String
keys =
  [ "device", "mapper", "mountPoint", "btrbkConfig", "target"
  , "volume", "snapshotDir", "subvolumes", "stateDir", "lockFile"
  , "scrubIntervalDays", "overdueDays"
  ]

||| Reports every problem at once.
fromObject : List (String, JSON) -> ValidatedL String Config
fromObject obj =
  [| MkConfig
       (path "device") (path "mapper") (path "mountPoint")
       (path "btrbkConfig") (path "target") (path "volume") (path "snapshotDir")
       (field "subvolumes" "a non-empty list of subvolume names: not . or .., and without /, *, ? or [" subvolumeNames)
       (path "stateDir") (path "lockFile")
       (field "scrubIntervalDays" "a positive whole number" days)
       (field "overdueDays" "a positive whole number" days)
  |] <* known
  where
    field : (key, expected : String) -> (JSON -> Maybe a) -> ValidatedL String a
    field key expected convert = case lookup key obj of
      Nothing => oneInvalid "\{key} is missing"
      Just value => maybe (oneInvalid "\{key} must be \{expected}") Valid (convert value)

    path : String -> ValidatedL String String
    path key = field key "an absolute path without empty, . or .. parts" absolutePath

    known : ValidatedL String ()
    known = case filter (not . (`elem` keys)) (map fst obj) of
      [] => Valid ()
      unknown :: more => Invalid (map ("unknown setting " ++) (unknown ::: more))

||| Whether `path` is below `dir`.
strictlyIn : (dir, path : String) -> Bool
strictlyIn dir path = isPrefixOf "\{dir}/" path

||| Whether `path` is `dir` or below it.
within : (dir, path : String) -> Bool
within dir path = path == dir || strictlyIn dir path

||| The lock file and the state directory must be outside the mount point,
||| which the mounted disk hides. The lock file must be outside the state
||| directory, where renaming a record over it would give it a new inode.
consistent : Config -> Either (List1 String) Config
consistent cfg =
  case mapMaybe id checks of
    [] => Right cfg
    err :: errs => Left (err ::: errs)
  where
    checks : List (Maybe String)
    checks =
      [ toMaybe (not (strictlyIn cfg.mountPoint cfg.target)) "target must be inside mountPoint"
      , toMaybe (within cfg.mountPoint cfg.lockFile) "lockFile must be outside mountPoint"
      , toMaybe (within cfg.mountPoint cfg.stateDir) "stateDir must be outside mountPoint"
      , toMaybe (within cfg.stateDir cfg.lockFile) "lockFile must be outside stateDir"
      ]

export
covering
loadConfig : (path : String) -> IO (Either (List1 String) Config)
loadConfig path = do
  Right text <- readFile path
    | Left err => pure (Left (singleton "cannot read \{path}: \{show err}"))
  pure $ case parse text of
    Just (JObject obj) => case fromObject obj of
      Valid cfg => consistent cfg
      Invalid errs => Left errs
    _ => Left (singleton "\{path} must hold a JSON object")
