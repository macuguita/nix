{ inputs, ... }:
{
  dendritic.homeModules."home/raul/shell" =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      inherit (pkgs.stdenv.hostPlatform) isLinux isDarwin;
      inherit (lib.lists) optionals;
      inherit (lib.meta) getExe;
      inherit (lib.strings) optionalString;

      nu = getExe pkgs.nushell;

      # Where nushell looks for its config when XDG_CONFIG_HOME is unset.
      nuDir = if isDarwin then "Library/Application Support/nushell" else ".config/nushell";

      dotnetDir = "Library/Application Support/dotnetup/dotnet";

      # `source` in nushell needs the file to exist at parse time, so the
      # integration scripts are generated at build time instead of at startup.
      generate = name: command: pkgs.runCommand "${name}.nu" { } "export HOME=$TMPDIR; ${command} > $out";
    in
    {
      packages =
        with pkgs;
        [
          jq
          ffmpeg-full
          yt-dlp
          vim
          btop
          ripgrep
          fzf
          nix-your-shell
          nushell
          carapace
          bat
          git
          jujutsu
          openssh
        ]
        ++ optionals isLinux [
          brightnessctl
          sync-bt-keys
        ];

      files = {
        # zsh stays the login shell so that /etc/zshenv and friends set up the
        # Nix environment, then hands interactive terminals over to nushell.
        ".zshrc".text = ''
          if [ -f "${config.environment.loadEnv}" ]; then
            source "${config.environment.loadEnv}"
          fi

          ${optionalString isDarwin ''
            # VS Code reads its environment from zsh, so it needs dotnet here too.
            export DOTNET_ROOT="$HOME/${dotnetDir}"
            export PATH="$DOTNET_ROOT:$PATH"
          ''}
          # Running `zsh` from inside nushell still gives you zsh.
          if [[ -t 0 && -t 1 && $TERM != dumb && -z $ZSH_EXECUTION_STRING ]] &&
            [[ ''${$(ps -o comm= -p $PPID):t} != (|-)nu ]]; then
            stty stop undef
            if [[ -o login ]]; then
              exec ${nu} --login
            else
              exec ${nu}
            fi
          fi
        '';

        "${nuDir}/config.nu".source = ./config.nu;
        "${nuDir}/autoload/theme.nu".source = ./theme.nu;

        "${nuDir}/autoload/direnv.nu".text = ''
          $env.config.hooks.pre_prompt ++= [
            {||
              let diff = ${getExe pkgs.direnv} export json | from json | default {} | transpose name value

              # direnv reports variables to unset as null
              for var in ($diff | where value == null) {
                hide-env --ignore-errors $var.name
              }
              for var in ($diff | where value != null) {
                load-env { $var.name: $var.value }
              }

              if ($env.PATH | describe) == "string" {
                $env.PATH = $env.PATH | split row (char esep)
              }
            }
          ]
        '';

        "${nuDir}/autoload/fzf.nu".source = generate "fzf" "${getExe pkgs.fzf} --nushell";

        "${nuDir}/autoload/nix-your-shell.nu".source =
          generate "nix-your-shell" "${getExe pkgs.nix-your-shell} nu";

        # The first line carapace prints puts a directory under the build-time
        # HOME on PATH, so drop it.
        "${nuDir}/autoload/carapace.nu".source =
          generate "carapace" "${getExe pkgs.carapace} _carapace nushell | sed '1{/^\\$env.PATH/d}'";

        "${nuDir}/autoload/darwin.nu" = lib.modules.mkIf isDarwin {
          text = ''
            alias doas = sudo

            # .NET 10 + MAUI for class, installed with dotnetup outside Nix.
            $env.DOTNET_ROOT = $"($nu.home-dir)/${dotnetDir}"
            $env.PATH = $env.PATH
              | prepend $env.DOTNET_ROOT
              # Docker Desktop's credential helpers (docker-credential-desktop, …)
              # live inside the app bundle; ~/.docker/config.json expects them on PATH.
              | append $"($nu.home-dir)/Applications/Nix User Apps/Docker.app/Contents/Resources/bin"
              | uniq
          '';
        };

        ".ssh/config".text = ''
          Host mac
            HostName 192.168.1.151
            User raul
            IdentityFile ~/.sshKey/id_ed25519_mac

          Host nix
            HostName 192.168.1.150
            User raul
            IdentityFile ~/.sshKey/id_ed25519_nix

          Host github.com
            HostName github.com
            User git
            IdentityFile ~/.sshKey/id_ed25519_personal

          Host github.com-uni
            HostName github.com
            User git
            IdentityFile ~/.sshKey/id_ed25519_uni

          Host codeberg.org
            HostName codeberg.org
            User git
            IdentityFile ~/.sshKey/id_ed25519_personal

          Host tangled.org
            HostName tangled.org
            User git
            IdentityFile ~/.sshKey/id_ed25519_personal_tangled

          Host server
            HostName geekom.local
            User raul
            IdentityFile ~/.sshKey/id_ed25519_geekom

          Host opc
            HostName 158.179.210.199
            User opc
            IdentityFile ~/.sshKey/opcKey
        '';
      };
    };
}
