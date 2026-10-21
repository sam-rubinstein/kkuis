#!/bin/sh
# SSH into a Kindle running KOReader's SSH server (no password), via PuTTY's
# plink. Usage: tools/kssh.sh 'command'
#
# KINDLE_IP and KINDLE_HOSTKEY (the key's SHA256 fingerprint, as plink shows
# it) come from the environment, or from tools/kssh.local (git-ignored):
#   : "${KINDLE_IP:=192.168.1.50}"
#   : "${KINDLE_HOSTKEY:=SHA256:...}"
LOCAL="$(dirname "$0")/kssh.local"
[ -f "$LOCAL" ] && . "$LOCAL"
: "${KINDLE_IP:?set KINDLE_IP, or put it in tools/kssh.local}"
exec plink -ssh -P 22 -l root -pw "" -batch \
    ${KINDLE_HOSTKEY:+-hostkey "$KINDLE_HOSTKEY"} \
    "$KINDLE_IP" "$@"
