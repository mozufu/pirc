{
  pkgs,
  pirc-gateway,
}:
# The module's nginx virtual host, for real: which requests reach the gateway
# without forward auth, what they carry there, the limits on them and that the
# option closes them again, that a quiet event socket stays open, and the
# headers of the static files (nix/pairing-proxy-smoke.mjs). Forward auth is a
# fixture of that script.
let
  node = pkgs.lib.getExe' pkgs.nodejs_24 "node";
in
pkgs.testers.runNixOSTest {
  name = "pirc-pairing-proxy";
  nodes.machine = {
    imports = [ ./module.nix ];
    virtualisation = {
      cores = 2;
      memorySize = 2048;
    };
    services.pirc = {
      enable = true;
      gatewayPackage = pirc-gateway;
      port = 38600;
      localNode.enable = false;
      allowedUsers = [ "fixture@example.test" ];
      allowedOrigins = [ "http://pirc.test" ];
      allowedHosts = [ "pirc.test" ];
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
      nginx = {
        enable = true;
        hostName = "pirc.test";
        forceSSL = false;
        forwardAuthUri = "http://127.0.0.1:9091/auth";
        deviceTokens = true;
      };
    };
    # A test VM cannot switch configurations unless asked to.
    system.switch.enable = true;
    specialisation.closed.configuration.services.pirc.nginx.exposePairingRoutes = false;
    systemd.services.pirc.environment = {
      # The gateway wants a node token even with no node.
      PIRC_NODE_TOKENS = builtins.toJSON { none = "pairing-proxy-test-node-token-0001"; };
      PIRC_VAPID_SUBJECT = "mailto:fixture@example.test";
    };
  };

  testScript = ''
    def smoke(phase):
        print(machine.succeed(f"${node} ${./pairing-proxy-smoke.mjs} {phase}"))

    start_all()
    machine.wait_for_unit("pirc.service")
    machine.wait_for_unit("nginx.service")
    machine.wait_for_open_port(38600)
    machine.wait_for_open_port(80)
    try:
        smoke("exchange")
        smoke("sockets")
        smoke("full")
        # A recorder takes the gateway's place, to see what nginx sends it.
        machine.succeed("systemctl stop pirc.service")
        smoke("headers")
        # Empties the rate limit zones.
        machine.succeed("systemctl restart nginx.service")
        smoke("limits")
        machine.succeed(
            "/run/current-system/specialisation/closed/bin/switch-to-configuration test"
        )
        machine.wait_for_unit("nginx.service")
        machine.wait_for_open_port(80)
        smoke("closed")
    except Exception:
        print(machine.execute("journalctl -b -u pirc -u nginx --no-pager -n 100")[1])
        raise
  '';
}
