# Wedgewood Access

A graphical login and lock screen for the [Wedgewood Niri fork](https://github.com/Wedgewood-shell/desktop) (`~/Projects/niri`). The two share a Qt Quick UI, but run separately: greetd authenticates and launches `/usr/bin/niri-session`, and the locker uses PAM to authenticate the session owner before releasing Niri's Wayland session lock. The basic login and lock paths use the fork's existing Wayland support; the optional flicker-free handoff uses its native scanout patch. An optional single-user [boot lock](#boot-lock-single-user) replaces the greeter with a session that starts already locked, so a live wallpaper keeps rendering from the login screen into the desktop.

## Preview

```sh
quickshell --path ./shell.qml
```

Switch between **Login** and **Lock** and use `demo` as the preview password. Never enter your real password in preview mode. The preview doesn't access greetd, PAM, or the session lock protocol.

## Install on Arch Linux

Install `quickshell` (tested with 0.3.2), `qt6-wayland`, `qt6-svg`, and `greetd`. Install the Wedgewood fork's `niri` and `niri-session` in `/usr/bin`. The greeter and locker target this fork only. Keep a working text-console login before changing display managers.

From a trusted checkout, run `sudo make install`. This installs the QML under `/usr/local/share/wedgewood-access`, the launchers under `/usr/local/bin`, and `/etc/pam.d/wedgewood-access` (an existing, machine-specific stack is kept). It does **not** apply greetd settings, enable any service, or modify Niri. To inspect the install without touching the system: `make install DESTDIR="$(mktemp -d)"`.

### Real lock

1. Save your work before the first live test. From your Niri session, run `/usr/local/bin/wedgewood-lock`.
2. Select **Unlock** to start the PAM conversation and then enter your normal password. The locker uses Arch's `system-auth` stack, not any custom modules configured only for another locker.
3. To make this the lock shortcut, use [`packaging/niri/lock-bind.kdl`](packaging/niri/lock-bind.kdl) in your existing Niri `binds` block. In the Wedgewood dotfiles checkout, replace the existing binding in `niri/keybinds/session-system.kdl`.

This release locks on demand; it does not replace an existing idle, suspend, or `loginctl` lock handler. If the locker dies after Niri confirms the lock, Niri stays locked. From a separate TTY logged in as the same user, relaunch the locker with the **original** session's `WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`, and `NIRI_SOCKET`. The fork supports replacing a dead locker. Keep your existing locker configured until you've verified the new one.

### Lock with the Wedgewood shell

The session lock and its PAM conversation live in [`auth/LockSession.qml`](auth/LockSession.qml), which has no UI; the standalone locker ([`auth/Locker.qml`](auth/Locker.qml)) puts `AccessView` on it. The Wedgewood shell (`~/Projects/dotfiles/quickshell`, `lock/ShellLock.qml`) imports the installed copy and holds the lock itself, so that its dynamic island morphs into the unlock dialog and back.

`wedgewood-lock` asks the shell first, through Quickshell IPC (`quickshell ipc call wedgewoodLock lock REASON BOOT_ACK`, answered with `TOKEN STATE`). If the shell doesn't answer, it runs the standalone locker. While the shell holds the lock, `wedgewood-lock` stays running as a watchdog and checks the shell every second:

- **The shell restarts while locked** (for example, `quickshell kill`): Niri stays locked, and `wedgewood-lock` hands the lock to the new instance, which recognises itself by a new token.
- **No shell answers for 4 seconds:** the standalone locker takes the lock over.
- **The shell has unlocked:** the watchdog exits.

At startup (`--startup`), it waits up to 5 seconds for the shell. Set `WEDGEWOOD_SHELL_LOCK=0` to always use the standalone locker, or `WEDGEWOOD_SHELL_PATH` to reach a shell started with `--path`.

The standalone locker fades itself in and out, so it also works with Niri's `skip-lock-surface-fade` (which the shell uses).

### Real login

1. Inspect [`packaging/greetd/config.toml`](packaging/greetd/config.toml). Confirm the greeter user matches your greetd package (`getent passwd greeter`), and choose the VT. The greeter must not run as root or as your desktop user.
2. Back up `/etc/greetd/config.toml`, then install the sample there or merge the `default_session` settings. Keep greetd's distribution-provided PAM stack for the greeter account. If you customize human login with Howdy or other modules, keep a separate stock `/etc/pam.d/greetd-greeter`. The launcher starts a dedicated Niri instance with the bundled [`greeter.kdl`](packaging/niri/greeter.kdl); it exits before greetd starts the user's Niri session with their usual configuration.
3. From an available text console, switch boot services to `greetd.service` using your distribution's instructions. Don't start it alongside your existing display manager on the same seat. The first login should be tested from a spare machine or VM. To roll back, switch back to the previous service and restore the config backup from a text console.

Enter your Linux username; the greeter then displays the authentication prompts supplied by greetd. There is no desktop chooser: it always starts Niri. The `wedgewood-session` launcher sends startup output to the journal (`journalctl -t wedgewood-niri`) rather than the login VT. The bundled setup uses the normal display handoff. The optional native scanout bridge is configured separately in the Wedgewood dotfiles.

To remember the last signed-in account, optionally append this to `/etc/pam.d/greetd` **after** the normal session stack:

```pam
session optional pam_exec.so quiet type=open_session seteuid /usr/local/bin/wedgewood-remember-user
```

This records only the authenticated username in `/var/lib/wedgewood-access/last-user`. Starting authentication automatically does not bypass PAM; it lets the password prompt or a configured face-authentication module run immediately. Use **Use another account** at the prompt to sign in as someone else.

The greeter adds `WEDGEWOOD_AUTHENTICATED=1` to the PAM environment of sessions it starts. Session hooks that must only run after a real authentication (for example, unlocking a keyring) can check it; greetd's unauthenticated `initial_session` never has it.

### Boot lock (single user)

Instead of a greeter, the first session after boot can be your own Niri session, started **already locked**: the lock screen is the login screen, and a wallpaper can keep animating straight through sign-in. Enable it with the `[initial_session]` block in [`packaging/greetd/config.toml`](packaging/greetd/config.toml) and add this to your Niri config:

```kdl
spawn-at-startup "/usr/local/bin/wedgewood-lock" "--startup"
```

`wedgewood-session --locked` refuses to start Niri unless `/usr/bin/niri` supports starting locked (`--supports-start-locked`), the locker and its PAM stack are installed, and no Niri session is already running. Niri then consumes a one-shot `$XDG_RUNTIME_DIR/niri-start-locked` request and acknowledges it in `niri-started-locked` with its PID. `wedgewood-lock --startup` locks only for that Niri instance, starts PAM immediately, and removes the acknowledgement after you unlock. Sessions started from the greeter are not locked.

Trade-offs: greetd logs in one fixed account without authentication, so that account's session processes start before you authenticate, and greetd runs its general PAM service without `pam_authenticate`. Keep credential-dependent hooks out of that stack (or gate them on `WEDGEWOOD_AUTHENTICATED`), and avoid jump controls in its `auth` section: `pam_setcred` fails when a skip runs without authentication. If the locker dies, Niri stays locked; press the lock shortcut, bound with `allow-when-locked=true`, to start a new one. After you log out, greetd shows the normal greeter.

### Live wallpaper under the lock

With the Niri fork's `show-under-lock-screen` [layer rule](https://github.com/Wedgewood-shell/desktop/blob/main/docs/wiki/Configuration:-Layer-Rules.md#show-under-lock-screen), a background-layer wallpaper keeps rendering beneath the lock surface. These environment variables (set in Niri's `environment {}` block) configure the locker:

