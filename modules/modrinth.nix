{
  defaultLabrinthPackage ? null,
  defaultFrontendPackage ? null,
}:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.modrinth;
  apiCfg = cfg.api;
  webCfg = cfg.website;

  apiConnectHostPort =
    if lib.hasPrefix "0.0.0.0:" apiCfg.bindAddress then
      "127.0.0.1:" + lib.removePrefix "0.0.0.0:" apiCfg.bindAddress
    else if lib.hasPrefix "[::]:" apiCfg.bindAddress then
      "127.0.0.1:" + lib.removePrefix "[::]:" apiCfg.bindAddress
    else
      apiCfg.bindAddress;

  apiPort = lib.toInt (lib.last (lib.splitString ":" apiCfg.bindAddress));

  defaultLabrinthEnv = {
    RUST_LOG = apiCfg.rustLog;
    BIND_ADDR = apiCfg.bindAddress;
    SELF_ADDR = apiCfg.selfUrl;
    SITE_URL = apiCfg.siteUrl;
    CDN_URL = apiCfg.cdnUrl;

    DATABASE_URL = cfg.database.url;
    MINECRAFT_META_DATABASE_URL = cfg.database.minecraftMetaUrl;

    REDIS_TOPOLOGY = "standalone";
    REDIS_CONNECTION_TYPE = "pooled";
    REDIS_CACHE_LOCKING_STRATEGY = "local";
    REDIS_URL = cfg.redis.url;

    SEARCH_BACKEND = "elasticsearch";
    ELASTICSEARCH_URL = cfg.search.url;
    ELASTICSEARCH_INDEX_PREFIX = cfg.search.indexPrefix;
    ELASTICSEARCH_USERNAME = cfg.search.username;
    ELASTICSEARCH_PASSWORD = cfg.search.password;

    CLICKHOUSE_REPLICATED = "false";
    CLICKHOUSE_URL = cfg.clickhouse.url;
    CLICKHOUSE_USER = cfg.clickhouse.user;
    CLICKHOUSE_PASSWORD = cfg.clickhouse.password;
    CLICKHOUSE_DATABASE = cfg.clickhouse.database;

    TEMPORAL_ADDRESS = cfg.temporal.address;
    TEMPORAL_NAMESPACE = cfg.temporal.namespace;

    KAFKA_BOOTSTRAP_SERVERS = cfg.kafka.bootstrapServers;
    KAFKA_CLIENT_ID = cfg.kafka.clientId;

    STORAGE_BACKEND = apiCfg.storageBackend;
    MOCK_FILE_PATH = apiCfg.localStoragePath;

    LABRINTH_ADMIN_KEY = apiCfg.adminKey;
    LABRINTH_EXTERNAL_NOTIFICATION_KEY = apiCfg.externalNotificationKey;
    RATE_LIMIT_IGNORE_KEY = apiCfg.rateLimitIgnoreKey;

    SMTP_HOST = if cfg.mailpit.enable then "127.0.0.1" else "localhost";
    SMTP_PORT = toString cfg.mailpit.smtpPort;
    SMTP_TLS = "none";

    ARCHON_URL = "none";
    PYRO_API_KEY = "none";
    SENTRY_DSN = "none";
    SENTRY_ENVIRONMENT = "development";
  };

  apiEnv = defaultLabrinthEnv // apiCfg.environment;

  defaultWebsiteEnv = {
    NODE_ENV = "production";
    HOST = webCfg.host;
    PORT = toString webCfg.port;
    NUXT_API_BASE_URL = webCfg.apiBaseUrl;
    NUXT_PUBLIC_API_BASE_URL = webCfg.publicApiBaseUrl;
    NUXT_PUBLIC_SITE_URL = webCfg.siteUrl;
    NUXT_PUBLIC_COOKIE_SECURE = lib.boolToString webCfg.cookieSecure;
    NUXT_RATE_LIMIT_IGNORE_KEY = apiCfg.rateLimitIgnoreKey;
  };

  websiteEnv = defaultWebsiteEnv // webCfg.environment;

  apiPrepareScript = pkgs.writeShellScript "modrinth-api-prepare" ''
    set -euo pipefail

    mkdir -p "${apiCfg.localStoragePath}"

    ${lib.optionalString cfg.search.createLocally ''
      echo "Waiting for OpenSearch at ${cfg.search.url}..."
      for _ in $(seq 1 120); do
        if ${lib.getExe pkgs.curl} -fsS "${cfg.search.url}/_cluster/health?wait_for_status=yellow&timeout=2s" >/dev/null 2>&1; then
          break
        fi
        sleep 1
      done
    ''}

    echo "Running Labrinth migrations..."
    ${lib.getExe apiCfg.package} --run-background-task migrations

    ${lib.optionalString apiCfg.seedDatabase ''
      has_seed="$(${pkgs.postgresql}/bin/psql "${cfg.database.url}" -tAc "SELECT count(*) FROM public.loaders WHERE loader = 'fabric';")"
      if [ "$has_seed" = "0" ]; then
        echo "Seeding Labrinth database with initial fixtures..."
        ${pkgs.postgresql}/bin/psql "${cfg.database.url}" -v ON_ERROR_STOP=1 \
          -f "${apiCfg.package}/share/labrinth/fixtures/labrinth-seed-data-202508052143.sql"
      fi

      if ! ${lib.getExe pkgs.curl} -fsS "${cfg.search.url}/_alias/${cfg.search.indexPrefix}_projects" >/dev/null 2>&1; then
        echo "Building initial search index..."
        ${lib.getExe apiCfg.package} --run-background-task index-search
      fi
    ''}
  '';
