#!/system/bin/sh
# Stop Android services for hardware that is absent/unused on the headless F50Pro CPE.
# Installed as /data/adb/service.d/zte-trim-unused.sh (Magisk service.d).
# Corresponding packages are disabled persistently with pm disable-user:
#   com.android.printspooler, com.android.printservice.recommendation,
#   com.android.bluetoothmidiservice, com.android.soundpicker
(
  trap '' HUP
  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 180 ]; do
    sleep 1
    i=$((i + 1))
  done
  sleep 2
  svc bluetooth disable >/dev/null 2>&1 || true
  # NOTE: audioserver and the audio HALs must stay running. Stopping them makes
  # system_server AudioService block on its lock, triggering the system_server
  # watchdog (~110s) and restarting Android framework/netd, which tears down
  # Wi-Fi hotspot and wipes rt_tables. Only unused camera/media/DRM/radio/IR/BT
  # services are stopped here.
  for s in \
    CameraProvider cameraserver \
    vendor.bluetooth-default \
    vendor.broadcastradio-default vendor.ir-default \
    media mediadrm mediaextractor mediametrics media.swcodec media.unisoc.codec2 \
    vendor.drm-clearkey-service vendor.drm-widevine-hal drm
  do
    setprop ctl.stop "$s" 2>/dev/null || true
  done
) >/dev/null 2>&1 &
