{
  pkgs,
  modrinthModule,
}:

pkgs.testers.runNixOSTest {
  name = "modrinth-api-and-website";

  nodes.machine = {
    imports = [ modrinthModule ];

    virtualisation = {
      memorySize = 4096;
      cores = 4;
      diskSize = 4096;
    };

    services.modrinth = {
      enable = true;
      search.javaOpts = [
        "-Xms256m"
        "-Xmx512m"
      ];
    };
  };

  testScript = ''
    from datetime import timedelta

    machine.start()
    machine.wait_for_unit("multi-user.target", timeout=timedelta(seconds=300))

    machine.wait_for_unit("postgresql.target")
    machine.wait_for_unit("redis-modrinth.service")
    machine.wait_for_unit("clickhouse.service")
    machine.wait_for_unit("opensearch.service")
    machine.wait_for_unit("modrinth-temporal.service")
    machine.wait_for_unit("modrinth-api.service", timeout=timedelta(seconds=180))
    machine.wait_for_unit("modrinth-website.service", timeout=timedelta(seconds=120))

    machine.wait_for_open_port(8000, timeout=timedelta(seconds=120))
    machine.wait_for_open_port(3000, timeout=timedelta(seconds=120))

    with subtest("Labrinth API responds to health, tags, and search endpoints"):
      root = machine.succeed("curl -fsS http://127.0.0.1:8000/")
      assert "modrinth" in root.lower() or "labrinth" in root.lower(), root

      categories = machine.succeed("curl -fsS http://127.0.0.1:8000/v2/tag/category")
      assert "technology" in categories, categories

      loaders = machine.succeed("curl -fsS http://127.0.0.1:8000/v2/tag/loader")
      assert "fabric" in loaders, loaders

      game_versions = machine.succeed("curl -fsS http://127.0.0.1:8000/v2/tag/game_version")
      assert "1.21" in game_versions or "1.7.2" in game_versions, game_versions

      search = machine.succeed("curl -fsS 'http://127.0.0.1:8000/v2/search?limit=5'")
      assert "hits" in search, search

    with subtest("Modrinth Website responds with rendered HTML"):
      html = machine.succeed("curl -fsS http://127.0.0.1:3000/")
      assert "Modrinth" in html, html[:500]
  '';
}
