{
  lib,
  rustPlatform,
}:
rustPlatform.buildRustPackage {
  pname = "xsettings-theme";
  version = "0.1.0";

  # The workspace root.
  src = ../../.;

  cargoLock.lockFile = ../../Cargo.lock;

  cargoBuildFlags = [
    "-p"
    "xsettings-theme"
  ];
  cargoTestFlags = [
    "-p"
    "xsettings-theme"
  ];

  meta = {
    description = "Set the XSETTINGS theme keys, preserving other entries";
    platforms = lib.platforms.linux;
    mainProgram = "xsettings-theme";
  };
}
