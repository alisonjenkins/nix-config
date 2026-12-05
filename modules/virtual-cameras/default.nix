# Virtual cameras: v4l2loopback devices fed from one physical webcam.
#
# source = "pipewire" (default): PipeWire owns the physical camera, and
#   virtual-camera@N feeders copy it into each loopback.
# source = "device": camera-fanout owns the camera (`device`) and writes the
#   loopbacks itself. PipeWire does not own the camera; it sees only the
#   slots with pipewire = true. Design record: ADR 0072.
{ config
, lib
, pkgs
, ...
}:
with lib; let
  cfg = config.modules.virtual-cameras;

  indices = range 1 cfg.count;
  deviceNr = i: cfg.firstVideoNr + i - 1;

  # Per-slot settings with the global fallbacks filled in. A slot with no
  # entry in `slots` gets every fallback.
  slotDefaults = {
    width = null;
    height = null;
    framerate = null;
    exclusiveCaps = null;
    pipewire = null;
    fed = true;
    label = null;
    format = "yuyv";
  };
  rawSlot = i: slotDefaults // (cfg.slots.${toString i} or { });
  slot = i:
    let
      s = rawSlot i;
      pipewire = if s.pipewire != null then s.pipewire else !cfg.hideFromPipewire;
    in
    # An mjpeg slot carries the camera's own frames, so its mode is the input's.
    (if s.format == "mjpeg" then {
      inherit (cfg.input) width height framerate;
    } else {
      width = if s.width != null then s.width else cfg.width;
      height = if s.height != null then s.height else cfg.height;
      framerate = if s.framerate != null then s.framerate else cfg.framerate;
    }) // {
      # WirePlumber probes a device before any writer exists; with
      # exclusive_caps=1 it sees output-only and never makes a source node.
      exclusiveCaps =
        if s.exclusiveCaps != null then s.exclusiveCaps
        else if cfg.source == "device" && pipewire then false
        else cfg.exclusiveCaps;
      inherit pipewire;
      fed = s.fed;
      label = if s.label != null then s.label else "${cfg.labelPrefix}${toString i}";
      inherit (s) format;
    };

  # video_nr, card_label and exclusive_caps are per-device arrays; a single
  # value only applies to device 0, so those have to be spelled out in full.
  # max_buffers is NOT an array -- `modinfo -p v4l2loopback` reports it as a
  # plain (int), and passing a comma list makes the insert fail outright with
  # "`2,2,2,2' invalid for parameter `max_buffers'", so no loopbacks appear.
  commaList = f: concatStringsSep "," (map f indices);
  videoNrs = commaList (i: toString (deviceNr i));
  # One pair of quotes around the whole list, not around each label: modprobe
  # only strips the outermost quoting, so per-label quotes end up inside the
  # value and the card reports itself as `Virtual Camera 1"`.
  cardLabels = ''"${commaList (i: (slot i).label)}"'';
  exclusiveCaps = commaList (i: if (slot i).exclusiveCaps then "1" else "0");
  maxBuffers = toString cfg.maxBuffers;

  gstPlugins = [
    # .out, not the default output: gstreamer's outputs are ordered
    # [ bin out dev debug ], so the bare attribute is the `bin` output, which
    # carries no lib/gstreamer-1.0 at all. Without it libgstcoreelements.so is
    # off the plugin path, decodebin cannot find `typefind`, and the pipeline
    # dies with "could not link pipewiresrc0 to decodebin0".
    pkgs.gst_all_1.gstreamer.out
    pkgs.gst_all_1.gst-plugins-base
    pkgs.gst_all_1.gst-plugins-good # jpegdec for the camera's MJPG stream
    pkgs.pipewire # libgstpipewire.so -> pipewiresrc
  ];

  gstLaunch = "${pkgs.gst_all_1.gstreamer}/bin/gst-launch-1.0";

  # A plain string: an indented string drops the leading space and glues
  # this onto `pipewiresrc`.
  targetProp = optionalString (cfg.target != null)
    " target-object=\"${cfg.target}\"";

  # WirePlumber routes a stream by its media.class, and pipewiresrc does not
  # set one -- so the server has no candidate target and refuses the connect
  # with "stream error: target not found", target-object set or not. Declaring
  # the class is what makes a camera capture resolve at all.
  streamProps = ''stream-properties="props,media.class=Stream/Input/Video"'';

  # One feeder per loopback, pipewire mode only: PipeWire owns the physical
  # camera, this pulls a stream off it and writes raw frames into
  # /dev/video<N>. PipeWire fans the camera node out to every consumer that
  # asks for it, so several feeders plus a native PipeWire client share the
  # one physical device. In device mode camera-fanout does this job instead.
  feeder = pkgs.writeShellScript "virtual-camera-feed" ''
    set -eu
    idx="$1"
    nr=$(( ${toString cfg.firstVideoNr} + idx - 1 ))
    dev="/dev/video$nr"

    if [ ! -e "$dev" ]; then
      echo "virtual-camera: $dev does not exist (is v4l2loopback loaded?)" >&2
      exit 1
    fi

    exec ${gstLaunch} -q \
      pipewiresrc${targetProp} ${streamProps} do-timestamp=true \
      ! decodebin \
      ! videoconvertscale \
      ! videorate \
      ! video/x-raw,format=${cfg.format},width=${toString cfg.width},height=${toString cfg.height},framerate=${toString cfg.framerate}/1 \
      ! v4l2sink device="$dev" sync=false
  '';

  # Pipewire mode: one virtual-camera@N feeder per loopback.
  vcamPipewire = ''
      COUNT=${toString cfg.count}
      FIRST=${toString cfg.firstVideoNr}

      usage() {
        cat <<EOF
      vcam - control the virtual cameras fed from the PipeWire camera node

        vcam start [N...|all]   start feeder(s)   (default: all)
        vcam stop  [N...|all]   stop feeder(s)    (default: all)
        vcam restart [N...|all]
        vcam status             show feeder state and device numbers
        vcam list               list all v4l2 devices

      N is 1..$COUNT, mapping to /dev/video\$((FIRST + N - 1)).
      EOF
      }

      expand() {
        if [ "$#" -eq 0 ] || [ "$1" = "all" ]; then
          seq 1 "$COUNT"
        else
          printf '%s\n' "$@"
        fi
      }

      act() {
        local verb="$1"; shift
        local n
        while read -r n; do
          systemctl --user "$verb" "virtual-camera@$n.service"
          echo "$verb virtual-camera@$n -> /dev/video$((FIRST + n - 1))"
        done < <(expand "$@")
      }

      cmd="''${1-status}"
      [ "$#" -gt 0 ] && shift || true

      case "$cmd" in
        start|stop|restart) act "$cmd" "$@" ;;
        status)
          for n in $(seq 1 "$COUNT"); do
            state=$(systemctl --user is-active "virtual-camera@$n.service" || true)
            printf '%-4s %-22s %s\n' "$n" "/dev/video$((FIRST + n - 1))" "$state"
          done
          ;;
        list) v4l2-ctl --list-devices ;;
        -h|--help|help) usage ;;
        *) usage; exit 1 ;;
      esac
  '';

  # Device mode: one camera-fanout.service owns the camera and every slot.
  fmtMode = s: "${toString s.width}x${toString s.height}@${toString s.framerate}";
  slotLine = i:
    let
      s = slot i;
    in
    "slot ${toString i} -> /dev/video${toString (deviceNr i)} ${optionalString (s.format == "mjpeg") "mjpeg "}${fmtMode s} ${if s.fed then "fed" else "unfed"}";
  slotStatusLines = concatMapStrings (i: "echo ${escapeShellArg (slotLine i)}\n") indices;

  vcamDevice = ''
      usage() {
        cat <<EOF
      vcam - control the virtual cameras fed by camera-fanout

        vcam start [N...]       start camera-fanout (N is ignored)
        vcam stop  [N...]       stop camera-fanout
        vcam restart [N...]
        vcam status             show service state and each slot
        vcam list               list all v4l2 devices
      EOF
      }

      cmd="''${1-status}"
      [ "$#" -gt 0 ] && shift || true

      case "$cmd" in
        start|stop|restart) systemctl --user "$cmd" camera-fanout.service ;;
        status)
          systemctl --user status camera-fanout --no-pager || true
          ${slotStatusLines}
          ;;
        list) v4l2-ctl --list-devices ;;
        -h|--help|help) usage ;;
        *) usage; exit 1 ;;
      esac
  '';

  vcam = pkgs.writeShellApplication {
    name = "vcam";
    runtimeInputs = [ pkgs.systemd pkgs.v4l-utils pkgs.coreutils ];
    text = if cfg.source == "device" then vcamDevice else vcamPipewire;
  };

  fanoutInput = fmtMode cfg.input;
  outputSink = s: if s.format == "mjpeg" then "mjpeg" else fmtMode s;
  fanoutArgs = [ "${pkgs.camera-fanout}/bin/camera-fanout" "--device" cfg.device "--input" fanoutInput ]
    ++ concatMap (i: [ "--output" "/dev/video${toString (deviceNr i)}=${outputSink (slot i)}" ])
      (filter (i: (slot i).fed) indices);

  # Device mode: slots that must not be seen by PipeWire. Each one is matched
  # by its loopback path and disabled the same way the pipewire-mode rule
  # disables every loopback.
  hiddenSlots = filter (i: !(slot i).pipewire) indices;
  hiddenSlotRules = concatMapStrings
    (i: ''
      {
        matches = [
          {
            api.v4l2.path = ${builtins.toJSON "/dev/video${toString (deviceNr i)}"}
          }
        ]
        actions = {
          update-props = {
            device.disabled = true
            node.disabled = true
          }
        }
      }
    '')
    hiddenSlots;

  # Device mode: visible slots get a fixed node.name, so consumers such as
  # OBS can pin one without depending on WirePlumber's generated name.
  visibleSlotRules = concatMapStrings
    (i: ''
      {
        matches = [
          {
            api.v4l2.path = ${builtins.toJSON "/dev/video${toString (deviceNr i)}"}
          }
        ]
        actions = {
          update-props = {
            node.name = ${builtins.toJSON "${cfg.nodeNamePrefix}${toString i}"}
          }
        }
      }
    '')
    (filter (i: (slot i).pipewire) indices);
