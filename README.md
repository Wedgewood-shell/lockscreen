# Wedgewood Access

A graphical login and lock screen for the Wedgewood Niri fork (`~/Projects/niri`). The two share a Qt Quick UI, but run separately: greetd authenticates and launches `/usr/bin/niri-session`, and the locker uses PAM to authenticate the session owner before releasing Niri's Wayland session lock. No compositor patch is needed.

## Preview

```sh
quickshell --path ./shell.qml
```

Switch between **Login** and **Lock** and use `demo` as the preview password. Never enter your real password in preview mode. The preview doesn't access greetd, PAM, or the session lock protocol.

## Install on Arch Linux

Install `quickshell` (tested with 0.3.2), `qt6-wayland`, `qt6-svg`, `greetd`, and `cage`. Install the fork's `niri` and `niri-session` in `/usr/bin`. Keep a working text-console login before changing display managers.

From a trusted checkout, run `sudo make install`. This installs the QML under `/usr/local/share/wedgewood-access`, the launchers under `/usr/local/bin`, and `/etc/pam.d/wedgewood-access`. It does **not** apply greetd settings, enable any service, or modify Niri. To inspect the install without touching the system: `make install DESTDIR="$(mktemp -d)"`.

### Real lock

1. Save your work before the first live test. From your Niri session, run `/usr/local/bin/wedgewood-lock`.
2. Select **Unlock** to start the PAM conversation and then enter your normal password. The locker uses Arch's `system-auth` stack, not any custom modules configured only for another locker.
3. To make this the lock shortcut, use [`packaging/niri/lock-bind.kdl`](packaging/niri/lock-bind.kdl) in your existing Niri `binds` block. In the Wedgewood dotfiles checkout, replace the existing binding in `niri/keybinds/session-system.kdl`.

This release locks on demand; it does not replace an existing idle, suspend, or `loginctl` lock handler. If the locker dies after Niri confirms the lock, Niri stays locked. From a separate TTY logged in as the same user, relaunch the locker with the **original** session's `WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`, and `NIRI_SOCKET`. The fork supports replacing a dead locker. Keep your existing locker configured until you've verified the new one.

### Real login

1. Inspect [`packaging/greetd/config.toml`](packaging/greetd/config.toml). Confirm the greeter user matches your greetd package (`getent passwd greeter`), and choose the VT. The greeter must not run as root or as your desktop user.
2. Back up `/etc/greetd/config.toml`, then install the sample there or merge the `default_session` settings. Keep greetd's distribution-provided PAM configuration. The launcher starts Cage to host the greeter; that session exits at handoff so greetd can start Niri.
3. From an available text console, switch boot services to `greetd.service` using your distribution's instructions. Don't start it alongside your existing display manager on the same seat. The first login should be tested from a spare machine or VM. To roll back, switch back to the previous service and restore the config backup from a text console.

Enter your Linux username; the greeter then displays the authentication prompts supplied by greetd. There is no desktop chooser: it always starts Niri. The `wedgewood-session` launcher sends startup output to the journal (`journalctl -t wedgewood-niri`) rather than the login VT. Greetd still switches VT modes during handoff, so a brief blank frame may remain.

To remember the last signed-in account, optionally append this to `/etc/pam.d/greetd` **after** the normal session stack:

```pam
session optional pam_exec.so quiet type=open_session seteuid /usr/local/bin/wedgewood-remember-user
```

This records only the authenticated username in `/var/lib/wedgewood-access/last-user`. Starting authentication automatically does not bypass PAM; it lets the password prompt or a configured face-authentication module run immediately. Use **Use another account** at the prompt to sign in as someone else.

## Verification

```sh
make test
NIRI_TEST_BIN="$HOME/Projects/niri/target/release/niri" make test-nested
```

The nested tests require `python`, `xorg-server-xvfb`, `xorg-xauth`, and `xdotool`. They use a separate Xvfb display and runtime directory, a temporary PAM fixture, and a greetd protocol fixture. They do not touch your real credentials or start a system service. A real boot/VT handoff should still be verified on the target system.
