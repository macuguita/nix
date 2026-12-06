{ inputs, ... }:
{
  dendritic.nixosModules."nixos/eac" =
    { pkgs, lib, ... }:
    let
      serviceName = "easyanticheat_eos";
      serviceBinary = "/usr/local/bin/${serviceName}";
      serviceLibraries = [
        pkgs.systemd
        pkgs.stdenv.cc.cc.lib
      ];
    in
    {
      imports = [ inputs.eacnix.nixosModules.default ];

      eacnix = {
        enable = true;
        vendor = "fedora";
        mode = "specialisation";
        boot.addToBootOrder = true;
      };

      environment.systemPackages = [ pkgs.epic-games-launcher ];

      specialisation.eac.configuration = {
        boot.kernelParams = lib.mkAfter [
          "sysctl.kernel.kexec_load_disabled=1"
        ];

        security.polkit = {
          enable = true;
          enablePkexecWrapper = true;
        };

        programs.nix-ld = {
          enable = true;
          libraries = serviceLibraries;
        };

        systemd.tmpfiles.rules = [
          "d /usr/local/bin 0755 root root -"
          "d /usr/lib/systemd/system/sockets.target.d 0755 root root -"
        ];

        systemd.sockets.${serviceName} = {
          wantedBy = [ "sockets.target" ];
          socketConfig.ListenSequentialPacket = "@${serviceName}";
        };

        systemd.services.${serviceName} = {
          description = "Easy Anti-Cheat (Epic Online Services)";
          requires = [ "${serviceName}.socket" ];
          startLimitIntervalSec = 10;
          startLimitBurst = 20;
          unitConfig.ConditionPathExists = serviceBinary;
          environment = {
            EAC_MODE_SERVICE = "1";
            NIX_LD = pkgs.stdenv.cc.bintools.dynamicLinker;
            NIX_LD_LIBRARY_PATH = lib.makeLibraryPath serviceLibraries;
          };
          serviceConfig = {
            ExecStart = serviceBinary;
            Type = "notify";
            NonBlocking = true;
            TimeoutStartSec = 10;
          };
        };
      };
    };
}
