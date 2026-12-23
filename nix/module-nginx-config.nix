{ pkgs }:
# The nginx configuration of the module, built as a NixOS system builds it,
# which checks it (gixy). Stands in for no run of nginx: that is
# pairing-proxy-test.nix.
(pkgs.nixos [
  ./module.nix
  {
    services.pirc = {
      enable = true;
      # Only its path is written into the configuration.
      gatewayPackage = pkgs.emptyDirectory;
      allowedUsers = [ "fixture@example.test" ];
      allowedOrigins = [ "https://pirc.test" ];
      allowedHosts = [ "pirc.test" ];
      nginx = {
        enable = true;
        hostName = "pirc.test";
        forwardAuthUri = "http://127.0.0.1:9091/auth";
        sslCertificate = "/run/fixture.crt";
        sslCertificateKey = "/run/fixture.key";
        deviceTokens = true;
        exposeNodeEndpoint = true;
      };
    };
    # Puts the configuration under /etc, where it can be asked for.
    services.nginx.enableReload = true;
  }
]).config.environment.etc."nginx/nginx.conf".source
