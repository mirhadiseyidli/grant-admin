#!/bin/bash

set -eu
export LC_ALL=C

fail() {
    printf 'grantadmin-once: %s\n' "$*" >&2
    exit 1
}

case "${1-}" in
    -h|--help)
        printf 'Usage: sudo /bin/bash %s [short-username]\n' "$0"
        exit 0
        ;;
esac

[[ $# -le 1 ]] || fail 'Pass at most one local short username. See --help.'
(( EUID == 0 )) || fail 'Run this script as root.'

account=${1-}
if [[ -z "$account" ]]; then
    account=$(/usr/bin/stat -f '%Su' /dev/console) || fail 'Could not identify the console user.'
    case "$account" in
        ''|root|loginwindow) fail 'No eligible console user. Specify a local short username.' ;;
    esac
fi

[[ "$account" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] || fail 'Specify a valid local short username.'
record=$(/usr/bin/dscl . -read "/Users/$account" UniqueID GeneratedUID) || fail "Cannot resolve local account '$account'."
uuid=$(/usr/bin/awk '
    $1 == "UniqueID:" { uid = $2 }
    $1 == "GeneratedUID:" { uuid = $2 }
    END { if (uid ~ /^[0-9]+$/ && uid >= 501) print uuid }
' <<< "$record")
[[ "$uuid" =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]] || fail "'$account' is not an eligible local user."

membership=$(/usr/bin/dsmemberutil checkmembership -x "$uuid" -G admin) ||
    fail "Could not check admin membership for '$account'."
case "$membership" in
    'user is a member of the group')
        printf '%s is already a local administrator.\n' "$account"
        exit 0
        ;;
    'user is not a member of the group') ;;
    *) fail "Unexpected result when checking admin membership for '$account'." ;;
esac

/usr/sbin/dseditgroup -o edit -n . -a "$account" -t user admin ||
    fail "Could not add '$account' to the local admin group."
printf 'Granted local admin to %s.\n' "$account"