| Variable | Effect |
| --- | --- |
| `WEDGEWOOD_LIVE_WALLPAPER=1` | Draw a translucent lock surface over the wallpaper instead of the bundled image. |
| `WEDGEWOOD_WALLPAPERCTL` | Executable called with `lock` as locking starts and `unlock` as the lock is released, in step with Niri's lock transitions (for example, `wallpaperctl`). When Niri locks for sleep with the lid closed (`NIRI_LOCK_REASON=lid-sleep`, from the fork's `lock-before-sleep`), it is called with `lock-now` instead, which switches without animating. |
| `WEDGEWOOD_UNLOCK_COMMAND` | Shell command run after authenticating, such as unlocking a keyring. |

After unlocking a boot lock, the locker runs `WEDGEWOOD_UNLOCK_COMMAND` and only then removes `niri-started-locked`. `wedgewood-boot-locked` reports whether the current Niri is still boot-locked, so session helpers can wait for sign-in. For example, gate autostart apps on it so their keyring requests don't prompt beneath the lock.

## Verification

```sh
make test
NIRI_TEST_BIN="$HOME/Projects/niri/target/release/niri" make test-nested
```

The nested tests require `python`, `xorg-server-xvfb`, `xorg-xauth`, `xdotool`, and ImageMagick. They use a separate Xvfb display and runtime directory, a temporary PAM fixture, and a greetd protocol fixture. They check that a boot-locked Niri hides windows, keeps an opted-in wallpaper animating beneath a translucent lock screen, and hides wallpapers without the rule. They do not touch your real credentials or start a system service. A real boot/VT handoff should still be verified on the target system.
