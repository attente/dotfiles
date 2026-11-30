{
  description = "Minimal NixOS configuration for lithium on Linode";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { nixpkgs, disko, ... }: {
    nixosConfigurations.lithium = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        disko.nixosModules.disko
        ({ modulesPath, ... }: {
          imports = [
            (modulesPath + "/profiles/minimal.nix")
            (modulesPath + "/virtualisation/linode-config.nix")
          ];

          disko.devices.disk.main = {
            device = "/dev/sda";
            type = "disk";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/";
            };
          };

          networking.hostName = "lithium";
          swapDevices = [ { device = "/dev/sdb"; } ];
          services.openssh.settings.KbdInteractiveAuthentication = false;
          users.users.root.openssh.authorizedKeys.keys = [
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEJDbwYv/HQpTJJ/OoqLDCOIl/8/OB6PquYTQ1t8I8z4 william@helium"
          ];
          nix.settings.experimental-features = [ "nix-command" "flakes" ];
          # hello.attente.ca: a reverse proxy for the service tunneled from oxygen.
          services.nginx = {
            enable = true;
            recommendedProxySettings = true;
            recommendedTlsSettings = true;
            virtualHosts."hello.attente.ca" = {
              enableACME = true;
              forceSSL = true;
              locations."/".proxyPass = "http://127.0.0.1:8787";
            };
          };
          security.acme = {
            acceptTerms = true;
            defaults.email = "william@attente.ca";
          };
          networking.firewall.allowedTCPPorts = [ 80 443 ];
          system.stateVersion = "26.05";
        })
      ];
    };
  };
}
