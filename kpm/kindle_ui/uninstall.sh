#!/bin/sh
# KPM uninstall hook: removes the scriptlet. Before an upgrade KPM runs it
# with "upgrade", and the scriptlet stays. /mnt/us/kindle_ui (the installer,
# its log and the settings backups) is left for you to delete.
[ "$1" = upgrade ] && exit 0
rm -f "${KUI_TOP:-/mnt/us}/documents/kindle_ui.sh"
