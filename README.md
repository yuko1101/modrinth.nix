# modrinth.nix

A Nix Flake to build and run the [`modrinth/code`](https://github.com/modrinth/code) backend API (**Labrinth**) and website (**Frontend / Nuxt + Nitro**) on NixOS.

## Flake Outputs

- `packages.<system>.labrinth` — Modrinth backend API (`apps/labrinth`) bundled with assets, migrations, and fixtures
- `packages.<system>.frontend` — Modrinth website (`apps/frontend`, Nitro `node-server`)
- `overlays.default` — Overlay providing `pkgs.modrinth-labrinth` and `pkgs.modrinth-frontend`
- `nixosModules.default` / `nixosModules.modrinth` — `services.modrinth` NixOS module
- `nixosConfigurations.modrinth-vm` — Preconfigured NixOS QEMU VM with port forwarding for local testing
- `checks.<system>.vm-test` — NixOS VM integration test verifying service startup and HTTP responses for the API, Website, and dependencies

## Usage on NixOS

Add this repository to your `flake.nix` inputs and enable `services.modrinth` in your NixOS configuration:

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    modrinth.url = "path:/path/to/modrinth.nix";
  };

  outputs = { nixpkgs, modrinth, ... }: {
    nixosConfigurations.my-host = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        modrinth.nixosModules.default
        {
          services.modrinth = {
            enable = true;

            # Optionally configure public URLs and Nginx reverse proxy
            # api.bindAddress = "127.0.0.1:8000";
            # website.host = "127.0.0.1";
            # website.port = 3000;
            # website.publicApiBaseUrl = "https://api.example.com/v2/";
            # website.siteUrl = "https://modrinth.example.com";
            # website.cookieSecure = true;
            # nginx = {
            #   enable = true;
            #   websiteHostName = "modrinth.example.com";
            #   apiHostName = "api.example.com";
            #   enableACME = true;
            #   forceSSL = true;
            # };
          };
        }
      ];
    };
  };
}
```

### Auto-Configured Dependent Services

When `services.modrinth.enable = true` is set, the following local dependencies are configured automatically (each can be set to `createLocally = false` to point to an external service instead):

| Component | Default Local Setup | Port |
| --- | --- | --- |
| PostgreSQL (`labrinth` / `launchermeta`) | `services.postgresql` + automatic schema setup | `5432` |
| Redis | `services.redis.servers.modrinth` | `6379` |
| ClickHouse | `services.clickhouse` + automatic DB creation | `8123` |
| Search Engine | `services.opensearch` (Elasticsearch-compatible, Apache 2.0) | `9200` |
| Temporal | `modrinth-temporal.service` (`temporal server start-dev` + SQLite) | `7233` (UI: `8233`) |
| Labrinth API | `modrinth-api.service` | `8000` |
| Website Frontend | `modrinth-website.service` | `3000` |

Optionally enable `services.modrinth.mailpit.enable = true` to run Mailpit (SMTP `1025` / Web UI `8025`).

### Seed Data & Default Credentials

When `services.modrinth.api.seedDatabase = true` (default), initial categories, loaders, Minecraft versions, test users, and the search index are automatically populated on first start:

- Admin session token: `Authorization: Bearer mra_admin`
- Regular user session token: `Authorization: Bearer mra_user`
- Admin key: `Modrinth-Admin: feedbeef`

> **Production Note**: Avoid placing secrets (`adminKey`, `rateLimitIgnoreKey`, OAuth / S3 / Stripe keys, etc.) in the Nix store. Provide them via `services.modrinth.api.environmentFile` and `services.modrinth.website.environmentFile` instead.

## Building & Testing

```bash
# Build individual packages
nix build .#labrinth
nix build .#frontend

# Run the NixOS VM integration test
nix flake check -L

# Boot a local QEMU VM and test in your browser
# (Website: http://localhost:3000, API: http://localhost:8000, Mailpit: http://localhost:8025)
nix run .#nixosConfigurations.modrinth-vm.config.system.build.vm
```

## License

MIT License — see [LICENSE](./LICENSE).
(Note: upstream [`modrinth/code`](https://github.com/modrinth/code) is licensed under AGPL-3.0-only.)

