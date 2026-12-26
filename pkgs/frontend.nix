{
  lib,
  stdenv,
  nodejs_24,
  pnpm,
  fetchPnpmDeps,
  pnpmConfigHook,
  makeWrapper,
  modrinth-code,
  nitroPreset ? "node-server",
  stateJson ? null,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "modrinth-frontend";
  version = "0.0.0";

  src = modrinth-code;

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    inherit pnpm;
    fetcherVersion = 4;
    hash = "sha256-DNhXDlB1Xs1CxV4IEyoE+7qNzt3yzKGRLJfIdVnXBNA=";
  };

  nativeBuildInputs = [
    nodejs_24
    pnpm
    pnpmConfigHook
    makeWrapper
  ];

  # Build-time defaults; runtime endpoints can be overridden via NUXT_* environment variables.
  NITRO_PRESET = nitroPreset;
  NODE_ENV = "production";
  BROWSER_BASE_URL = "http://127.0.0.1:8000/v2/";
  BASE_URL = "http://127.0.0.1:8000/v2/";
  CF_PAGES_BRANCH = "main";
  CF_PAGES_COMMIT_SHA = modrinth-code.rev or "unknown";

  preBuild = ''
    # Generate i18n coverage metadata required by @modrinth/ui
    node scripts/run.mjs coverage-i18n \
      --write packages/ui/src/layouts/wrapped/settings/language-settings/language-settings-coverage.generated.ts \
      --quiet

    # Build internal workspace dependencies that require compilation
    pnpm --filter @modrinth/api-client run build

    # Provide build-time generated state offline so Nuxt's build:before hook does not require network access
    mkdir -p apps/frontend/src/generated apps/frontend/src/public
    ${
      if stateJson != null then
        ''
          cp ${stateJson} apps/frontend/src/generated/state.json
        ''
      else
        ''
          node ${./generate-state.mjs} \
            apps/labrinth/fixtures/labrinth-seed-data-202508052143.sql \
            apps/labrinth/fixtures/minecraft-meta-seed-data-202508052143.sql \
            apps/frontend/src/generated/state.json \
            "$BROWSER_BASE_URL"
        ''
    }
    printf 'User-agent: *\nDisallow: /\n' > apps/frontend/src/public/robots.txt
  '';

  buildPhase = ''
    runHook preBuild
    pnpm --filter @modrinth/frontend run build
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/libexec/modrinth-frontend $out/bin
    cp -r apps/frontend/.output $out/libexec/modrinth-frontend/.output

    makeWrapper ${lib.getExe nodejs_24} $out/bin/modrinth-frontend \
      --add-flags "$out/libexec/modrinth-frontend/.output/server/index.mjs" \
      --set-default NODE_ENV production \
      --set-default HOST 127.0.0.1 \
      --set-default PORT 3000

    runHook postInstall
  '';

  meta = {
    description = "Modrinth website frontend (Nuxt / Nitro)";
    homepage = "https://github.com/modrinth/code";
    license = lib.licenses.agpl3Only;
    mainProgram = "modrinth-frontend";
    platforms = lib.platforms.linux;
  };
})
