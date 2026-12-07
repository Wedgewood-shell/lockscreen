#!/usr/bin/env python3
"""Run under xvfb-run: exercises the real Wayland lock with a private PAM service,
Niri's boot lock with a live wallpaper beneath it, and the greetd client's wire
protocol with a fixture, not the daemon.
"""

import json
import os
import pathlib
import pwd
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from contextlib import contextmanager

ROOT = pathlib.Path(__file__).resolve().parents[1]
NIRI = os.getenv("NIRI_TEST_BIN", "niri")

# A background-layer client cycling blue to magenta (green stays low), and a
# fullscreen green "desktop" window that must never show through the lock.
WALLPAPER_QML = """import QtQuick
import Quickshell
import Quickshell.Wayland
ShellRoot {
    PanelWindow {
        property real hue: 0.62
        anchors { top: true; bottom: true; left: true; right: true }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "test-wallpaper"
        color: Qt.hsva(hue, 0.9, 0.9, 1)
        NumberAnimation on hue { from: 0.62; to: 0.92; duration: 1200; loops: Animation.Infinite }
    }
}
"""
DESKTOP_QML = """import Quickshell
ShellRoot {
    FloatingWindow { title: "test-desktop"; color: "#00ff00"; fullscreen: true }
}
"""


def wait_until(predicate, seconds=7):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = predicate()
        if value:
            return value
        time.sleep(0.08)
    raise AssertionError("timed out waiting for condition")


def is_wallpaper(px):
    return px[1] < 70 and max(px[0], px[2]) > 110


def is_black(px):
    return max(px) < 12


def is_lock_base(px):
    # The corner of the opaque lock screen (without a live wallpaper): its background gradient.
    return all(abs(a - b) <= 8 for a, b in zip(px, (17, 23, 44)))


def is_blend(px):
    # Between the green desktop and the blue-magenta wallpaper (whose bluest hue has some green).
    return 70 <= px[1] <= 190 and max(px[0], px[2]) < px[1] + 100


# Niri's live wallpaper rules, and (fork) locking before sleep with a test lock client.
LOCK_RULES = ('layer-rule {\n    match layer="background"\n    place-within-backdrop true\n}\n'
              'layer-rule {\n    match namespace="^test-wallpaper$"\n    show-under-lock-screen true\n}\n')


def is_desktop(px):
    return px[1] > 190 and px[0] < 70 and px[2] < 70


