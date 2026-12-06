{ inputs, ... }:
{
  dendritic.nixosModules."nixos/boot" =
    { pkgs, ... }:
    {
      imports = [ inputs.lanzaboote.nixosModules.lanzaboote ];

      boot = {
        loader = {
          efi.canTouchEfiVariables = true;

          # lanzaboote (below) drives the install via `lzbt` and signs
          # systemd-boot itself, so the stock systemd-boot installer must
          # stay off. Its settings are still read for the boot entries.
          systemd-boot = {
            enable = false;
            configurationLimit = 10;

            editor = false;
          };
        };
        kernelPackages = pkgs.linuxPackages_latest;

        plymouth = {
          enable = true;
          # default theme (bgrt/spinner); set `theme` to pick another
        };

        # Secure Boot: lanzaboote signs the boot chain with the sbctl keys.
        # Create them once with `doas sbctl create-keys` (writes /var/lib/sbctl),
        # then rebuild, `doas sbctl enroll-keys --microsoft`, reboot, enroll in
        # the MOK manager and enable Secure Boot in the firmware setup.
        lanzaboote = {
          enable = true;
          pkiBundle = "/var/lib/sbctl";
        };
      };

      environment.systemPackages = [ pkgs.sbctl ];
    };
}
