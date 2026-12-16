#!/bin/bash

set -eu
export LC_ALL=C

readonly label=local.grant-admin
readonly service="system/$label"
readonly daemon_plist="/Library/LaunchDaemons/$label.plist"
readonly helper_dir=/Library/PrivilegedHelperTools
readonly helper_path="$helper_dir/$label"

fail() {
    printf '%s: %s\n' "$label" "$*" >&2
    /usr/bin/logger -t "$label" "$label: $*" || true
    exit 1
}

local_account_uuid() {
    local account=$1 record uuid
    [[ "$account" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] || return 1
    record=$(/usr/bin/dscl . -read "/Users/$account" UniqueID GeneratedUID) || return 1
    uuid=$(/usr/bin/awk '
        $1 == "UniqueID:" { uid = $2 }
        $1 == "GeneratedUID:" { uuid = $2 }
        END { if (uid ~ /^[0-9]+$/ && uid >= 501) print uuid }
    ' <<< "$record")
    [[ "$uuid" =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]] || return 1
    printf '%s\n' "$uuid"
}

check_admin() {
    local account=$1 expected_uuid=$2 actual_uuid membership
    actual_uuid=$(local_account_uuid "$account") || fail "Cannot resolve local account '$account'."
    [[ "$actual_uuid" == "$expected_uuid" ]] || fail "The identity of '$account' changed since installation."

    membership=$(/usr/bin/dsmemberutil checkmembership -x "$expected_uuid" -G admin) ||
        fail "Could not check admin membership for '$account'."
    case "$membership" in
        'user is a member of the group') return 0 ;;
        'user is not a member of the group') ;;
        *) fail "Unexpected result when checking admin membership for '$account'." ;;
    esac

    /usr/sbin/dseditgroup -o edit -n . -a "$account" -t user admin ||
        fail "Could not add '$account' to the local admin group."
    /usr/bin/logger -t "$label" "Granted local admin to '$account'." || true
}

install_daemon() (
    local account=$1 uuid configured_account configured_uuid='' stage
    if [[ -f "$daemon_plist" ]]; then
        configured_account=$(/usr/bin/plutil -extract ProgramArguments.2 raw "$daemon_plist") ||
            fail "Could not read the installed account from $daemon_plist."
        configured_uuid=$(/usr/bin/plutil -extract ProgramArguments.3 raw "$daemon_plist") ||
            fail "Could not read the installed account identity from $daemon_plist."
        [[ -n "$configured_account" && -n "$configured_uuid" ]] || fail 'The saved account is incomplete.'
        [[ -z "$account" || "$account" == "$configured_account" ]] ||
            fail "The daemon is already configured for '$configured_account'."
        account=$configured_account
    elif [[ -z "$account" ]]; then
        account=$(/usr/bin/stat -f '%Su' /dev/console) || fail 'Could not identify the console user.'
        case "$account" in
            ''|root|loginwindow) fail 'No eligible console user. Specify a local short username.' ;;
        esac
    fi

    uuid=$(local_account_uuid "$account") || fail "'$account' is not an eligible local user."
    [[ -z "$configured_uuid" || "$uuid" == "$configured_uuid" ]] ||
        fail "The identity of '$account' changed since installation."

    if [[ ! -e "$helper_dir" && ! -L "$helper_dir" ]]; then
        /usr/bin/install -d -o root -g wheel -m 0755 "$helper_dir"
    fi
    [[ -d "$helper_dir" && ! -L "$helper_dir" &&
        $(/usr/bin/stat -f '%u:%g:%Lp' "$helper_dir") == '0:0:755' ]] ||
        fail "Expected a root-owned helper directory with mode 0755 at $helper_dir."

    stage=$(/usr/bin/mktemp -d "/Library/LaunchDaemons/.$label.XXXXXX")
    trap '/bin/rm -rf -- "$stage"' EXIT
    /usr/bin/install -o root -g wheel -m 0755 "${BASH_SOURCE[0]}" "$stage/helper"
    /bin/mv -fh "$stage/helper" "$helper_path"

    if [[ -z "$configured_uuid" ]]; then
        /bin/cat > "$stage/daemon.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>UserName</key>
    <string>root</string>
    <key>ProgramArguments</key>
    <array>
        <string>$helper_path</string>
        <string>--check</string>
        <string>$account</string>
        <string>$uuid</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>StartInterval</key>
    <integer>300</integer>
</dict>
</plist>
PLIST
        /usr/bin/plutil -lint -s "$stage/daemon.plist"
        /usr/sbin/chown root:wheel "$stage/daemon.plist"
        /bin/chmod 0644 "$stage/daemon.plist"
        # Publish atomically without replacing another install's selected account.
        /bin/ln "$stage/daemon.plist" "$daemon_plist" || fail 'Could not publish the daemon plist. Retry installation.'
    fi

    if ! /bin/launchctl print "$service" >/dev/null 2>&1; then
        /bin/launchctl bootstrap system "$daemon_plist" || fail "Could not load $service. Retry installation to load the saved configuration."
    fi
    printf 'Installed %s for %s.\n' "$service" "$account"
)

case "${1-}" in
    -h|--help)
        printf 'Usage: sudo /bin/bash %s [short-username]\n' "$0"
        exit 0
        ;;
esac

(( EUID == 0 )) || fail 'Run the installer as root.'

if [[ "${1-}" == '--check' ]]; then
    [[ $# -eq 3 ]] || fail 'The daemon requires a username and account UUID.'
    check_admin "$2" "$3"
else
    [[ $# -le 1 && "${1-}" != -* ]] || fail 'Pass at most one local short username. See --help.'
    install_daemon "${1-}"
fi
