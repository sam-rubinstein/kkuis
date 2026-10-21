#!/bin/sh
# KOReader autostart. Install as /mnt/us/emergency.sh: the jailbreak's
# /etc/upstart/kmc.conf runs that file on every boot (framework_ready).
# Nothing on the system partition is touched; delete the file to undo.
#
# KOReader is started once the Kindle home screen is up. Autostart is skipped:
#   - when a USB cable is plugged in at boot (way out if KOReader misbehaves)
#   - when /mnt/us/koreader/noautostart exists
#   - when it already ran this boot, or KOReader is already running
# Exiting KOReader returns to the Kindle home screen as usual.
#
#   sh /mnt/us/emergency.sh --check   shows what it would do, starts nothing

LOG=/mnt/us/koreader/autostart.log
FLAG=/tmp/koreader_autostart.done   # /tmp is in RAM: cleared on reboot
NO_AUTOSTART=/mnt/us/koreader/noautostart
KPM=/var/local/kmc/bin/kpm
POWER_SUPPLY=${KUI_POWER_SUPPLY:-/sys/class/power_supply}   # tests use a fake one

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }

usb_connected() {
    # The Kindle's power daemon knows best: its battStateInfo says "usb":true/false.
    case "$(lipc-get-prop com.lab126.powerd battStateInfo 2>/dev/null)" in
        *'"usb":true'*|*'"usb": true'*) return 0 ;;
        *'"usb":false'*|*'"usb": false'*) return 1 ;;
    esac
    # Firmware without it: a charger-type power supply that's online. Only
    # charger types count: the Paperwhite 12th gen has max20342_moisture
    # (type USB_WET), a moisture sensor on the port that always reads online.
    for d in "$POWER_SUPPLY"/*; do
        case "$(cat "$d/type" 2>/dev/null)" in
            Mains|USB|USB_DCP|USB_CDP|USB_ACA|USB_C|USB_PD|USB_PD_DRP) ;;
            *) continue ;;
        esac
        [ "$(cat "$d/online" 2>/dev/null)" = 1 ] && return 0
    done
    return 1
}

koreader_running() { pgrep -f 'luajit ./reader.lua' >/dev/null 2>&1; }

launch() {
    if [ -x "$KPM" ]; then
        # Same as the KOReader.sh scriptlet in the library.
        sh -l -c "$KPM launch koreader --asap" </dev/null >/dev/null 2>&1
    else
        sh -l -c 'cd /mnt/us && UNPACK_DIR=/mnt/us sh koreader/koreader.sh --asap' </dev/null >/dev/null 2>&1
    fi
}

case "$1" in
--check)
    echo "noautostart file: $([ -e "$NO_AUTOSTART" ] && echo yes || echo no)"
    echo "USB connected:    $(usb_connected && echo yes || echo no)"
    echo "KOReader running: $(koreader_running && echo yes || echo no)"
    echo "already ran:      $([ -e "$FLAG" ] && echo yes || echo no)"
    echo "launcher:         $([ -x "$KPM" ] && echo "$KPM launch koreader --asap" || echo koreader/koreader.sh --asap)"
    exit 0
    ;;
--bg)
    ;;
*)
    # Called from kmc.conf's pre-start: detach so boot isn't held up.
    setsid /bin/sh "$0" --bg </dev/null >/dev/null 2>&1 &
    exit 0
    ;;
esac

[ -e "$FLAG" ] && exit 0
touch "$FLAG"

if [ -e "$NO_AUTOSTART" ]; then log "skipped: $NO_AUTOSTART exists"; exit 0; fi

# Wait for the home screen, then give it a moment to finish drawing.
lipc-wait-event -s 120 com.lab126.appmgrd appStarted >/dev/null 2>&1 ||
    log "no appStarted event within 120s, starting anyway"
sleep 5

if usb_connected; then log "skipped: USB connected at boot"; exit 0; fi
if koreader_running; then log "skipped: KOReader already running"; exit 0; fi

log "starting KOReader"
launch
log "KOReader exited"