in
{
  options.services.modrinth = {
    enable = lib.mkEnableOption "Modrinth API (Labrinth) and Website (Frontend)";

    api = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = cfg.enable;
        defaultText = lib.literalExpression "config.services.modrinth.enable";
        description = "Whether to enable the Modrinth backend API (Labrinth).";
      };

      package = lib.mkOption {
        type = lib.types.package;
        default =
          if defaultLabrinthPackage != null then
            defaultLabrinthPackage pkgs.stdenv.hostPlatform.system
          else
            pkgs.modrinth-labrinth;
        defaultText = lib.literalExpression "pkgs.modrinth-labrinth";
        description = "The Labrinth package to use.";
      };

      bindAddress = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1:8000";
        example = "0.0.0.0:8000";
        description = "Address and port for Labrinth HTTP server to bind to.";
      };

      selfUrl = lib.mkOption {
        type = lib.types.str;
        default = "http://${apiConnectHostPort}";
        defaultText = lib.literalExpression ''"http://127.0.0.1:8000"'';
        description = "URL Labrinth uses to refer to itself (`SELF_ADDR`).";
      };

      siteUrl = lib.mkOption {
        type = lib.types.str;
        default = webCfg.siteUrl;
        defaultText = lib.literalExpression "config.services.modrinth.website.siteUrl";
        description = "Public URL of the Modrinth website (`SITE_URL`).";
      };

      cdnUrl = lib.mkOption {
        type = lib.types.str;
        default = "file://${apiCfg.localStoragePath}";
        defaultText = lib.literalExpression ''"file:///var/lib/modrinth-api/files"'';
        description = "CDN base URL (`CDN_URL`).";
      };

      storageBackend = lib.mkOption {
        type = lib.types.enum [
          "local"
          "s3"
        ];
        default = "local";
        description = "File storage backend (`STORAGE_BACKEND`).";
      };

      localStoragePath = lib.mkOption {
        type = lib.types.path;
        default = "/var/lib/modrinth-api/files";
        description = "Directory used when `storageBackend = \"local\"` (`MOCK_FILE_PATH`).";
      };

      adminKey = lib.mkOption {
        type = lib.types.str;
        default = "feedbeef";
        description = ''
          Default admin key (`LABRINTH_ADMIN_KEY`). For production deployments,
          override this via `services.modrinth.api.environmentFile` instead of
          storing secrets in the Nix store.
        '';
      };

      rateLimitIgnoreKey = lib.mkOption {
        type = lib.types.str;
        default = "feedbeef";
        description = ''
          Shared rate-limit bypass key between Labrinth and the website frontend.
          For production deployments, override via `environmentFile`.
        '';
      };

      externalNotificationKey = lib.mkOption {
        type = lib.types.str;
        default = "beeffeed";
        description = "External notification key (`LABRINTH_EXTERNAL_NOTIFICATION_KEY`).";
      };

      noBackgroundTasks = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Pass `--no-background-tasks` to Labrinth.";
      };

      seedDatabase = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Automatically seed initial categories, loaders, Minecraft versions,
          default test users, and build the initial search index if the database
          is empty.
        '';
      };

      rustLog = lib.mkOption {
        type = lib.types.str;
        default = "info,sqlx::query=warn";
        description = "Value of `RUST_LOG` for Labrinth.";
      };

      environment = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Additional environment variables passed to Labrinth.";
      };

      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional systemd EnvironmentFile for secrets (OAuth keys, S3 tokens, etc.).";
      };

      openFirewall = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Open the Labrinth API port in the firewall.";
      };
    };

    website = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = cfg.enable;
        defaultText = lib.literalExpression "config.services.modrinth.enable";
        description = "Whether to enable the Modrinth website frontend (Nuxt / Nitro).";
      };

      package = lib.mkOption {
        type = lib.types.package;
        default =
          if defaultFrontendPackage != null then
            defaultFrontendPackage pkgs.stdenv.hostPlatform.system
          else
            pkgs.modrinth-frontend;
        defaultText = lib.literalExpression "pkgs.modrinth-frontend";
        description = "The Modrinth frontend package to use.";
      };

      host = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Host address for the Nitro web server to bind to.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 3000;
        description = "Port for the Nitro web server to listen on.";
      };

      apiBaseUrl = lib.mkOption {
        type = lib.types.str;
        default = "http://${apiConnectHostPort}/v2/";
        defaultText = lib.literalExpression ''"http://127.0.0.1:8000/v2/"'';
        description = "Server-side (SSR) Labrinth API v2 base URL (`NUXT_API_BASE_URL`).";
      };

      publicApiBaseUrl = lib.mkOption {
        type = lib.types.str;
        default = "http://localhost:${toString apiPort}/v2/";
        defaultText = lib.literalExpression ''"http://localhost:8000/v2/"'';
        description = "Browser-facing Labrinth API v2 base URL (`NUXT_PUBLIC_API_BASE_URL`).";
      };

      siteUrl = lib.mkOption {
        type = lib.types.str;
        default = "http://localhost:${toString webCfg.port}";
        defaultText = lib.literalExpression ''"http://localhost:3000"'';
        description = "Public site URL (`NUXT_PUBLIC_SITE_URL`).";
      };

      cookieSecure = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Set Secure attribute on cookies (`NUXT_PUBLIC_COOKIE_SECURE`). Enable when serving over HTTPS.";
      };

      environment = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Additional environment variables passed to the website server.";
      };

      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional systemd EnvironmentFile for website secrets.";
      };

      openFirewall = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Open the website port in the firewall.";
      };
    };

    database = {
      createLocally = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Create and configure local PostgreSQL databases for Labrinth and minecraft-meta.";
      };

      host = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "PostgreSQL host.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 5432;
        description = "PostgreSQL port.";
      };

      name = lib.mkOption {
        type = lib.types.str;
        default = "labrinth";
        description = "Main Labrinth PostgreSQL database name.";
      };

      user = lib.mkOption {
        type = lib.types.str;
        default = "labrinth";
        description = "Main Labrinth PostgreSQL user.";
      };

      url = lib.mkOption {
        type = lib.types.str;
        default = "postgresql://${cfg.database.user}@${cfg.database.host}:${toString cfg.database.port}/${cfg.database.name}";
        defaultText = lib.literalExpression ''"postgresql://labrinth@127.0.0.1:5432/labrinth"'';
        description = "PostgreSQL connection URL for Labrinth (`DATABASE_URL`).";
      };

      minecraftMetaName = lib.mkOption {
        type = lib.types.str;
        default = "launchermeta";
        description = "Minecraft metadata PostgreSQL database name.";
      };

      minecraftMetaUser = lib.mkOption {
        type = lib.types.str;
        default = "launchermeta";
        description = "Minecraft metadata PostgreSQL user.";
      };

      minecraftMetaUrl = lib.mkOption {
        type = lib.types.str;
        default = "postgresql://${cfg.database.minecraftMetaUser}@${cfg.database.host}:${toString cfg.database.port}/${cfg.database.minecraftMetaName}";
        defaultText = lib.literalExpression ''"postgresql://launchermeta@127.0.0.1:5432/launchermeta"'';
        description = "PostgreSQL connection URL for minecraft-meta (`MINECRAFT_META_DATABASE_URL`).";
      };
    };

    redis = {
      createLocally = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Configure a local Redis server for Labrinth.";
      };

      host = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Redis host.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 6379;
        description = "Redis port.";
      };

      url = lib.mkOption {
        type = lib.types.str;
        default = "redis://${cfg.redis.host}:${toString cfg.redis.port}";
        defaultText = lib.literalExpression ''"redis://127.0.0.1:6379"'';
        description = "Redis connection URL (`REDIS_URL`).";
      };
    };

    clickhouse = {
      createLocally = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Configure a local ClickHouse server for Labrinth analytics.";
      };

      url = lib.mkOption {
        type = lib.types.str;
        default = "http://127.0.0.1:8123";
        description = "ClickHouse HTTP URL (`CLICKHOUSE_URL`).";
      };

      database = lib.mkOption {
        type = lib.types.str;
        default = "labrinth";
        description = "ClickHouse database name (`CLICKHOUSE_DATABASE`).";
      };

      user = lib.mkOption {
        type = lib.types.str;
        default = "default";
        description = "ClickHouse user (`CLICKHOUSE_USER`).";
      };

      password = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "ClickHouse password (`CLICKHOUSE_PASSWORD`).";
      };
    };

    search = {
      createLocally = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Configure a local OpenSearch instance (Elasticsearch-compatible, Apache 2.0) for project search.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 9200;
        description = "Local OpenSearch HTTP port.";
      };

      url = lib.mkOption {
        type = lib.types.str;
        default = "http://127.0.0.1:${toString cfg.search.port}";
        defaultText = lib.literalExpression ''"http://127.0.0.1:9200"'';
        description = "Elasticsearch/OpenSearch URL (`ELASTICSEARCH_URL`).";
      };

      indexPrefix = lib.mkOption {
        type = lib.types.str;
        default = "labrinth";
        description = "Search index prefix (`ELASTICSEARCH_INDEX_PREFIX`).";
      };

      username = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Search backend username.";
      };

      password = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Search backend password.";
      };

      javaOpts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [
          "-Xms256m"
          "-Xmx512m"
        ];
        description = "JVM options for local OpenSearch.";
      };
    };

    temporal = {
      createLocally = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Run a local Temporal dev server (`temporal server start-dev` with persistent SQLite DB) required by Labrinth.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 7233;
        description = "Temporal gRPC port.";
      };

      uiPort = lib.mkOption {
        type = lib.types.port;
        default = 8233;
        description = "Temporal Web UI port.";
      };

      address = lib.mkOption {
        type = lib.types.str;
        default = "http://127.0.0.1:${toString cfg.temporal.port}";
        defaultText = lib.literalExpression ''"http://127.0.0.1:7233"'';
        description = "Temporal gRPC endpoint (`TEMPORAL_ADDRESS`).";
      };

      namespace = lib.mkOption {
        type = lib.types.str;
        default = "default";
        description = "Temporal namespace (`TEMPORAL_NAMESPACE`).";
      };
    };

    kafka = {
      bootstrapServers = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1:19092";
        description = "Kafka bootstrap servers (`KAFKA_BOOTSTRAP_SERVERS`).";
      };

      clientId = lib.mkOption {
        type = lib.types.str;
        default = "labrinth";
        description = "Kafka client ID (`KAFKA_CLIENT_ID`).";
      };
    };

    mailpit = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable local Mailpit SMTP server for capturing outgoing emails.";
      };

      smtpPort = lib.mkOption {
        type = lib.types.port;
        default = 1025;
        description = "Mailpit SMTP port.";
      };

      webPort = lib.mkOption {
        type = lib.types.port;
        default = 8025;
        description = "Mailpit Web UI port.";
      };
    };

    nginx = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Configure nginx virtual hosts in front of the Modrinth website and API.";
      };

      websiteHostName = lib.mkOption {
        type = lib.types.str;
        default = "localhost";
        description = "Virtual host name for the Modrinth website.";
      };

      apiHostName = lib.mkOption {
        type = lib.types.str;
        default = "api.localhost";
        description = "Virtual host name for the Labrinth API.";
      };

      enableACME = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable ACME (Let's Encrypt) for the nginx virtual hosts.";
      };

      forceSSL = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Force HTTPS redirect on the nginx virtual hosts.";
      };
    };
  };

  config = lib.mkIf (apiCfg.enable || webCfg.enable) {
    users.users.modrinth = lib.mkIf apiCfg.enable {
      isSystemUser = true;
      group = "modrinth";
      home = "/var/lib/modrinth-api";
    };
    users.groups.modrinth = lib.mkIf apiCfg.enable { };

    systemd.tmpfiles.rules = lib.mkIf apiCfg.enable [
      "d /var/lib/modrinth-api 0750 modrinth modrinth -"
      "d ${apiCfg.localStoragePath} 0750 modrinth modrinth -"
    ];

    services.postgresql = lib.mkIf (apiCfg.enable && cfg.database.createLocally) {
      enable = true;
      ensureDatabases = [
        cfg.database.name
        cfg.database.minecraftMetaName
      ];
      ensureUsers = [
        {
          name = cfg.database.user;
          ensureDBOwnership = true;
        }
        {
          name = cfg.database.minecraftMetaUser;
          ensureDBOwnership = true;
        }
      ];
      authentication = lib.mkBefore ''
        host ${cfg.database.name} ${cfg.database.user} 127.0.0.1/32 trust
        host ${cfg.database.name} ${cfg.database.user} ::1/128 trust
        host postgres ${cfg.database.user} 127.0.0.1/32 trust
        host postgres ${cfg.database.user} ::1/128 trust
        host ${cfg.database.minecraftMetaName} ${cfg.database.minecraftMetaUser} 127.0.0.1/32 trust
        host ${cfg.database.minecraftMetaName} ${cfg.database.minecraftMetaUser} ::1/128 trust
      '';
    };

    services.redis.servers.modrinth = lib.mkIf (apiCfg.enable && cfg.redis.createLocally) {
      enable = true;
      bind = cfg.redis.host;
      port = cfg.redis.port;
    };

    services.clickhouse = lib.mkIf (apiCfg.enable && cfg.clickhouse.createLocally) {
      enable = true;
    };

    services.opensearch = lib.mkIf (apiCfg.enable && cfg.search.createLocally) {
      enable = true;
      extraJavaOptions = lib.mkDefault cfg.search.javaOpts;
      settings = {
        "network.host" = "127.0.0.1";
        "http.port" = cfg.search.port;
        "discovery.type" = "single-node";
        "plugins.security.disabled" = true;
      };
    };

    services.mailpit.instances.modrinth = lib.mkIf cfg.mailpit.enable {
      smtp = "127.0.0.1:${toString cfg.mailpit.smtpPort}";
      listen = "127.0.0.1:${toString cfg.mailpit.webPort}";
    };

    systemd.services.modrinth-db-init = lib.mkIf (apiCfg.enable && cfg.database.createLocally) {
      description = "Initialize Modrinth minecraft-meta PostgreSQL schema and seed data";
      wantedBy = [ "multi-user.target" ];
      after = [ "postgresql.target" ];
      requires = [ "postgresql.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = "modrinth";
        Group = "modrinth";
      };
      script = ''
        set -euo pipefail
        PSQL="${pkgs.postgresql}/bin/psql"
        META_URL="${cfg.database.minecraftMetaUrl}"

        has_table="$($PSQL "$META_URL" -tAc "SELECT to_regclass('public.minecraft_versions') IS NOT NULL;")"
        if [ "$has_table" != "t" ]; then
          echo "Applying minecraft-meta schema migrations..."
          $PSQL "$META_URL" -v ON_ERROR_STOP=1 \
            -f "${apiCfg.package}/share/labrinth/minecraft-meta-migrations/20261014_180018_initial.sql"
          $PSQL "$META_URL" -v ON_ERROR_STOP=1 \
            -f "${apiCfg.package}/share/labrinth/minecraft-meta-migrations/20261018_170446_maven_exports.sql"
        fi

        ${lib.optionalString apiCfg.seedDatabase ''
          version_count="$($PSQL "$META_URL" -tAc "SELECT count(*) FROM public.minecraft_versions;")"
          if [ "$version_count" = "0" ]; then
            echo "Seeding minecraft-meta database..."
            $PSQL "$META_URL" -v ON_ERROR_STOP=1 \
              -f "${apiCfg.package}/share/labrinth/fixtures/minecraft-meta-seed-data-202508052143.sql"
          fi
        ''}
      '';
    };

    systemd.services.modrinth-clickhouse-init =
      lib.mkIf (apiCfg.enable && cfg.clickhouse.createLocally)
        {
          description = "Create Modrinth ClickHouse database";
          wantedBy = [ "multi-user.target" ];
          after = [ "clickhouse.service" ];
          requires = [ "clickhouse.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            DynamicUser = true;
          };
          script = ''
            set -euo pipefail
            CURL="${lib.getExe pkgs.curl}"
            for _ in $(seq 1 60); do
              if $CURL -fsS "${cfg.clickhouse.url}/ping" >/dev/null 2>&1; then
                break
              fi
              sleep 1
            done
            $CURL -fsS "${cfg.clickhouse.url}/" \
              --data-binary "CREATE DATABASE IF NOT EXISTS ${cfg.clickhouse.database}"
          '';
        };

    systemd.services.modrinth-temporal = lib.mkIf (apiCfg.enable && cfg.temporal.createLocally) {
      description = "Local Temporal server for Modrinth Labrinth";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      serviceConfig = {
        DynamicUser = true;
        StateDirectory = "modrinth-temporal";
        Restart = "on-failure";
        RestartSec = 5;
        ExecStart = "${lib.getExe pkgs.temporal-cli} server start-dev --ip 127.0.0.1 --port ${toString cfg.temporal.port} --ui-port ${toString cfg.temporal.uiPort} --db-filename /var/lib/modrinth-temporal/temporal.db";
        ExecStartPost = pkgs.writeShellScript "modrinth-temporal-ready" ''
          set -euo pipefail
          for _ in $(seq 1 60); do
            if ${lib.getExe pkgs.temporal-cli} operator cluster health --address "127.0.0.1:${toString cfg.temporal.port}" >/dev/null 2>&1; then
              exit 0
            fi
            sleep 0.5
          done
          echo "Temporal failed to become healthy in time" >&2
          exit 1
        '';
      };
    };

    systemd.services.modrinth-api = lib.mkIf apiCfg.enable {
      description = "Modrinth API Server (Labrinth)";
      wantedBy = [ "multi-user.target" ];
      after =
        [ "network.target" ]
        ++ lib.optionals cfg.database.createLocally [
          "postgresql.target"
          "modrinth-db-init.service"
        ]
        ++ lib.optional cfg.redis.createLocally "redis-modrinth.service"
        ++ lib.optionals cfg.clickhouse.createLocally [
          "clickhouse.service"
          "modrinth-clickhouse-init.service"
        ]
        ++ lib.optional cfg.search.createLocally "opensearch.service"
        ++ lib.optional cfg.temporal.createLocally "modrinth-temporal.service"
        ++ lib.optional cfg.mailpit.enable "mailpit-modrinth.service";
      requires =
        lib.optionals cfg.database.createLocally [
          "postgresql.target"
          "modrinth-db-init.service"
        ]
        ++ lib.optional cfg.redis.createLocally "redis-modrinth.service"
        ++ lib.optionals cfg.clickhouse.createLocally [
          "clickhouse.service"
          "modrinth-clickhouse-init.service"
        ]
        ++ lib.optional cfg.temporal.createLocally "modrinth-temporal.service";
      wants = lib.optional cfg.search.createLocally "opensearch.service";

      environment = apiEnv;

      serviceConfig = {
        User = "modrinth";
        Group = "modrinth";
        StateDirectory = "modrinth-api";
        WorkingDirectory = "${apiCfg.package}/share/labrinth";
        ExecStartPre = "${apiPrepareScript}";
        ExecStart = lib.concatStringsSep " " (
          [
            (lib.getExe apiCfg.package)
            "--no-migrations"
          ]
          ++ lib.optional apiCfg.noBackgroundTasks "--no-background-tasks"
        );
        EnvironmentFile = lib.mkIf (apiCfg.environmentFile != null) apiCfg.environmentFile;
        Restart = "on-failure";
        RestartSec = 5;
        TimeoutStartSec = "5min";

        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ReadWritePaths = [ apiCfg.localStoragePath ];
      };
    };

    systemd.services.modrinth-website = lib.mkIf webCfg.enable {
      description = "Modrinth Website Frontend (Nuxt / Nitro)";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ] ++ lib.optional apiCfg.enable "modrinth-api.service";
      wants = lib.optional apiCfg.enable "modrinth-api.service";

      environment = websiteEnv;

      serviceConfig = {
        DynamicUser = true;
        ExecStart = lib.getExe webCfg.package;
        EnvironmentFile = lib.mkIf (webCfg.environmentFile != null) webCfg.environmentFile;
        Restart = "on-failure";
        RestartSec = 5;

        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };

    services.nginx = lib.mkIf cfg.nginx.enable {
      enable = true;
      recommendedProxySettings = true;
      recommendedTlsSettings = lib.mkDefault true;
      recommendedOptimisation = lib.mkDefault true;
      recommendedGzipSettings = lib.mkDefault true;

      virtualHosts = lib.mkMerge [
        (lib.mkIf webCfg.enable {
          ${cfg.nginx.websiteHostName} = {
            inherit (cfg.nginx) enableACME forceSSL;
            locations."/" = {
              proxyPass = "http://${webCfg.host}:${toString webCfg.port}";
              proxyWebsockets = true;
            };
          };
        })
        (lib.mkIf apiCfg.enable {
          ${cfg.nginx.apiHostName} = {
            inherit (cfg.nginx) enableACME forceSSL;
            locations."/" = {
              proxyPass = "http://${apiConnectHostPort}";
              proxyWebsockets = true;
              extraConfig = ''
                client_max_body_size 512m;
              '';
            };
          };
        })
      ];
    };

    networking.firewall.allowedTCPPorts =
      lib.optional apiCfg.openFirewall apiPort ++ lib.optional webCfg.openFirewall webCfg.port;
  };
}
