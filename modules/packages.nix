{ inputs, ... }:
let
  module =
    { ... }:
    {
      nixpkgs.overlays = [
        (
          self: super:
          let
            pkgs = self.pkgs;
            lib = self.lib;
            inherit (self.stdenv.hostPlatform) isDarwin isLinux;
          in
          {
            screenshot = pkgs.callPackage ../packages/screenshot { };
            changeVolume = pkgs.callPackage ../packages/changeVolume { };
            record = pkgs.callPackage ../packages/record { };
            pw-gui = pkgs.callPackage ../packages/pw-gui { };
            mcaselector = pkgs.callPackage ../packages/mcaselector { };
            vineflower = pkgs.callPackage ../packages/vineflower { };
            ryubing-canary = pkgs.callPackage ../packages/ryubing-canary { };
            docker-desktop = pkgs.callPackage ../packages/docker-desktop { };
            jbcontext = pkgs.callPackage ../packages/jbcontext { };
            sync-bt-keys = pkgs.callPackage ../packages/sync-bt-keys { };

            # nixpkgs' cargo setup hook forces AWS_LC_SYS_USE_SYSTEM=1 on every
            # vendored Rust build, but this revision's mistral-vibe doesn't ship
            # the system AWS-LC that pkg-config then looks for (fixed upstream;
            # drop this override after the next nixpkgs bump past it).
            mistral-vibe = super.mistral-vibe.overrideAttrs (old: {
              passthru = old.passthru // {
                vibe-rs = old.passthru.vibe-rs.overrideAttrs (vibe: {
                  buildInputs = vibe.buildInputs ++ [ super.aws-lc ];
                });
              };
            });

            # Upstream pandora-launcher-unwrapped doesn't produce a macOS .app.
            # Mirrors https://github.com/NixOS/nixpkgs/pull/557789, plus a rebased
            # https://github.com/Moulberry/PandoraLauncher/pull/551 for bwrap on NixOS.
            pandora-launcher-unwrapped = super.pandora-launcher-unwrapped.overrideAttrs (
              old:
              let
                infoPlist = lib.generators.toPlist { escape = true; } {
                  CFBundleDevelopmentRegion = "en";
                  CFBundleDisplayName = "Pandora Launcher";
                  CFBundleExecutable = "pandora_launcher";
                  CFBundleIconFile = "mac.icns";
                  CFBundleIdentifier = "com.moulberry.pandoralauncher";

                  CFBundleInfoDictionaryVersion = "6.0";
                  CFBundleName = "Pandora Launcher";
                  CFBundlePackageType = "APPL";
                  CFBundleShortVersionString = old.version;
                  CFBundleVersion = old.version;
                  NSHighResolutionCapable = true;
                  NSMicrophoneUsageDescription = "A Minecraft mod wants to access your microphone.";
                };
              in
              {
                patches = (old.patches or [ ]) ++ [ ../packages/pandora-launcher/bwrap-nix.patch ];

                postPatch = (old.postPatch or "") + ''
                  substituteInPlace crates/schema/src/curseforge.rs \
                    --replace-fail \
                    'pub const CURSEFORGE_API_KEY: &str = "$2a$10$YXf6dyJfJZM4zeChdr.RDOvWN.L48AN0dQShQO8/cVc5ho1wA8ZbS";' \
                    'pub const CURSEFORGE_API_KEY: &str = "$2a$10$bL4bIL5pUWqfcO7KQtnMReakwtfHbNKh6v1uTpKlzhwoueEJQnPnm";'
                '';

                nativeBuildInputs =
                  lib.filter (
                    p:
                    !(builtins.elem p [
                      super.copyDesktopItems
                      super.imagemagick
                      super.patchelf
                    ])
                  ) old.nativeBuildInputs
                  ++ lib.optionals isLinux [
                    super.copyDesktopItems
                    super.imagemagick
                    super.patchelf
                  ];

                desktopItems = lib.optionals isLinux [
                  (super.makeDesktopItem {
                    name = "com.moulberry.pandoralauncher";
                    desktopName = "Pandora Launcher";
                    genericName = "Unofficial Minecraft Launcher";
                    exec = "pandora_launcher";
                    icon = "pandora_launcher";
                    startupWMClass = "PandoraLauncher";
                  })
                ];

                inherit infoPlist;

                postInstall =
                  lib.optionalString isDarwin ''
                    mkdir -p $out/Applications/PandoraLauncher.app/Contents/{MacOS,Resources}
                    cp package/mac.icns $out/Applications/PandoraLauncher.app/Contents/Resources/
                    printf '%s' ${lib.escapeShellArg infoPlist} > $out/Applications/PandoraLauncher.app/Contents/Info.plist
                    ln -s $out/bin/pandora_launcher $out/Applications/PandoraLauncher.app/Contents/MacOS/pandora_launcher
                  ''
                  + lib.optionalString isLinux ''
                    for size in 16 24 32 48 64 128 256; do
                      geometry="$size"x"$size"
                      mkdir -p "$out/share/icons/hicolor/$geometry/apps"
                      magick -background none package/windows.svg -resize "$geometry" \
                        "$out/share/icons/hicolor/$geometry/apps/pandora_launcher.png"
                    done
                  '';
              }
            );

            # The wrapper is a symlinkJoin, so it copies the .app bundle above but
            # its executable still points at the unwrapped binary. Re-point it at
            # the wrapped one so Java/module envs are set.
            pandora-launcher = super.pandora-launcher.overrideAttrs (old: {
              buildCommand =
                (old.buildCommand or "")
                + lib.optionalString isDarwin ''
                  if [ -d $out/Applications/PandoraLauncher.app ]; then
                    rm -rf $out/Applications/PandoraLauncher.app
                    mkdir -p $out/Applications/PandoraLauncher.app/Contents/MacOS
                    ln -s ${builtins.head old.paths}/Applications/PandoraLauncher.app/Contents/Info.plist $out/Applications/PandoraLauncher.app/Contents/Info.plist
                    ln -s ${builtins.head old.paths}/Applications/PandoraLauncher.app/Contents/Resources $out/Applications/PandoraLauncher.app/Contents/Resources
                    ln -s $out/bin/pandora_launcher $out/Applications/PandoraLauncher.app/Contents/MacOS/pandora_launcher
                  fi
                '';
            });

            # TODO: remove when it is updated upstream
            whatsapp-for-mac = super.whatsapp-for-mac.overrideAttrs (old: rec {
              version = "2.26.41.28";
              src = super.fetchzip {
                extension = "zip";
                name = "WhatsApp.app";
                url = "https://web.whatsapp.com/desktop/mac_native/release/?version=${version}&extension=zip&configuration=Release&branch=master";
                hash = "sha256-JyIXe5uU2KuDz2rCXuN2tcvo03bRuqmoWhxov8+/Se8=";
              };
            });

            # Update vesktop and fix rich presence. Vencord comes from nixpkgs so
            # nothing is downloaded from GitHub at runtime.
            vesktop = (super.vesktop.override { withSystemVencord = true; }).overrideAttrs (finalAttrs: old: {
              version = "1.7.2";

              src = pkgs.fetchFromGitHub {
                owner = "Vencord";
                repo = "Vesktop";
                rev = "v${finalAttrs.version}";
                hash = "sha256-BvUcoCNUj+O5Qs3V2V4hvZJI6RwcxfmwmPFNYNQXX4U=";
              };

              buildInputs = old.buildInputs ++ (lib.optionals isLinux ( with pkgs; [
                libx11
                libxrandr
                libxtst
                libxt
              ]));

              pnpmDeps = pkgs.fetchPnpmDeps {
                inherit (finalAttrs) pname version src patches;
                pnpm = pkgs.pnpm_12;
                fetcherVersion = 5;
                hash = "sha256-sPc/crZsQM2CNmCiwnxWKLDNMk/Vnsaao97NrUnwdow=";
              };

              # Fix rich presence
              postPatch = (old.postPatch or "") + ''
                substituteInPlace src/renderer/patches/rpc.ts --replace-fail \
                  'setObservedGamesCallback\(\i,\i,(\i),\i\)\{' \
                  'setObservedGamesCallback\(\i,(\i),\i\)\{'
              '';
            });
          }
        )
      ];
    };
in
{
  dendritic.nixosModules."nixos/packages" = module;
  dendritic.darwinModules."darwin/packages" = module;
}
