#!/usr/bin/env bash
# The caller puts one timeout around the attempts and their backoff.
# Restart the whole command so a retry never appends to a partial tar stream.
set -eu
for delay in 2 4 8; do
    if "$@"; then
        exit 0
    else
        status=$?
    fi
    # Do not retry timeouts, invocation failures or cancellation.
    case "$status" in
        124|125|126|127|130|137|143) exit "$status" ;;
    esac
    echo "Download failed ($status), retrying in ${delay}s" >&2
    sleep "$delay"
done
exec "$@"
