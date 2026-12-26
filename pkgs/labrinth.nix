{
  lib,
  rustPlatform,
  pkg-config,
  cmake,
  gnumake,
  perl,
  nasm,
  clang,
  protobuf,
  openssl,
  zlib,
  cyrus_sasl,
  curl,
  modrinth-code,
}:

rustPlatform.buildRustPackage {
  pname = "labrinth";
  version = "2.7.0";

  src = modrinth-code;

  cargoHash = "sha256-m0/zDT4JJwJCHUHOMpRTnH+B2d/ECQua0JdBbSLsZB0=";

  cargoBuildFlags = [
    "--package"
    "labrinth"
    "--bin"
    "labrinth"
  ];

  # Tests require live PostgreSQL, Redis, ClickHouse, Kafka, and Elasticsearch instances.
  doCheck = false;

  dontUseCmakeConfigure = true;

  # Build vendored aws-lc-sys, zstd-sys, and tikv-jemalloc-sys (with profiling)
  # to match upstream Labrinth builds without system header conflicts.
  dontCargoUseSystemLibs = true;

  nativeBuildInputs = [
    pkg-config
    cmake
    gnumake
    perl
    nasm
    clang
    protobuf
    rustPlatform.bindgenHook
  ];

  buildInputs = [
    openssl
    zlib
    cyrus_sasl
    curl
  ];

  env = {
    SQLX_OFFLINE = "true";
    GIT_HASH = modrinth-code.rev or "unknown";
    RUST_MIN_STACK = "268435456";
    # Match upstream [profile.release-labrinth] settings while keeping standard release target dir
    CARGO_PROFILE_RELEASE_OPT_LEVEL = "2";
    CARGO_PROFILE_RELEASE_LTO = "thin";
    CARGO_PROFILE_RELEASE_PANIC = "unwind";
  };

  postInstall = ''
    mkdir -p $out/share/labrinth
    cp -r apps/labrinth/assets $out/share/labrinth/assets
    cp -r apps/labrinth/migrations $out/share/labrinth/migrations
    cp -r apps/labrinth/fixtures $out/share/labrinth/fixtures
    cp -r apps/meta-generator/toasty/migrations $out/share/labrinth/minecraft-meta-migrations
  '';

  meta = {
    description = "Modrinth backend API server (Labrinth)";
    homepage = "https://github.com/modrinth/code";
    license = lib.licenses.agpl3Only;
    mainProgram = "labrinth";
    platforms = lib.platforms.linux;
  };
}
