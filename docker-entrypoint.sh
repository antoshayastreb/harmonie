#!/bin/sh
# Adjust the runtime user to PUID/PGID, then drop privileges.
#
# This is the convention NAS users expect (linuxserver.io popularised it):
# bind-mounted shares are owned by a real account on the host, and the
# container has to create files with that ownership or the share becomes
# unreadable from the NAS side.
set -eu

# Started with `docker run --user` / compose `user:`? Then the daemon already
# picked the account, we have no privileges to change anything, and PUID/PGID
# would be meaningless. Just get out of the way.
if [ "$(id -u)" != "0" ]; then
    if [ -n "${PUID:-}${PGID:-}" ]; then
        echo "harmonie: PUID/PGID ignored — container already runs as $(id -u):$(id -g)" >&2
    fi
    exec "$@"
fi

PUID="${PUID:-10001}"
PGID="${PGID:-10001}"

# -o allows reusing an ID that already exists in the image; on a NAS the
# target IDs (e.g. 100 for OMV's `users` group) often collide with system ones.
if [ "$PGID" != "$(id -g harmonie)" ]; then
    groupmod -o -g "$PGID" harmonie
fi
if [ "$PUID" != "$(id -u harmonie)" ]; then
    usermod -o -u "$PUID" harmonie
fi

# Only the data volume — never the library mount, which is read-only and can
# hold hundreds of thousands of files.
chown -R harmonie:harmonie /data 2>/dev/null || \
    echo "harmonie: could not chown /data; check the host directory's permissions" >&2

# setpriv (util-linux, already in the base image) replaces the usual gosu.
# --init-groups picks up supplementary groups from the account we just fixed.
export HOME=/home/harmonie
exec setpriv --reuid="$PUID" --regid="$PGID" --init-groups --inh-caps=-all -- "$@"
