{ inputs, ... }:
{
  dendritic.nixosModules."nixos/network" =
    { ... }:
    {
      networking = {
        usePredictableInterfaceNames = true;

        nameservers = [
          "1.1.1.2"
          "1.0.0.2"
          "2606:4700:4700::1112"
        ];

        enableIPv6 = true;
      };

      services.resolved = {
        enable = true;
        settings.Resolve.MulticastDNS = false;
      };

      systemd = {
        # `system.etc.overlay.mutable = true` allows cloudflare-warp to write a
        # static `/etc/resolv.conf` that shadows NixOS's symlink and forces
        # systemd-resolved into `foreign` mode; restore the stub symlink.
        tmpfiles.rules = [
          "L+ /etc/resolv.conf - - - - /run/systemd/resolve/stub-resolv.conf"
        ];

        services = {
          NetworkManager-wait-online.enable = false;

          # stop resolved from being restarted when config changes
          systemd-resolved.stopIfChanged = false;
        };
      };
    };
}
