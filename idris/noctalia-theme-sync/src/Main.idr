||| Keeps GTK and Qt light/dark themes in step with Noctalia's theme mode. Run
||| from Noctalia's started and theme_mode_changed hooks.
module Main

import Data.List1
import Data.String
import System
import System.Errno
import System.File

%default total

data ThemeMode = Light | Dark

parseMode : String -> Maybe ThemeMode
parseMode "light" = Just Light
parseMode "dark" = Just Dark
parseMode _ = Nothing

record Themes where
  constructor MkThemes
  gtkTheme : String
  colorScheme : String
  qtScheme : String

themes : ThemeMode -> Themes
themes Light = MkThemes "adw-gtk3" "prefer-light" "BreezeLight"
themes Dark = MkThemes "adw-gtk3-dark" "prefer-dark" "BreezeDark"

||| Unset and empty both count as missing.
env : String -> IO (Maybe String)
env var = do
  value <- getEnv var
  pure (value >>= \v => if v == "" then Nothing else Just v)

||| The command's stdout without trailing newlines, as `$(...)` gives it.
covering
output : (cmd : String) -> IO String
output cmd = do
  (out, _) <- run cmd
  pure $ pack $ reverse $ dropWhile (== '\n') $ reverse $ unpack out

||| Exits on failure, as `set -e` did.
mustRun : List String -> IO ()
mustRun cmd = do
  0 <- system cmd
    | rc => die "noctalia-theme-sync: \{unwords cmd} exited with \{show rc}"
  pure ()

||| Noctalia's started hook sets no NOCTALIA_THEME_MODE, so ask the shell over
||| IPC, which is up before startup hooks run. color-scheme is only a fallback,
||| because Noctalia writes it asynchronously.
covering
currentMode : IO ThemeMode
currentMode = do
  reported <- case !(env "NOCTALIA_THEME_MODE") of
    Just mode => pure mode
    Nothing => output "noctalia msg theme-mode-get 2>/dev/null"
  case parseMode reported of
    Just mode => pure mode
    Nothing => do
      scheme <- output "dconf read /org/gnome/desktop/interface/color-scheme 2>/dev/null"
      pure (if "light" `isInfixOf` scheme then Light else Dark)

||| Groups that Plasma's tools write to kdeglobals. KConfig reads
||| system.kdeglobals as defaults beneath kdeglobals, so they would hide the
||| scheme.
isColorGroup : String -> Bool
isColorGroup line = any (`isPrefixOf` line) ["[Colors:", "[ColorEffects:", "[WM]"]

||| Drops each color group, from its header up to the next header.
dropColorGroups : List String -> List String
dropColorGroups = go False
  where
    go : Bool -> List String -> List String
    go _ [] = []
    go dropping (line :: rest) =
      let dropping' = if "[" `isPrefixOf` line then isColorGroup line else dropping
      in if dropping' then go dropping' rest else line :: go dropping' rest

||| Splits into lines as awk reads them: a final newline ends the last line.
fileLines : String -> List String
fileLines text =
  let parts = split (== '\n') text
  in if last parts == "" then init parts else forget parts

%foreign "C:rename,libc 6"
prim__rename : String -> String -> PrimIO Int32

||| Replaces `path` through a temporary file with the same mode, as
||| `gawk -i inplace` did, so KConfig never reads a half-written file. The PID
||| keeps the started and theme_mode_changed hooks from sharing the file.
covering
replaceFile : (path : String) -> (text : String) -> IO ()
replaceFile path text = do
  let tmp = "\{path}.\{show !getPID}.tmp"
  Right () <- writeFile tmp text
    | Left err => die "noctalia-theme-sync: cannot write \{tmp}: \{show err}"
  mustRun ["chmod", "--reference=\{path}", tmp]
  renamed <- primIO (prim__rename tmp path)
  when (renamed /= 0) $
    die "noctalia-theme-sync: cannot rename \{tmp}: \{strerror !getErrno}"

covering
dropKdeColorGroups : (path : String) -> IO ()
dropKdeColorGroups path = do
  Right text <- readFile path
    | Left _ => pure ()
  let lines = fileLines text
  when (any isColorGroup lines) $
    replaceFile path (concatMap (++ "\n") (dropColorGroups lines))

covering
main : IO ()
main = do
  let t = themes !currentMode
  -- GTK3 has no color-scheme, so it picks light or dark by theme name.
  mustRun ["dconf", "write", "/org/gnome/desktop/interface/gtk-theme", "'\{t.gtkTheme}'"]
  -- Written last, because a gtk-theme write after it makes GTK4 apps re-parse
  -- their theme as light.
  mustRun ["dconf", "write", "/org/gnome/desktop/interface/color-scheme", "'\{t.colorScheme}'"]
  -- X11 GTK apps read their theme from XSETTINGS instead of dconf.
  whenJust !(env "DISPLAY") $ \_ =>
    ignore $ system ["xsettings-theme", "--theme", t.gtkTheme]

  config <- case !(env "XDG_CONFIG_HOME") of
    Just dir => pure dir
    Nothing => case !(getEnv "HOME") of
      Just home => pure "\{home}/.config"
      Nothing => die "noctalia-theme-sync: HOME is not set"
  dropKdeColorGroups "\{config}/kdeglobals"
  -- Linked through the system profile, so the link follows Breeze upgrades and
  -- never points at a garbage-collected store path.
  mustRun
    [ "ln", "-sfn"
    , "/run/current-system/sw/share/color-schemes/\{t.qtScheme}.colors"
    , "\{config}/system.kdeglobals"
    ]
  -- Running Qt apps reload their palette on this signal. The first argument,
  -- 0, is PaletteChanged.
  mustRun
    [ "dbus-send", "--session", "--type=signal", "/KGlobalSettings"
    , "org.kde.KGlobalSettings.notifyChange", "int32:0", "int32:0"
    ]
