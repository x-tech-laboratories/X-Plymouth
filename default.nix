{ config, lib, pkgs, ... }:
let
    cfg = config.x-plymouth;

    # Sets one backlight, named by its /sys/class/backlight entry, to a share of its maximum. It uses
    # only shell builtins so it runs in the initrd as it is.
    setBrightness = pkgs.writeShellScript "x-plymouth-brightness" ''
        read -r max < "/sys/class/backlight/$1/max_brightness"
        echo $(( max * $2 / 100 )) > "/sys/class/backlight/$1/brightness"
    '';

    # Each backlight starts its own instance as udev adds it, since the graphics driver can load late.
    backlightRule = ''
        ACTION=="add", SUBSYSTEM=="backlight", TAG+="systemd", ENV{SYSTEMD_WANTS}+="x-plymouth-brightness@%k.service"
    '';

    setUnit = {
        unitConfig.DefaultDependencies = false;
        serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${setBrightness} %i ${toString cfg.brightness}";
        };
    };
in
{
    options.x-plymouth = {
        enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = ''
                Whether to show the splash. On by default, so importing the module is enough; a
                configuration shared between machines imports it everywhere and turns it off where
                it should not show.
            '';
        };

        variant = lib.mkOption {
            type = lib.types.enum [ "light" "dark" "classic" "custom" ];
            default = "light";
            description = ''
                Colour scheme of the splash. "light" and "dark" use X-Login's Halon schemes;
                "classic" is the original black and white theme; "custom" uses the colors
                option. Plymouth runs before any desktop session, so the scheme cannot follow
                the system's and is fixed here.
            '';
        };

        colors = lib.mkOption {
            type = lib.types.nullOr (lib.types.attrsOf (lib.types.strMatching "[0-9a-fA-F]{6}"));
            default = null;
            description = ''
                Custom palette; required when variant = "custom", ignored otherwise. All nine
                fields must be set to 6-digit hex colours without "#":
                SURFACE_ROOT, SURFACE_DEFAULT, BORDER_DEFAULT, BORDER_CONTROL, ACCENT,
                TEXT_HEADING, TEXT_SECONDARY, TEXT_TERTIARY, STATUS_WARNING.
            '';
            example = {
                SURFACE_ROOT    = "0d1117";
                SURFACE_DEFAULT = "161b22";
                BORDER_DEFAULT  = "30363d";
                BORDER_CONTROL  = "8b949e";
                ACCENT          = "58a6ff";
                TEXT_HEADING    = "f0f6fc";
                TEXT_SECONDARY  = "c9d1d9";
                TEXT_TERTIARY   = "8b949e";
                STATUS_WARNING  = "d29922";
            };
        };

        logo = lib.mkOption {
            type = lib.types.path;
            default = ./src/nixos-logo.svg;
            description = ''
                Logo shown in the middle of the splash, as an SVG or any image ImageMagick reads.
                Its shape is given a pulsing glow.
            '';
        };

        logoRecolor = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = ''
                Paint the logo in the scheme's text colour, which suits a single-colour logo.
                Set to false to keep a multi-colour logo's own colours.
            '';
        };

        logoWidth = lib.mkOption {
            type = lib.types.ints.positive;
            default = 614;
            description = "Width of the logo on screen in pixels, glow excluded.";
        };

        glowColor = lib.mkOption {
            type = lib.types.nullOr (lib.types.strMatching "#?[0-9a-fA-F]{6}");
            default = null;
            example = "#60a5fa";
            description = "Colour of the pulsing glow. Null uses the scheme's accent colour.";
        };

        statusLines = lib.mkOption {
            type = lib.types.ints.unsigned;
            default = 5;
            description = ''
                How many boot statuses to list under the progress bar, newest first. systemd
                reports the name of each unit it starts; 0 hides the list.
            '';
        };

        brightness = lib.mkOption {
            type = lib.types.nullOr (lib.types.ints.between 1 100);
            default = 100;
            example = 60;
            description = ''
                Screen backlight, as a percentage of its maximum, while the boot splash shows,
                from the initrd's password prompt until the splash quits. The brightness
                systemd-backlight saved is put back once it does. Null leaves the backlight alone.
            '';
        };
    };

    config = lib.mkIf cfg.enable (lib.mkMerge [
        {
            boot.plymouth = {
                enable = true;
                themePackages = [ (pkgs.callPackage ./x-plymouth.nix { inherit (cfg) variant colors logo logoRecolor logoWidth glowColor statusLines; }) ];
                theme = "x-plymouth";
            };
        }

        (lib.mkIf (cfg.brightness != null) {
            boot.initrd.services.udev.rules = backlightRule;
            boot.initrd.systemd.storePaths = [ setBrightness ];
            boot.initrd.systemd.services."x-plymouth-brightness@" = setUnit;

            # After switching root, systemd-backlight restores the saved brightness, so the splash is
            # brightened again straight after and the saved level loaded once more when it quits.
            # Stopping before systemd-backlight at shutdown means the level it saves is the user's.
            services.udev.extraRules = backlightRule;
            systemd.services."x-plymouth-brightness@" = lib.recursiveUpdate setUnit {
                unitConfig = {
                    ConditionPathExists = "/run/plymouth/pid";
                    After = [ "systemd-backlight@backlight:%i.service" ];
                    Before = [ "plymouth-quit.service" "shutdown.target" ];
                    Conflicts = [ "plymouth-quit.service" "shutdown.target" ];
                };
                serviceConfig.ExecStop = "-${config.systemd.package}/lib/systemd/systemd-backlight load backlight:%i";
                restartIfChanged = false;
            };
        })
    ]);
}
