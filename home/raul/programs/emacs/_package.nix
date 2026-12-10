{
  pkgs,
  lib,
  inputs,
}:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;
  inherit (lib.strings) getVersion;

  baseEmacs = if isLinux then pkgs.emacs31-pgtk else pkgs.emacs31;

  # Every package init.el uses is built by Nix, so a fresh machine works on first
  # boot, offline, without MELPA or a compiler.
  emacsPkg = (pkgs.emacsPackagesFor baseEmacs).emacsWithPackages (epkgs: [
    epkgs.treesit-grammars.with-all-grammars
    epkgs.bison-mode
    epkgs.corfu
    epkgs.doom-themes
    epkgs.dumb-jump
    epkgs.envrc
    epkgs.nix-ts-mode
    epkgs.nushell-ts-mode
    epkgs.smex
    epkgs.typst-ts-mode
    epkgs.vterm
    (epkgs.melpaBuild {
      pname = "nbt-mode";
      version = "0.1.0";
      src = inputs.nbt-mode;
    })
  ]);

  # On macOS run the binary inside Emacs.app so the daemon gets a real app
  # identity (dock icon, menu bar, activatable via LaunchServices).
  daemonBinary =
    if isDarwin then
      "${emacsPkg}/Applications/Emacs.app/Contents/MacOS/Emacs"
    else
      "${emacsPkg}/bin/emacs";

  # The script both platform services run. A service manager hands its children
  # a minimal environment, so load the system and user ones first: without them
  # the daemon cannot find ssh, sudo, xdg-open, rg, direnv, …
  mkDaemonScript =
    config:
    pkgs.writeShellScript "emacs-daemon" ''
      source ${config.system.build.setEnvironment}
      source ${config.hjem.users.raul.environment.loadEnv}
      cd "$HOME"
      exec ${daemonBinary} --fg-daemon
    '';

  # `ec` is emacsclient, but it starts the daemon through the service manager
  # first. A plain `emacsclient -a ""` would instead spawn a second, unmanaged
  # daemon that inherits whatever environment the caller happens to have.
  ec = pkgs.writeShellScriptBin "ec" (
    ''
      client=${emacsPkg}/bin/emacsclient
    ''
    + lib.strings.optionalString isDarwin ''
      # The socket lives under TMPDIR, which `nix develop` and friends override.
      export TMPDIR="$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)"
    ''
    + ''

      [ "$#" -gt 0 ] || set -- -c

      # Over SSH without a forwarded display, a graphical frame would open on the
      # remote machine's screen: use the terminal instead.
      if [ -n "''${SSH_TTY-}" ] && [ -z "''${DISPLAY-}''${WAYLAND_DISPLAY-}" ]; then
        for arg in "$@"; do
          shift
          case "$arg" in
            -c | --create-frame) arg=-t ;;
          esac
          set -- "$@" "$arg"
        done
      fi

      running() { "$client" -a false --eval t >/dev/null 2>&1; }

      if ! running; then
    ''
    + (
      if isDarwin then
        ''
          if /bin/launchctl kickstart "gui/$(/usr/bin/id -u)/org.nixos.emacs" >/dev/null 2>&1; then
            for _ in $(${pkgs.coreutils}/bin/seq 150); do
              running && break
              ${pkgs.coreutils}/bin/sleep 0.2
            done
          fi
        ''
      else
        ''
          # Type=notify: returns once the daemon accepts connections.
          ${pkgs.systemd}/bin/systemctl --user start emacs.service >/dev/null 2>&1
        ''
    )
    + ''
      fi

      # Last resort if there is no service manager to ask (e.g. a bare SSH login).
      exec "$client" --alternate-editor= "$@"
    ''
  );

  # Bundle identifier shared by the daemon's Emacs.app; used to raise its frames
  # after forwarding a request.
  emacsBundleId = "org.gnu.Emacs";

  # Bundle identifier of the client .app.
  emacsClientBundleId = (import ../../default-apps/_associations.nix).apps.emacs.bundleId;

  # Info.plist for the client app; the whole bundle description lives here.
  emacsClientInfoPlist = pkgs.writeText "EmacsClient-Info.plist" (
    lib.generators.toPlist { escape = true; } {
      CFBundleDevelopmentRegion = "English";
      CFBundleExecutable = "EmacsClient";
      CFBundleIdentifier = emacsClientBundleId;
      CFBundleInfoDictionaryVersion = "6.0";
      CFBundleName = "Emacs Client";
      CFBundleDisplayName = "Emacs Client";
      CFBundlePackageType = "APPL";
      CFBundleIconFile = "EmacsClient";
      CFBundleShortVersionString = getVersion emacsPkg;
      CFBundleVersion = getVersion emacsPkg;
      LSMinimumSystemVersion = "11.0";
      LSApplicationCategoryType = "public.app-category.productivity";
      # No Dock icon: it is a transient event forwarder, not a real app window.
      LSUIElement = true;
      NSHighResolutionCapable = true;
      CFBundleDocumentTypes = [
        {
          CFBundleTypeName = "Text";
          CFBundleTypeRole = "Editor";
          LSItemContentTypes = [
            "public.text"
            "public.plain-text"
            "public.source-code"
            "public.script"
            "public.shell-script"
            "public.data"
          ];
        }
      ];
      CFBundleURLTypes = [
        {
          CFBundleURLName = "org-protocol";
          CFBundleURLSchemes = [ "org-protocol" ];
        }
      ];
    }
  );

  # macOS-only .app that forwards Finder/Spotlight/Dock/URL requests to the
  # running daemon via emacsclient, then exits.
  emacsClientApp = pkgs.stdenv.mkDerivation {
    pname = "emacs-client-app";
    version = getVersion emacsPkg;

    dontUnpack = true;

    # Stripping after install would invalidate the ad-hoc bundle signature.
    dontStrip = true;

    buildInputs = [ pkgs.apple-sdk ];

    meta.mainProgram = "Emacs Client";
    passthru.pname = "Emacs Client";
    passthru.version = getVersion emacsPkg;

    buildPhase = ''
      runHook preBuild

      # The preprocessor needs the emacsclient store path as an ObjC string
      # literal, hence the nested quoting.
      $CC -fobjc-arc -O2 -Wno-deprecated-declarations \
        -framework Cocoa -framework AppKit -framework Foundation \
        -DEMACSCLIENT="@\"${ec}/bin/ec\"" \
        -DEMACS_BUNDLE_ID="@\"${emacsBundleId}\"" \
        -o EmacsClient ${./emacsclient.m}

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall

      app="$out/Applications/Emacs Client.app"
      mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

      install -m755 EmacsClient "$app/Contents/MacOS/EmacsClient"
      install -m644 ${emacsClientInfoPlist} "$app/Contents/Info.plist"
      install -m644 \
        ${emacsPkg}/Applications/Emacs.app/Contents/Resources/Emacs.icns \
        "$app/Contents/Resources/EmacsClient.icns"

      # The linker already ad-hoc signs the Mach-O; sign the whole bundle too so
      # the signature also seals Info.plist and Resources. Best-effort: some
      # sandboxes don't expose codesign.
      if [ -x /usr/bin/codesign ]; then
        /usr/bin/codesign --force --deep --sign - "$app" >/dev/null 2>&1 || true
      fi

      runHook postInstall
    '';
  };
in
{
  inherit
    emacsPkg
    emacsBundleId
    emacsClientBundleId
    mkDaemonScript
    ec
    ;

  emacsClientApp = if isDarwin then emacsClientApp else null;
}