in
{
  options.modules.virtual-cameras = {
    enable = mkEnableOption ''
      virtual cameras (v4l2loopback) fed from one physical camera.
      In pipewire mode PipeWire owns the real device and native PipeWire
      clients use it directly, while feeders copy it into the loopbacks.
      In device mode camera-fanout owns the real device and writes the
      loopbacks itself
    '';

    count = mkOption {
      type = types.ints.positive;
      default = 4;
      description = "Number of v4l2loopback devices to create.";
    };

    firstVideoNr = mkOption {
      type = types.ints.unsigned;
      default = 10;
      description = ''
        /dev/videoN number of the first loopback. Kept well above the real
        capture devices so hardware numbering never collides.
      '';
    };

    labelPrefix = mkOption {
      type = types.str;
      default = "Virtual Camera ";
      description = "Card label prefix; the device index is appended.";
    };

    nodeNamePrefix = mkOption {
      type = types.str;
      default = "virtual-camera-";
      description = ''
        Device mode: PipeWire node.name prefix for slots with pipewire = true;
        the slot number is appended.
      '';
    };

    width = mkOption {
      type = types.ints.positive;
      default = 1280;
    };

    height = mkOption {
      type = types.ints.positive;
      default = 720;
    };

    framerate = mkOption {
      type = types.ints.positive;
      default = 30;
    };

    format = mkOption {
      type = types.str;
      default = "YUY2";
      description = ''
        Raw pixel format written into the loopback. YUY2 is understood by
        essentially every V4L2 consumer; NV12 halves the bandwidth but is not
        universally accepted.
      '';
    };

    target = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "alsa_input.usb-046d_HD_Pro_Webcam_C920";
      description = ''
        PipeWire node name or serial to capture from (pipewiresrc
        target-object). Null uses the default camera source.
      '';
    };

    exclusiveCaps = mkOption {
      type = types.bool;
      default = true;
      description = ''
        With exclusive_caps=1 a loopback only advertises capture capability
        while a feeder is writing to it, so apps never see a dead camera --
        but they must be started after `vcam start`. Set false to have the
        devices always enumerate (apps then show a black frame when idle).
      '';
    };

    maxBuffers = mkOption {
      type = types.ints.positive;
      default = 2;
      description = ''
        v4l2loopback ring buffers; low = low latency. Applies to every
        loopback -- the module parameter is a scalar, not a per-device array.
      '';
    };

    hideFromPipewire = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Stop WirePlumber's V4L2 monitor from picking the loopbacks back up as
        PipeWire camera sources, which would clutter the picker and invites
        feeding a loopback from itself.
      '';
    };

    source = mkOption {
      type = types.enum [ "pipewire" "device" ];
      default = "pipewire";
      description = ''
        "pipewire": PipeWire owns the physical camera and gst feeders copy it
        into each loopback (`virtual-camera@N`). "device": camera-fanout opens
        `device` itself and writes every loopback.
      '';
    };

    device = mkOption {
      type = types.str;
      default = "/dev/webcam";
      description = "Camera node camera-fanout captures from (device mode).";
    };

    cameraCard = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "OBSBOT Tiny 2 Lite: OBSBOT Tiny";
      description = ''
        The physical camera's V4L2 card name (`v4l2-ctl --info`, "Card type").
        Required in device mode; hidden from PipeWire there.
      '';
    };

    input = mkOption {
      type = types.submodule {
        options = {
          width = mkOption {
            type = types.ints.positive;
            default = 1920;
          };
          height = mkOption {
            type = types.ints.positive;
            default = 1080;
          };
          framerate = mkOption {
            type = types.ints.positive;
            default = 60;
          };
        };
      };
      default = { };
      description = "Capture mode of the physical camera (device mode).";
    };

    slots = mkOption {
      type = types.attrsOf (types.submodule {
        options = {
          width = mkOption {
            type = types.nullOr types.ints.positive;
            default = null;
            description = "Null uses the global width.";
          };
          height = mkOption {
            type = types.nullOr types.ints.positive;
            default = null;
            description = "Null uses the global height.";
          };
          framerate = mkOption {
            type = types.nullOr types.ints.positive;
            default = null;
            description = "Null uses the global framerate.";
          };
          exclusiveCaps = mkOption {
            type = types.nullOr types.bool;
            default = null;
            description = "Null uses the global exclusiveCaps, except a device-mode slot with pipewire = true, which gets false.";
          };
          pipewire = mkOption {
            type = types.nullOr types.bool;
            default = null;
            description = "Whether PipeWire sees this slot. Null means !hideFromPipewire.";
          };
          fed = mkOption {
            type = types.bool;
            default = true;
            description = "Device mode: whether camera-fanout writes this slot.";
          };
          format = mkOption {
            type = types.enum [ "yuyv" "mjpeg" ];
            default = "yuyv";
            description = ''
              Device mode: "yuyv" gets decoded frames at the slot's mode.
              "mjpeg" gets the camera's JPEGs undecoded, at the input mode;
              width, height and framerate must stay unset.
            '';
          };
          label = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "Webcam - Zoom";
            description = ''
              Card name apps show for this slot; PipeWire appends " (V4L2)".
              Null uses labelPrefix and the slot number. A changed label
              shows only after v4l2loopback is reloaded (a reboot).
            '';
          };
        };
      });
      default = { };
      example = { "5" = { framerate = 60; pipewire = true; }; };
      description = "Per-slot overrides, keyed by slot number 1..count.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = all
          (k: builtins.match "[0-9]+" k != null && toInt k >= 1 && toInt k <= cfg.count)
          (attrNames cfg.slots);
        message = "modules.virtual-cameras.slots keys must be slot numbers 1..${toString cfg.count}.";
      }
      {
        assertion = cfg.source != "device" || cfg.cameraCard != null;
        message = "modules.virtual-cameras.cameraCard must be set when source = \"device\".";
      }
      {
        assertion = cfg.source != "device"
          || all (i: !((slot i).pipewire && (slot i).exclusiveCaps)) indices;
        message = "modules.virtual-cameras: a device-mode slot with pipewire = true needs exclusiveCaps = false, or WirePlumber never creates its node.";
      }
      {
        assertion = all
          (i: let s = rawSlot i; in s.format != "mjpeg"
            || (cfg.source == "device" && s.width == null && s.height == null && s.framerate == null))
          indices;
        message = "modules.virtual-cameras: an mjpeg slot needs source = \"device\" and no width, height or framerate; it runs at the input mode.";
      }
      {
        # card_label is a comma list, and v4l2loopback keeps 31 bytes of each.
        assertion = all
          (i: let l = (slot i).label; in l != "" && builtins.match ".*[,\"].*" l == null && builtins.stringLength l <= 31)
          indices;
        message = "modules.virtual-cameras: each slot label must be 1-31 bytes with no comma or double quote.";
      }
    ];

    boot.extraModulePackages = [ config.boot.kernelPackages.v4l2loopback ];
    boot.kernelModules = [ "v4l2loopback" ];

    boot.extraModprobeConfig = ''
      options v4l2loopback devices=${toString cfg.count} video_nr=${videoNrs} card_label=${cardLabels} exclusive_caps=${exclusiveCaps} max_buffers=${maxBuffers}
    '';

    environment.systemPackages = [ vcam pkgs.v4l-utils ];

    # Pipewire mode: hide every loopback by driver. Device mode: hide the
    # physical camera by card name, and only the slots that ask for it.
    services.pipewire.wireplumber.configPackages =
      if cfg.source == "device" then [
        (pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/55-camera-fanout.conf" ''
          monitor.v4l2.rules = [
            {
              matches = [
                {
                  api.v4l2.cap.card = ${builtins.toJSON cfg.cameraCard}
                }
              ]
              actions = {
                update-props = {
                  device.disabled = true
                  node.disabled = true
                }
              }
            }
          ${hiddenSlotRules}${visibleSlotRules}]
        '')
      ] else mkIf cfg.hideFromPipewire [
        (pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/55-hide-v4l2loopback.conf" ''
          monitor.v4l2.rules = [
            {
              matches = [
                {
                  api.v4l2.cap.driver = "v4l2 loopback"
                }
              ]
              actions = {
                update-props = {
                  device.disabled = true
                  node.disabled = true
                }
              }
            }
          ]
        '')
      ];

    systemd.user.services.camera-fanout = mkIf (cfg.source == "device") {
      description = "Fan the webcam out to v4l2loopback slots";
      after = [ "pipewire.service" ];
      partOf = [ "graphical-session.target" ];
      unitConfig.StartLimitIntervalSec = 0;
      wantedBy = [ "graphical-session.target" ];
      serviceConfig = {
        Type = "notify";
        NotifyAccess = "main";
        ExecStart = escapeShellArgs fanoutArgs;
        WatchdogSec = 5;
        Restart = "always";
        RestartSec = 2;
      };
    };

    systemd.user.services."virtual-camera@" = mkIf (cfg.source == "pipewire") {
      description = "Feed PipeWire camera into virtual camera %i";
      after = [ "pipewire.service" "wireplumber.service" ];
      wants = [ "pipewire.service" "wireplumber.service" ];
      # Deliberately not wantedBy anything: feeders are started on demand with
      # `vcam start`, so the camera LED stays off while nothing needs it.
      environment = {
        GST_PLUGIN_SYSTEM_PATH_1_0 = makeSearchPath "lib/gstreamer-1.0" gstPlugins;
      };
      serviceConfig = {
        Type = "exec";
        ExecStart = "${feeder} %i";
        Restart = "on-failure";
        RestartSec = 2;
      };
    };
  };
}
