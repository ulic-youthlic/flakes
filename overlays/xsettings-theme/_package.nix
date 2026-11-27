{
  lib,
  buildRustTool,
}:
buildRustTool {
  pname = "xsettings-theme";
  meta = {
    description = "Set the XSETTINGS theme keys, preserving other entries";
    platforms = lib.platforms.linux;
  };
}
