# Shared by the libmtp stand-ins (mtp-folders, mtp-files, mtp-connect): the
# device's only storage is the folder $FAKE_LIBMTP_DIR. Object IDs are inode
# numbers; objects in the top folder have parent 0, as libmtp reports them.
# Things a real device would get wrong (a second file or folder with the same
# name, deleting a folder that isn't empty, a parent created in the same
# connection) are logged to $FAKE_LIBMTP_LOG so tests can assert none happened.

if [ -z "$FAKE_LIBMTP_DIR" ] || [ ! -d "$FAKE_LIBMTP_DIR" ]; then
    echo 'No Devices have been found'
    exit 1
fi

object_id() { stat -c %i "$1" 2>/dev/null || stat -f %i "$1"; }

parent_id() {
    local parent
    parent=$(dirname "$1")
    if [ "$parent" = "$FAKE_LIBMTP_DIR" ]; then echo 0; else object_id "$parent"; fi
}

anomaly() { echo "$*" >> "${FAKE_LIBMTP_LOG:-/dev/null}"; }
