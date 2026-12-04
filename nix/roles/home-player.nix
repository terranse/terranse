# Home Player on the TV: the backend as a system service, the kiosk shell as
# one account's user service, running fullscreen over the always-on Plasma the
# desktop role logs in. Everything the app needs to know about the household's
# other services is written here; every secret is a reference to a variable in
# the file `just secrets htpc` installs.
{
  config,
  lib,
  inputs,
  ...
}:
let
  cfg = config.roles.home-player;
  ref = name: "\${env:${name}}";
in
{
  imports = [
    inputs.home-player.nixosModules.default
    inputs.home-manager.nixosModules.home-manager
  ];

  options.roles.home-player = {
    enable = lib.mkEnableOption "the Home Player backend and kiosk shell";

    kioskUser = lib.mkOption {
      type = lib.types.str;
      default = config.roles.desktop.autologinUser;
      defaultText = lib.literalExpression "config.roles.desktop.autologinUser";
      description = "Account that runs the kiosk shell. No other account gets it.";
    };

    tvApps = lib.mkOption {
      type =
        let
          app = lib.types.submodule (
            { config, ... }:
            {
              options = {
                package = lib.mkOption {
                  type = lib.types.package;
                  description = "The package to install.";
                };
                entry = lib.mkOption {
                  type = lib.types.str;
                  default = lib.getName config.package;
                  defaultText = lib.literalExpression "lib.getName package";
                  description = ''
                    The package's .desktop file, without the suffix, when it is
                    not named after the package (org.example.App.desktop, say).
                  '';
                };
              };
            }
          );
        in
        lib.types.listOf (lib.types.coercedTo lib.types.package (package: { inherit package; }) app);
      default = [ ];
      example = lib.literalExpression "[ pkgs.discord ]";
      description = ''
        Desktop apps to install and show among Home Player's Apps. A package
        only in environment.systemPackages is still on Plasma's desktop, but
        not on the TV's homescreen: the backend shows only the entries named
        here.
      '';
    };

    secretsFile = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/home-player-secrets/env";
      description = ''
        KEY=value file with the API keys, placed by `just secrets`. Not under
        the kiosk user's home: the backend is a system service and needs no
        login to start. A string so that the path is never copied into the Nix
        store.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = map (app: app.package) cfg.tvApps;

    services.home-player = {
      enable = true;
      # Without a file the backend fails loudly, rather than start with no keys
      # and fail later on the TV.
      environmentFile = cfg.secretsFile;
      # The remote and the update watchdog both want the machine to stay
      # reachable for a scheduled wake.
      wakeOnLan.enable = true;

      settings = {
        # Loopback only: the backend has no authentication of its own.
        backend = {
          host = "127.0.0.1";
          port = 9600;
        };

        providers = {
          jellyfin = {
            url = "http://media.edholm.cc:8096";
            api_token = ref "JELLYFIN_API_KEY";
            # Not a secret, so not in the env file.
            user_id = "ab08126b51044224a5012d3749122f4f";
          };
          sonarr = {
            url = "http://media.edholm.cc:8989";
            api_token = ref "SONARR_API_KEY";
          };
          radarr = {
            url = "http://media.edholm.cc:7878";
            api_token = ref "RADARR_API_KEY";
          };
          # Requests join the Upcoming rows. Seerr's own key, not Jellyfin's.
          jellyseerr = {
            url = "http://media.edholm.cc:5055";
            api_token = ref "SEERR_API_KEY";
          };
          gamesync.url = "http://gaming.edholm.cc:9766";
          desktop.apps = map (app: app.entry) cfg.tvApps;
          waydroid.apps = [
            {
              name = "Aurora Store";
              package = "com.aurora.store";
            }
          ];
        };

        # Pairs a Moonlight client without anyone typing a PIN.
        sunshine = {
          host = "gaming.edholm.cc";
          username = "admin";
          password = ref "SUNSHINE_PASSWORD";
        };

        # Hands the graphics card to the gaming PC and wakes it when a game
        # starts. Without this the backend calls every game ready at once and
        # Moonlight dials a PC that is asleep. The workstation's LAN address,
        # as the box has no name for it.
        gpu_manager = {
          url = "http://192.168.1.200:8080";
          # game-sync's host as gpu-manager names that VM.
          vm_map."gaming.edholm.cc" = "gaming";
          # The whole card, what the gaming PC holds today; a game's own
          # profile choice still wins.
          default_profile = "Q-24C";
        };

        home_assistant = {
          url = "http://home.edholm.cc:8123";
          token = ref "HA_TOKEN";
          tv = "media_player.android_tv_2";
          receiver = "media_player.marantz_sr6009";
          # The Home screen: one row per room on this floor, the house row,
          # and the moods. The moods are HA scenes and a script, so they can
          # be changed in the HA app without a new build.
          floor = "entreplan";
          house = [
            "lock.ytterdorr"
            "light.android_tv_ambilight"
            "media_player.marantz_sr6009"
          ];
          moods = [
            "scene.home_player_film"
            "scene.home_player_mys"
            "scene.home_player_allt_ljust"
            "script.home_player_godnatt"
          ];
          # The TV's own switches and media players are the TV itself, run
          # from the house row and the remote, not things to press here.
          hidden = [
            "switch.android_tv_screen_state"
            "switch.android_tv_ambilight_hue"
            "media_player.android_tv"
            "media_player.android_tv_2"
          ];
        };

        # Films and games started after 19:00 on the TV dim the living room;
        # pause raises the lights and the end restores them.
        evening_lights.enabled = true;
      };
    };

    home-manager = {
      useGlobalPkgs = true;
      useUserPackages = true;
      users.${cfg.kioskUser} = {
        imports = [ inputs.home-player.homeModules.default ];
        home.stateVersion = config.system.stateVersion;
        services.home-player-shell = {
          enable = true;
          # The remote's Power and volume keys go to Home Player, not Plasma.
          configureKde = true;
        };
      };
    };

    # The shell reads the remote through /dev/input.
    users.users.${cfg.kioskUser}.extraGroups = [ "input" ];
  };
}
