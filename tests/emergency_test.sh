#!/usr/bin/env bash
# kindle/autostart/emergency.sh --check: whether a USB cable counts as
# plugged in at boot (autostart is skipped then), against a fake
# /sys/class/power_supply and a fake lipc-get-prop for the Kindle's power
# daemon.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

SCRIPT="$PROJECT/kindle/autostart/emergency.sh"

# A fresh fake power_supply folder and a bin folder for the fake commands.
setup() {
    WORK=$(mktemp -d "${TMPDIR:-/tmp}/kui_emergency.XXXXXX")
    mkdir -p "$WORK/power_supply" "$WORK/bin"
    # KOReader isn't running.
    printf '#!/bin/sh\nexit 1\n' > "$WORK/bin/pgrep"
    chmod +x "$WORK/bin/pgrep"
}
teardown() { rm -rf "$WORK"; }

# supply NAME TYPE ONLINE: one power_supply entry.
supply() {
    mkdir -p "$WORK/power_supply/$1"
    echo "$2" > "$WORK/power_supply/$1/type"
    echo "$3" > "$WORK/power_supply/$1/online"
}

# powerd JSON: what lipc-get-prop com.lab126.powerd battStateInfo prints.
powerd() {
    printf '#!/bin/sh\necho %s\n' "'$1'" > "$WORK/bin/lipc-get-prop"
    chmod +x "$WORK/bin/lipc-get-prop"
}

# What a Paperwhite 12th gen (KindlePaperWhite6) shows with no cable: its
# USB port's moisture sensor always reads online.
pw6_unplugged() {
    supply Wireless Wireless 0
    supply bd71827_ac Mains 0
    supply bd71827_bat Battery 1
    supply max20342_moisture USB_WET 1
}

check() {
    OUT=$(PATH="$WORK/bin:$PATH" KUI_POWER_SUPPLY="$WORK/power_supply" sh "$SCRIPT" --check 2>&1)
    STATUS=$?
}

test_pw6_without_a_cable_is_not_usb() {
    pw6_unplugged
    powerd '{"battInfo":[{"type":"PRIMARY","cap":99,"charging":false}],"state":"STANDALONE","aggr_batt":99,"usb":false}'
    check
    assert_status 0 &&
    assert_output 'USB connected:    no'
}

test_power_daemon_reporting_usb_counts() {
    pw6_unplugged
    powerd '{"battInfo":[{"type":"PRIMARY","cap":99,"charging":true}],"state":"USB","aggr_batt":99,"usb":true}'
    check
    assert_output 'USB connected:    yes'
}

test_without_the_power_daemon_an_online_charger_counts() {
    supply bd71827_bat Battery 1
    supply bd71827_ac Mains 1
    check
    assert_output 'USB connected:    yes'
}

test_without_the_power_daemon_a_moisture_sensor_does_not_count() {
    supply bd71827_bat Battery 1
    supply max20342_moisture USB_WET 1
    supply Wireless Wireless 0
    check
    assert_output 'USB connected:    no'
}

run_tests
