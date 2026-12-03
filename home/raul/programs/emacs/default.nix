{ inputs, ... }:
{
  dendritic.homeModules."home/raul/programs/emacs" =
    {
      pkgs,
      lib,
      ...
    }:
    let
      inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;
      inherit (lib.lists) optionals;
      inherit (lib.modules) mkIf;
      inherit (lib.strings) concatMapStrings;

      emacs = import ./_package.nix { inherit pkgs lib inputs; };

      mimeTypes = (import ../../default-apps/_associations.nix).apps.emacs.linux;

      emacsclientDesktop = pkgs.writeText "emacsclient.desktop" ''
        [Desktop Entry]
        Name=Emacs Client
        GenericName=Text Editor
        Comment=Edit text
        Exec=${emacs.ec}/bin/ec -c -n %F
        Icon=emacs
        Type=Application
        Categories=Development;TextEditor;
        StartupNotify=true
        StartupWMClass=Emacs
        MimeType=${concatMapStrings (type: "${type};") mimeTypes}
      '';
    in
    {
      packages = [
        emacs.emacsPkg
        emacs.ec
      ]
      ++ optionals isDarwin [ emacs.emacsClientApp ];

      xdg.config.files = {
        "emacs/early-init.el".source = ./early-init.el;
        "emacs/init.el".source = ./init.el;
      };

      xdg.data.files."applications/emacsclient.desktop" = mkIf isLinux {
        source = emacsclientDesktop;
      };

      environment.sessionVariables = {
        EDITOR = "ec -t";
        VISUAL = "ec -c";
      };
    };

  # The daemon itself is a platform service.
  dendritic.nixosModules."nixos/programs/emacs" =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      emacs = import ./_package.nix { inherit pkgs lib inputs; };
    in
    {
      systemd.user.services.emacs = {
        description = "Emacs daemon";

        # Start with the graphical session, once it has exported WAYLAND_DISPLAY
        # and friends, so frames and `xdg-open` work.
        wantedBy = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];

        # Otherwise NixOS pins PATH to coreutils and a few others.
        enableDefaultPath = false;

        # Don't throw away open buffers on every rebuild.
        restartIfChanged = false;

        serviceConfig = {
          Type = "notify";
          ExecStart = emacs.mkDaemonScript config;
          ExecStop = "${emacs.emacsPkg}/bin/emacsclient --eval '(kill-emacs)'";
          SuccessExitStatus = 15;
          Restart = "always";
        };
      };
    };

  dendritic.darwinModules."darwin/emacs" =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      emacs = import ./_package.nix { inherit pkgs lib inputs; };
    in
    {
      launchd.user.agents.emacs = {
        command = "${emacs.mkDaemonScript config}";
        serviceConfig = {
          RunAtLoad = true;
          KeepAlive = true;
          ProcessType = "Interactive";
          StandardErrorPath = "${config.users.users.raul.home}/Library/Logs/emacs-daemon.log";
        };
      };
    };
}
