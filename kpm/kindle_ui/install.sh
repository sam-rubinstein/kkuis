#!/bin/sh
# KPM install hook: puts the kindle_ui scriptlet in the Kindle's library.
# KPM runs it with sh by its full path.
cp "$(dirname "$0")/kindle_ui.sh" "${KUI_TOP:-/mnt/us}/documents/kindle_ui.sh"
