{
  lib,
  rustPlatform,
  pkg-config,
  aws-lc,
  rust-jemalloc-sys,
  versionCheckHook,
  src,
  version,
  cargoLock,
}:
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "juicity-rs";
  inherit version;

  inherit src cargoLock;

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [
    aws-lc
    rust-jemalloc-sys
  ];

  cargoBuildFlags = [
    "--package"
    "juicity-client"
    "--package"
    "juicity-server"
  ];

  # The tests would rebuild everything with panic=unwind under upstream's
  # fat-LTO release profile; versionCheckHook already runs the binary.
  doCheck = false;

  env.JUICITY_BUILD_TAG = "v${finalAttrs.version}";

  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = true;
  versionCheckProgram = "${placeholder "out"}/bin/juicity-server";
  versionCheckProgramArg = "-v";

  meta = {
    description = "QUIC-based proxy tool";
    homepage = "https://github.com/juicity/juicity-rs";
    license = lib.licenses.agpl3Only;
    mainProgram = "juicity-server";
  };
})