class NestedTest(unittest.TestCase):
    @contextmanager
    def process(self, argv, env, log):
        with (self.temp / log).open("wb") as output:
            proc = subprocess.Popen(argv, env=env, stdout=output, stderr=subprocess.STDOUT)
            try:
                yield proc
            except BaseException:
                print(f"--- {log} ---\n{(self.temp / log).read_text(errors='replace')}")
                raise
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=3)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()

    def setUp(self):
        if not os.getenv("DISPLAY") or os.getenv("WEDGEWOOD_NESTED_TEST") != "1":
            self.skipTest("run via `make test-nested` (isolated Xvfb display)")
        self.temp = pathlib.Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.runtime = self.temp / "run"
        self.runtime.mkdir(mode=0o700)
        env = os.environ.copy()
        for key in ("WAYLAND_DISPLAY", "WAYLAND_SOCKET", "NIRI_SOCKET", "QT_QPA_PLATFORM", "GREETD_SOCK"):
            env.pop(key, None)
        env.update(XDG_RUNTIME_DIR=str(self.runtime), LIBGL_ALWAYS_SOFTWARE="1", QS_DISABLE_CRASH_HANDLER="1")
        self.env = env

    def start_niri(self, config_text=""):
        config = self.temp / "niri.kdl"
        config.write_text(config_text)
        self.niri = self.enterContext(self.process([NIRI, "-c", str(config)], self.env, "niri.log"))
        sock = wait_until(lambda: next(iter(self.runtime.glob("niri.*.sock")), None))
        wayland = wait_until(lambda: next((p for p in self.runtime.glob("wayland-*") if p.is_socket()), None))
        self.env.update(NIRI_SOCKET=str(sock), WAYLAND_DISPLAY=wayland.name, QT_QPA_PLATFORM="wayland")
        self.window = subprocess.check_output(
            ["xdotool", "search", "--sync", "--onlyvisible", "--class", "niri"], text=True, timeout=5).split()[0]
        subprocess.check_call(["xdotool", "windowfocus", self.window], timeout=5)

    def pixel(self):
        # A corner of the nested output: outside the lock screen's centered card.
        raw = subprocess.check_output(["import", "-silent", "-window", self.window, "-crop", "1x1+30+30",
                                       "-depth", "8", "rgb:-"], timeout=5)
        return tuple(raw[:3])

    def key(self, *args):
        subprocess.run(["xdotool", *args], check=True, timeout=5)

    def type_and_submit(self, text):
        self.key("type", "--clearmodifiers", text)
        self.key("key", "Return")

    def lock_secure(self, path):
        proc = subprocess.run(["quickshell", "ipc", "--path", str(path), "call", "lock", "secure"],
                              env=self.env, capture_output=True, text=True, timeout=2)
        return proc.returncode == 0 and "true" in proc.stdout.lower()

    def write_qml(self, name, text):
        path = self.temp / name
        path.write_text(text)
        return path

    def start_fake_logind(self):
        """A fake logind on a private system bus, for Niri's lock before sleep."""
        bus = self.temp / "system-bus"
        self.bus = f"unix:path={bus}"
        self.events = self.temp / "logind-events"
        self.events.touch()
        self.enterContext(self.process(["dbus-daemon", "--session", "--nofork", "--nopidfile",
                                        f"--address={self.bus}"], self.env, "dbus.log"))
        wait_until(bus.exists)
        self.env["DBUS_SYSTEM_BUS_ADDRESS"] = self.bus
        self.enterContext(self.process([sys.executable, str(ROOT / "tests/fake_logind.py"), str(self.events)],
                                       self.env, "logind.log"))
        wait_until(lambda: "ready" in (self.temp / "logind.log").read_text())

    def logind(self, method, *args):
        subprocess.run(["dbus-send", f"--bus={self.bus}", "--print-reply", "--dest=org.freedesktop.login1",
                        "/org/freedesktop/login1", f"test.FakeLogind.{method}", *args],
                       check=True, capture_output=True, timeout=5)

    def logind_events(self, name):
        return [float(line.split()[0]) for line in self.events.read_text().splitlines()
                if line.split()[1] == name]

    def wallpaper_recorder(self):
        """A stand-in for wallpaperctl; returns it and a lookup of when a mode was requested."""
        modes = self.temp / "wallpaper-modes"
        ctl = self.temp / "wallpaperctl"
        ctl.write_text(f"#!/bin/sh\nprintf '%s %s\\n' \"$1\" \"$(date +%s.%N)\" >> '{modes}'\n")
        ctl.chmod(0o700)

        def mode_time(mode):
            for line in modes.read_text().splitlines() if modes.exists() else []:
                name, at = line.split()
                if name == mode:
                    return float(at)
            return None
        return ctl, mode_time

    def sleep_lock_client(self, qml):
        """The `lock-before-sleep` command: records Niri's reason, then runs the fixture locker."""
        self.reasons = self.temp / "lock-reasons"
        script = self.temp / "sleep-locker"
        script.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$NIRI_LOCK_REASON\" >> '{self.reasons}'\n"
                          f"exec quickshell --path '{qml}' > '{self.temp / 'sleep-lock.log'}' 2>&1\n")
        script.chmod(0o700)
        return f'lock-before-sleep "{script}"\n'

    def unlock_with_fixture(self, qml):
        self.key("key", "Tab", "space")
        time.sleep(0.35)
        self.type_and_submit("fixture-pass")
        wait_until(lambda: not self.lock_secure(qml))

    def fixture_locker(self, raw=None, **props):
        """A locker on a temporary PAM service that never reads host credentials."""
        module = self.temp / "check-token"
        self.attempt = self.temp / "pam-attempted"
        module.write_text("#!/usr/bin/python3\nimport sys\nfrom pathlib import Path\n"
                          "ok = sys.stdin.buffer.read().rstrip(b'\\x00') == b'fixture-pass'\n"
                          f"Path({str(self.attempt)!r}).touch()\nraise SystemExit(0 if ok else 1)\n")
        module.chmod(0o700)
        (self.temp / "fixture").write_text(f"auth required pam_exec.so expose_authtok {module}\n")
        for folder in ("auth", "ui", "assets"):
            if not (self.temp / folder).exists():
                (self.temp / folder).symlink_to(ROOT / folder, target_is_directory=True)
        # Test-only configuration supplies a temporary PAM directory. Production never does.
        props = dict(account=pwd.getpwuid(os.getuid()).pw_name, pamDirectory=str(self.temp),
                     pamService="fixture", **props)
        body = "; ".join([f"{key}: {json.dumps(value)}" for key, value in props.items()]
                         + [f"{key}: {value}" for key, value in (raw or {}).items()])
        return self.write_qml("test-lock.qml", 'import Quickshell\nimport "auth"\n'
                              f"ShellRoot {{ Locker {{ {body} }} }}\n")

    def test_lock_with_private_pam(self):
        self.start_niri()
        qml = self.fixture_locker()
        argv = ["quickshell", "--path", str(qml)]
        with self.process(argv, self.env, "first-lock.log") as locker:
            wait_until(lambda: self.lock_secure(qml))
            self.key("key", "Tab", "space")  # Start the PAM conversation.
            time.sleep(0.35)
            self.type_and_submit("wrong-fixture-token")
            wait_until(self.attempt.exists)
            # Allow the PAM worker to return its result to QML.
            time.sleep(0.35)
            self.assertTrue(self.lock_secure(qml), "wrong credentials must not unlock")
            locker.kill()
            locker.wait(timeout=3)

        with self.process(argv, self.env, "replacement-lock.log") as locker:
            wait_until(lambda: self.lock_secure(qml))
            self.assertIn("replacing existing dead lock", (self.temp / "niri.log").read_text())
            self.key("key", "Tab", "space")
            time.sleep(0.35)
            self.type_and_submit("fixture-pass")
            self.assertEqual(locker.wait(timeout=5), 0)
        wait_until(lambda: "unlocking session" in (self.temp / "niri.log").read_text())

    def test_boot_lock_keeps_wallpaper_live(self):
        request = self.runtime / "niri-start-locked"
        request.touch()
        self.start_niri('layer-rule {\n    match namespace="^test-wallpaper$"\n'
                        '    show-under-lock-screen true\n}\n')
        self.assertFalse(request.exists(), "the start-locked request is one-shot")
        self.assertEqual((self.runtime / "niri-started-locked").read_text(), str(self.niri.pid))
        # The launcher helper must accept the acknowledgement exactly as niri writes it.
        boot_locked = [str(ROOT / "bin/wedgewood-boot-locked")]
        self.assertEqual(subprocess.run(boot_locked, env=self.env).returncode, 0)
        other = dict(self.env, NIRI_SOCKET=self.env["NIRI_SOCKET"].replace(f".{self.niri.pid}.", ".1."))
        self.assertEqual(subprocess.run(boot_locked, env=other).returncode, 1)
        # Helpers started without NIRI_SOCKET see the boot lock as pending while niri holds it.
        pending = boot_locked + ["--pending"]
        no_socket = {k: v for k, v in self.env.items() if k != "NIRI_SOCKET"}
        self.assertEqual(subprocess.run(pending, env=no_socket).returncode, 0)

        wallpaper = self.write_qml("wallpaper.qml", WALLPAPER_QML)
        desktop = self.write_qml("desktop.qml", DESKTOP_QML)
        with self.process(["quickshell", "--path", str(wallpaper)], self.env, "wallpaper.log"), \
             self.process(["quickshell", "--path", str(desktop)], self.env, "desktop.log"):
            wait_until(lambda: "test-desktop" in subprocess.check_output(
                [NIRI, "msg", "--json", "windows"], env=self.env, text=True, timeout=2))
            wait_until(lambda: is_wallpaper(self.pixel()))
            # Before any lock client exists: the wallpaper animates and the desktop stays hidden.
            seen = set()
            for _ in range(10):
                px = self.pixel()
                self.assertFalse(is_desktop(px), "desktop visible while starting locked")
                self.assertTrue(is_wallpaper(px), f"wallpaper not visible under the lock: {px}")
                seen.add(px)
                time.sleep(0.12)
            self.assertGreaterEqual(len(seen), 3, "wallpaper stopped animating under the lock")

            ack = self.runtime / "niri-started-locked"
            unlocked = self.temp / "unlock-command-done"
            qml = self.fixture_locker(autoStart=True, liveWallpaper=True, bootLockAck=str(ack),
                                      unlockCommand=f"sleep 0.4; touch '{unlocked}'")
            with self.process(["quickshell", "--path", str(qml)], self.env, "boot-lock.log") as locker:
                wait_until(lambda: self.lock_secure(qml))
                self.assertIn("taking over the startup lock", (self.temp / "niri.log").read_text())
                time.sleep(0.4)  # The locker starts PAM by itself.
                px = self.pixel()
                self.assertTrue(is_wallpaper(px), f"lock surface hides the wallpaper: {px}")
                self.assertTrue(ack.exists(), "boot lock released before authenticating")
                self.type_and_submit("fixture-pass")
                self.assertEqual(locker.wait(timeout=5), 0)
            wait_until(lambda: is_desktop(self.pixel()))
            # Helpers waiting on the boot lock are released only after the unlock command.
            wait_until(lambda: not ack.exists())
            self.assertTrue(unlocked.exists(), "boot lock released before the unlock command finished")
            self.assertEqual(subprocess.run(pending, env=no_socket).returncode, 1)

    def test_lock_transition_fades_live_desktop(self):
        # Slow animations down so screenshots can catch the transition between its ends.
        self.start_niri('animations {\n    slowdown 6.0\n}\n'
                        'layer-rule {\n    match layer="background"\n    place-within-backdrop true\n}\n'
                        'layer-rule {\n    match namespace="^test-wallpaper$"\n'
                        '    show-under-lock-screen true\n}\n')
        wallpaper = self.write_qml("wallpaper.qml", WALLPAPER_QML)
        desktop = self.write_qml("desktop.qml", DESKTOP_QML)
        with self.process(["quickshell", "--path", str(wallpaper)], self.env, "wallpaper.log"), \
             self.process(["quickshell", "--path", str(desktop)], self.env, "desktop.log"):
            wait_until(lambda: is_desktop(self.pixel()))
            # Let the window-open animation (also slowed down) finish.
            time.sleep(2.5)

            # Records when the wallpaper is switched, as wallpaperctl would be.
            ctl, mode_time = self.wallpaper_recorder()

            qml = self.fixture_locker(liveWallpaper=True, wallpaperCommand=str(ctl))
            with self.process(["quickshell", "--path", str(qml)], self.env, "lock.log") as locker:
                # The desktop fades out over the wallpaper, and the lock is not confirmed until
                # the transition has finished.
                blends, secure_while_blending = 0, False
                end = time.monotonic() + 6
                while time.monotonic() < end and not self.lock_secure(qml):
                    px = self.pixel()
                    if is_blend(px):
                        blends += 1
                        secure_while_blending |= self.lock_secure(qml)
                secure_at = time.time()
                self.assertGreater(blends, 0, "no fade between the desktop and the wallpaper")
                self.assertFalse(secure_while_blending, "lock confirmed while the desktop was visible")
                wait_until(lambda: self.lock_secure(qml))
                self.assertTrue(is_wallpaper(self.pixel()), "desktop visible after the lock")
                # The wallpaper switches with the transition, not after the lock is confirmed.
                lock_at = mode_time("lock")
                self.assertIsNotNone(lock_at, "wallpaper not switched to Lock mode")
                self.assertLess(lock_at, secure_at - 0.5, "wallpaper switched only after the lock")

                self.key("key", "Tab", "space")
                time.sleep(0.35)
                submitted_at = time.time()
                self.type_and_submit("fixture-pass")
                self.assertEqual(locker.wait(timeout=5), 0)
                released_at = time.time()
            unlock_at = mode_time("unlock")
            self.assertIsNotNone(unlock_at, "wallpaper not switched back to Normal mode")
            # Sent as the lock is released (after the lock screen fades), with the desktop zoom.
            self.assertGreater(unlock_at, submitted_at + 0.15)
            self.assertLessEqual(unlock_at, released_at)
            # The desktop fades back in.
            blends = 0
            end = time.monotonic() + 6
            while time.monotonic() < end:
                px = self.pixel()
                if is_desktop(px):
                    break
                blends += is_blend(px)
            self.assertGreater(blends, 0, "no fade back to the desktop")
            wait_until(lambda: is_desktop(self.pixel()))

    def test_sleep_with_lid_closed_locks_at_once(self):
        self.start_fake_logind()
        ctl, mode_time = self.wallpaper_recorder()
        qml = self.fixture_locker(liveWallpaper=True, wallpaperCommand=str(ctl),
                                  raw={"lockReason": 'Quickshell.env("NIRI_LOCK_REASON") ?? ""'})
        self.start_niri(LOCK_RULES + self.sleep_lock_client(qml))
        wallpaper = self.write_qml("wallpaper.qml", WALLPAPER_QML)
        desktop = self.write_qml("desktop.qml", DESKTOP_QML)
        with self.process(["quickshell", "--path", str(wallpaper)], self.env, "wallpaper.log"), \
             self.process(["quickshell", "--path", str(desktop)], self.env, "desktop.log"):
            wait_until(lambda: is_desktop(self.pixel()))
            wait_until(lambda: self.logind_events("inhibit"))
            time.sleep(1)

            self.logind("SetLid", "boolean:true")
            time.sleep(0.2)
            self.logind("Sleep")
            slept_at = time.time()
            samples = []
            while not self.logind_events("released") and time.time() < slept_at + 6:
                samples.append((time.time() - slept_at, self.pixel()))
            released = self.logind_events("released")
            self.assertTrue(released, "sleep was held up")
            # Locked at once: no fade, and the desktop gone from the first frames.
            self.assertFalse([s for s in samples if is_blend(s[1])], "the lock animated with the lid closed")
            self.assertFalse([s for s in samples if s[0] > 0.15 and is_desktop(s[1])], samples)
            self.assertTrue(is_wallpaper(self.pixel()))
            # The lock screen took over before sleeping, switching the wallpaper without animating.
            self.assertTrue(self.lock_secure(qml))
            self.assertEqual(self.reasons.read_text().split(), ["lid-sleep"])
            self.assertIsNotNone(mode_time("lock-now"))
            self.assertIsNone(mode_time("lock"))

            self.logind("Wake")
            self.logind("SetLid", "boolean:false")
            # A new inhibitor for the next sleep.
            wait_until(lambda: len(self.logind_events("inhibit")) == 2)
            self.assertTrue(is_wallpaper(self.pixel()), "desktop visible on waking")
            self.unlock_with_fixture(qml)
            wait_until(lambda: is_desktop(self.pixel()))

    def test_sleep_fades_to_black_without_lock_screen(self):
        self.start_fake_logind()
        ctl, mode_time = self.wallpaper_recorder()
        # An opaque lock screen, so that showing it would be visible in the corner.
        qml = self.fixture_locker(wallpaperCommand=str(ctl),
                                  raw={"lockReason": 'Quickshell.env("NIRI_LOCK_REASON") ?? ""'})
        self.start_niri(LOCK_RULES + self.sleep_lock_client(qml))
        wallpaper = self.write_qml("wallpaper.qml", WALLPAPER_QML)
        desktop = self.write_qml("desktop.qml", DESKTOP_QML)
        with self.process(["quickshell", "--path", str(wallpaper)], self.env, "wallpaper.log"), \
             self.process(["quickshell", "--path", str(desktop)], self.env, "desktop.log"):
            wait_until(lambda: is_desktop(self.pixel()))
            wait_until(lambda: self.logind_events("inhibit"))
            time.sleep(1)

            self.logind("Sleep")
            slept_at = time.time()
            samples = []
            while not self.logind_events("released") and time.time() < slept_at + 6:
                samples.append(self.pixel())
            self.assertTrue(self.logind_events("released"), "sleep was held up")
            # The desktop zooms and fades over the wallpaper while the screen fades to black,
            # without the lock screen, and sleep waits for black.
            self.assertTrue([px for px in samples if is_blend(px)], "no lock transition before sleep")
            self.assertFalse([px for px in samples if is_lock_base(px)], "the lock screen showed before sleep")
            self.assertTrue(is_black(self.pixel()), f"slept before the fade to black: {self.pixel()}")
            self.assertTrue(self.lock_secure(qml))
            self.assertEqual(self.reasons.read_text().split(), ["sleep"])
            lock_at = mode_time("lock")
            self.assertIsNotNone(lock_at)
            self.assertLess(lock_at, self.logind_events("released")[0], "wallpaper switched after the fade")

            # Waking shows the lock screen straight away.
            self.logind("Wake")
            try:
                wait_until(lambda: is_lock_base(self.pixel()), seconds=2)
            except AssertionError:
                log = [line for line in (self.temp / "niri.log").read_text().splitlines()
                       if any(w in line for w in ("sleep", "lock", "woke", "inhibit"))]
                raise AssertionError(f"no lock screen on waking: {self.pixel()}\n" + "\n".join(log))
            self.unlock_with_fixture(qml)
            wait_until(lambda: is_desktop(self.pixel()))

    def test_boot_lock_hides_wallpapers_without_rule(self):
        (self.runtime / "niri-start-locked").touch()
        self.start_niri()
        wallpaper = self.write_qml("wallpaper.qml", WALLPAPER_QML)
        with self.process(["quickshell", "--path", str(wallpaper)], self.env, "wallpaper.log"):
            wait_until(lambda: "test-wallpaper" in subprocess.check_output(
                [NIRI, "msg", "layers"], env=self.env, text=True, timeout=2))
            time.sleep(0.6)
            for _ in range(5):
                self.assertFalse(is_wallpaper(self.pixel()), "unruled layer shown while locked")
                time.sleep(0.1)

    def test_greeter_protocol(self):
        self.check_greeter_protocol(remembered=False)

    def test_greeter_remembers_user(self):
        self.check_greeter_protocol(remembered=True)

    def check_greeter_protocol(self, remembered):
        self.start_niri()
        env = dict(self.env, GREETD_SOCK=str(self.temp / "greetd.sock"),
                   WEDGEWOOD_LAST_USER="fixture-user" if remembered else "")
        with socket.socket(socket.AF_UNIX) as server:
            server.settimeout(7)
            server.bind(env["GREETD_SOCK"])
            server.listen()
            with self.process(["quickshell", "--path", str(ROOT / "greeter.qml")], env, "greeter.log") as greeter:
                conn, _ = server.accept()
                with conn, conn.makefile("rb") as reader:
                    conn.settimeout(5)

                    def receive():
                        (length,) = struct.unpack("=I", reader.read(4))
                        return json.loads(reader.read(length))

                    def reply(**message):
                        body = json.dumps(message).encode()
                        conn.sendall(struct.pack("=I", len(body)) + body)

                    wait_until(lambda: "Wedgewood Sign In" in subprocess.check_output(
                        [NIRI, "msg", "--json", "windows"], env=env, text=True, timeout=2))
                    def authenticate(token, type_username=True):
                        if type_username:
                            time.sleep(0.35)
                            self.type_and_submit("fixture-user")
                        self.assertEqual(receive(), {"type": "create_session", "username": "fixture-user"})
                        reply(type="auth_message", auth_message_type="info", auth_message="Authentication required.")
                        self.assertEqual(receive(), {"type": "post_auth_message_response"})
                        reply(type="auth_message", auth_message_type="secret", auth_message="Password:")
                        time.sleep(0.25)
                        self.type_and_submit(token)
                        self.assertEqual(receive(), {"type": "post_auth_message_response", "response": token})

                    authenticate("wrong-fixture-token", type_username=not remembered)
                    reply(type="error", error_type="auth_error", description="Authentication failed.")
                    self.assertEqual(receive(), {"type": "cancel_session"})
                    reply(type="success")
                    authenticate("fixture-pass")
                    reply(type="success")
                    launch = receive()
                    self.assertEqual(launch["type"], "start_session")
                    self.assertEqual(launch["cmd"], ["/usr/local/bin/wedgewood-session"])
                    self.assertIn("WEDGEWOOD_AUTHENTICATED=1", launch["env"])
                    reply(type="success")
                    self.assertEqual(greeter.wait(timeout=4), 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
