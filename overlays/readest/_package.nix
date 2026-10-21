{
  lib,
  stdenvNoCC,
  nodejs_24,
  pnpm_11,
  fetchPnpmDeps,
  pnpmConfigHook,
  src,
  date,
  rev,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "readest-web";
  version = "0.12.16-unstable.${date}-git${builtins.substring 0 7 rev}";
  inherit src;

  nativeBuildInputs = [
    nodejs_24
    pnpm_11
    pnpmConfigHook
  ];

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_11;
    fetcherVersion = 4;
    hash = "sha256-eOWraOZIFcFsP+uRfyILudyR44WTMj9yB8Ae8GwNvo0=";
  };

  env = {
    NEXT_TELEMETRY_DISABLED = "1";
    BUILD_STANDALONE = "true";
    NODE_OPTIONS = "--max-old-space-size=8192";
  };

  buildPhase = ''
    runHook preBuild

    pnpm --filter @readest/readest-app setup-vendors
    pnpm --filter @readest/readest-app build-web --webpack

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    # The standalone tree roots server.js at apps/readest-app; hoist the app to
    # $out so the server sits at $out/server.js and the pnpm store at
    # $out/node_modules. The app's own node_modules links climb past apps/ and
    # would escape $out once it moves, so resolve those to the store first.
    cp -r apps/readest-app/.next/standalone/. $out/
    cp -r apps/readest-app/.next/static/. $out/apps/readest-app/.next/static/
    cp -r apps/readest-app/public/. $out/apps/readest-app/public/
    find $out/apps/readest-app -type l -exec sh -c 'for l; do ln -sfn "$(readlink -f "$l")" "$l"; done' sh {} +
    shopt -s dotglob
    for f in $out/apps/readest-app/*; do
      if [ -d "$out/$(basename "$f")" ]; then
        cp -a "$f/." "$out/$(basename "$f")/"
      else
        mv "$f" $out/
      fi
    done
    rm -rf $out/apps

    runHook postInstall
  '';

  meta = {
    description = "Readest standalone web app from upstream readest/readest";
    homepage = "https://github.com/readest/readest";
    license = lib.licenses.agpl3Plus;
    platforms = lib.platforms.all;
  };
})
