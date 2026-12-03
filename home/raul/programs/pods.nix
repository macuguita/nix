{ inputs, ... }:
{
  # Port of upstream's Home Manager module (packaging/nix/home-manager.nix) to hjem.
  dendritic.homeModules."home/raul/programs/pods" =
    { pkgs, ... }:
    let
      pods = inputs.pods.packages.${pkgs.stdenv.hostPlatform.system}.pods;

      extensionUuid = "pods@superwhisper.com";

      # Shipped under share/systemd/user, which hjem's `systemd.packages`
      # doesn't scan, so link it by hand like the upstream module does.
      unit = "${pods}/share/systemd/user/podsd.service";

      # Pods has no config option for this, only the settings file it rewrites
      # itself, so patch that before every start and keep the other settings.
      micOff = pkgs.writeShellScript "pods-mic-off" ''
        file="$STATE_DIRECTORY/settings.json"
        [ -s "$file" ] || echo '{"version":1,"ear_detection":"one","notifications":true}' > "$file"
        ${pkgs.jq}/bin/jq -c '.microphone = "off"' "$file" > "$file.new" &&
          ${pkgs.coreutils}/bin/mv "$file.new" "$file"
      '';
    in
    {
      # Also provides the GNOME extension through XDG_DATA_DIRS.
      packages = [ pods ];

      dconf.settings = {
        "org/gnome/shell" = {
          enabled-extensions = [ extensionUuid ];
        };
      };

      xdg.config.files = {
        "systemd/user/podsd.service".source = unit;
        "systemd/user/graphical-session.target.wants/podsd.service".source = unit;

        # Keeps Pods from making the AirPods the default microphone.
        "systemd/user/podsd.service.d/mic-off.conf".text = ''
          [Service]
          ExecStartPre=${micOff}
        '';
      };
    };
}
