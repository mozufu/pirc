{
  pkgs,
  pirc-gateway,
  pirc-node,
}:
let
  # Keep the deployed Linux launcher unchanged until the VM passes. Build the
  # same Node package for the test, removing just its Linux --no-sandbox flag.
  candidate = pirc-node.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace crates/pirc-node/src/browser/engine/launch.rs \
        --replace-fail $'    #[cfg(target_os = "linux")]\n    "--no-sandbox",\n' ""
    '';
  });
  proxySecret = "nixos-browser-test-only-proxy-secret";
in
pkgs.testers.runNixOSTest {
  name = "pirc-browser-renderer-sandbox";
  nodes.machine = {
    imports = [ ./module.nix ];
    virtualisation = {
      cores = 2;
      memorySize = 2048;
    };
    services.pirc = {
      enable = true;
      gatewayPackage = pirc-gateway;
      nodePackage = candidate;
      port = 38600;
      localNode.id = "vm";
      workspaces.fixture.path = "/srv/pirc-fixture";
      allowedUsers = [ "fixture@example.test" ];
      allowedOrigins = [ "http://127.0.0.1:38600" ];
      allowedHosts = [ "127.0.0.1:38600" ];
      # Acceptance needs a catalog entry; no model request is made.
      models = {
        providers.fixture = {
          api = "openai-completions";
          baseUrl = "http://127.0.0.1:1/v1";
          apiKey = "synthetic-only";
          models = [ { id = "fixture-model"; } ];
        };
        defaultModel = {
          provider = "fixture";
          id = "fixture-model";
        };
      };
    };
    systemd.services.pirc.environment = {
      PIRC_PROXY_SECRET = proxySecret;
      PIRC_VAPID_SUBJECT = "mailto:fixture@example.test";
    };
    # Only the loopback fixture, not the Gateway (which uses 127.0.0.1).
    systemd.services.pirc-node.environment.PIRC_BROWSER_ALLOW_PRIVATE = "localhost";
    systemd.tmpfiles.rules = [
      "d /srv/pirc-fixture 0700 pirc pirc - -"
      "d /var/lib/pirc/Downloads 0700 pirc pirc - -"
    ];
  };

  testScript = ''
    start_all()
    machine.wait_for_unit("pirc-node.service")
    machine.wait_for_open_port(38600)
    machine.succeed("test \"$(systemctl show -p NoNewPrivileges --value pirc-node)\" = yes")
    machine.succeed("test \"$(systemctl show -p PrivateDevices --value pirc-node)\" = yes")
    try:
        print(machine.succeed(
            "PIRC_TEST_PROXY_SECRET=${proxySecret} "
            "${pkgs.lib.getExe' pkgs.nodejs_24 "node"} ${./browser-sandbox-smoke.mjs}"
        ))
    except Exception:
        print(machine.execute("journalctl -b -u pirc -u pirc-node --no-pager -n 100")[1])
        raise
  '';
}
