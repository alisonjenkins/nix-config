{
  lib,
  osConfig,
  pkgs,
  ...
}: let
  virtualCameraNode = "obs-virtual-camera";
  # How soon the OBS bridge notices OBS starting its virtual camera.
  obsPollSeconds = 2;
  # The first v4l2loopback device, numbered by modules.virtual-cameras.
  loopbackDevice = "/dev/video${toString osConfig.modules.virtual-cameras.firstVideoNr}";

  # gstreamer's core elements (capsfilter, queue) live in `out`, not the default `bin`.
  # No gst-plugins-bad: its VA-API JPEG decoder hangs the RX 9070's JPEG engine and resets the GPU.
  pluginPath = lib.makeSearchPath "lib/gstreamer-1.0" [
    pkgs.gst_all_1.gstreamer.out
    pkgs.gst_all_1.gst-plugins-base
    pkgs.gst_all_1.gst-plugins-good
    pkgs.pipewire
  ];

  # OBS writes 1080p60 (~250 MB/s) and the call consumer needs far less, so drop frames and
  # shrink before converting. The leaky queue keeps v4l2src draining when the consumer stalls,
  # and the sink follows the consumer's clock: as its own driver it stopped cycling and froze.
  # exclusive_caps hides the capture side until OBS writes, and v4l2src fails on an
  # output-only device; waiting here beats systemd restarting it thousands of times a day.
  obsVirtual = pkgs.writeShellApplication {
    name = "obs-virtual-camera";
    runtimeInputs = [pkgs.gst_all_1.gstreamer];
    text = ''
      has_capture() {
        local info
        info=$(${pkgs.v4l-utils}/bin/v4l2-ctl -d ${loopbackDevice} --info) || return 1
        [[ ''${info#*Device Caps} == *"Video Capture"* ]]
      }
      until has_capture; do
        sleep ${toString obsPollSeconds}
      done
      exec gst-launch-1.0 v4l2src device=${loopbackDevice} ! videorate drop-only=true ! video/x-raw,framerate=30/1 ! videoscale ! videoconvert ! video/x-raw,format=YUY2,width=1280,height=720 ! queue leaky=downstream max-size-buffers=2 ! pipewiresink mode=provide stream-properties="props,media.class=Video/Source,media.role=Camera,node.name=${virtualCameraNode},node.description=OBS-Virtual-Camera"
    '';
  };
in {
  # The webcam itself reaches PipeWire through camera-fanout's visible slots.
  # Slot 1 (OBS's output) stays hidden there, so this bridge republishes it.
  systemd.user.services.obs-virtual-camera = {
    Unit = {
      Description = "Publish OBS's virtual camera as a PipeWire video source";
      After = ["pipewire.service" "wireplumber.service"];
      PartOf = ["graphical-session.target"];
    };

    Service = {
      Type = "simple";
      ExecStart = lib.getExe obsVirtual;
      Environment = ["GST_PLUGIN_SYSTEM_PATH_1_0=${pluginPath}"];
      Restart = "always";
      RestartSec = 10;
    };

    Install = {
      WantedBy = ["graphical-session.target"];
    };
  };
}
