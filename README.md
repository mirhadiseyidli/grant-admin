# Grant local admin on macOS

Run the commands from this repository on the target Mac. Both scripts require root. By default, they target the local user signed in at the Mac. Pass a short username to select the account explicitly, especially when running remotely or with nobody signed in.

## Grant admin once

Use `grantadmin-once.sh` for a one-time grant. It reports whether it granted admin access or the user already had it.

```sh
sudo /bin/bash ./grantadmin-once.sh
```

For a specific account, run `sudo /bin/bash ./grantadmin-once.sh short-username`.

## Install the five-minute check

Use `grantadmin.sh` to install the `local.grant-admin` LaunchDaemon.

```sh
sudo /bin/bash ./grantadmin.sh
```

For a specific account, run `sudo /bin/bash ./grantadmin.sh short-username`.

The daemon runs as root at first load and every five minutes while the Mac is awake. Each run checks the saved account and grants local admin if needed. Checks due while the Mac is asleep are skipped. Reinstalling keeps the same account and verifies its identity.

Users can usually continue in the current session after a grant. If an app still sees the old permissions, quit and reopen it. If the issue persists, sign out and back in.

## Verify the daemon

```sh
launchctl print system/local.grant-admin
```

Look for `last exit code = 0` and `run interval = 300 seconds`. The job can show `state = not running` between checks. To verify the schedule, check that `runs` increases after five minutes with the Mac awake. To trigger a check immediately, run `sudo launchctl kickstart system/local.grant-admin`.

Check the actual admin membership for the saved account.

```sh
grant_admin_user=$(plutil -extract ProgramArguments.2 raw /Library/LaunchDaemons/local.grant-admin.plist)
dsmemberutil checkmembership -U "$grant_admin_user" -G admin
```

The expected result is `user is a member of the group`.

## Stop or remove the daemon

Unload it to stop checks until the next reboot.

```sh
sudo launchctl bootout system/local.grant-admin
```

After unloading, remove these two files to uninstall the daemon and stop it from loading at boot.

```sh
sudo rm /Library/LaunchDaemons/local.grant-admin.plist /Library/PrivilegedHelperTools/local.grant-admin
```

To also reverse a grant, remove the target user's admin membership separately after unloading the daemon.
