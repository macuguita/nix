{ inputs, ... }:
{
  dendritic.nixosModules."nixos/services" =
    { pkgs, ... }:
    {
      services = {
        avahi = {
          enable = true;
          nssmdns4 = true;
          nssmdns6 = true;
          openFirewall = true;
        };

        dbus = {
          enable = true;
          implementation = "broker";
        };

        cloudflare-warp.enable = true;
        tailscale.enable = true;

        gvfs.enable = true;
      };

      systemd.services.cloudflare-warp = {
        after = [
          "systemd-resolved.service"
          "NetworkManager.service"
          "systemd-tmpfiles-setup.service"
        ];
        wants = [ "systemd-resolved.service" ];
      };

      systemd.services.cloudflare-warp-setup = {
        description = "Declaratively register and configure Cloudflare WARP (WireGuard)";

        after = [
          "cloudflare-warp.service"
          "network-online.target"
        ];
        wants = [ "network-online.target" ];
        requires = [ "cloudflare-warp.service" ];
        wantedBy = [ "multi-user.target" ];

        path = [
          pkgs.cloudflare-warp
          pkgs.gnugrep
          pkgs.coreutils
        ];

        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = pkgs.writeShellScript "cloudflare-warp-setup" ''
            set -euo pipefail

            ready=0
            for _ in $(seq 1 30); do
              if warp-cli --accept-tos status >/dev/null 2>&1; then
                ready=1
                break
              fi
              sleep 1
            done
            if [ "$ready" -ne 1 ]; then
              echo "cloudflare-warp-setup: warp-svc IPC never became ready" >&2
              exit 1
            fi

            needs_connect=0

            if ! warp-cli --accept-tos registration show >/dev/null 2>&1; then
              warp-cli --accept-tos registration new
              needs_connect=1
            fi

            if ! warp-cli --accept-tos settings | grep -q 'WARP tunnel protocol: WireGuard'; then
              warp-cli --accept-tos tunnel protocol set WireGuard
              needs_connect=1
            fi

            if [ "$needs_connect" -eq 1 ]; then
              warp-cli --accept-tos connect
            fi
          '';
        };
      };
    };
}
