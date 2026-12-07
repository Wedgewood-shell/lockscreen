#!/usr/bin/env python3
"""Run under xvfb-run: exercises the real Wayland lock with a private PAM service,
and exercises the greetd client's wire protocol with a fixture, not the daemon.
"""

import json
import os
import pathlib
import pwd
import socket
import struct
import subprocess
import tempfile
import time
import unittest
from contextlib import contextmanager

ROOT = pathlib.Path(__file__).resolve().parents[1]
NIRI = os.getenv("NIRI_TEST_BIN", "niri")


def wait_until(predicate, seconds=7):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = predicate()
        if value:
            return value
        time.sleep(0.08)
    raise AssertionError("timed out waiting for condition")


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
        runtime = self.temp / "run"
        runtime.mkdir(mode=0o700)
        config = self.temp / "niri.kdl"
        config.touch()
        env = os.environ.copy()
        for key in ("WAYLAND_DISPLAY", "WAYLAND_SOCKET", "NIRI_SOCKET", "QT_QPA_PLATFORM", "GREETD_SOCK"):
            env.pop(key, None)
        env.update(XDG_RUNTIME_DIR=str(runtime), LIBGL_ALWAYS_SOFTWARE="1", QS_DISABLE_CRASH_HANDLER="1")
        self.enterContext(self.process([NIRI, "-c", str(config)], env, "niri.log"))
        sock = wait_until(lambda: next(iter(runtime.glob("niri.*.sock")), None))
        wayland = wait_until(lambda: next((p for p in runtime.glob("wayland-*") if p.is_socket()), None))
        env.update(NIRI_SOCKET=str(sock), WAYLAND_DISPLAY=wayland.name, QT_QPA_PLATFORM="wayland")
        self.env = env
        subprocess.check_call(["xdotool", "search", "--sync", "--onlyvisible", "--class", "niri", "windowfocus"],
                              timeout=5)

    def key(self, *args):
        subprocess.run(["xdotool", *args], check=True, timeout=5)

    def type_and_submit(self, text):
        self.key("type", "--clearmodifiers", text)
        self.key("key", "Return")

    def lock_secure(self, path):
        proc = subprocess.run(["quickshell", "ipc", "--path", str(path), "call", "lock", "secure"],
                              env=self.env, capture_output=True, text=True, timeout=2)
        return proc.returncode == 0 and "true" in proc.stdout.lower()

    def test_lock_with_private_pam(self):
        # This service never reads the host shadow database or uses a real password.
        module = self.temp / "check-token"
        attempt = self.temp / "pam-attempted"
        module.write_text("#!/usr/bin/python3\nimport sys\nfrom pathlib import Path\n"
                          "ok = sys.stdin.buffer.read().rstrip(b'\\x00') == b'fixture-pass'\n"
                          f"Path({str(attempt)!r}).touch()\nraise SystemExit(0 if ok else 1)\n")
        module.chmod(0o700)
        (self.temp / "fixture").write_text(f"auth required pam_exec.so expose_authtok {module}\n")
        # Test-only configuration supplies a temporary PAM directory. Production never does.
        qml = self.temp / "test-lock.qml"
        (self.temp / "auth").symlink_to(ROOT / "auth", target_is_directory=True)
        (self.temp / "ui").symlink_to(ROOT / "ui", target_is_directory=True)
        (self.temp / "assets").symlink_to(ROOT / "assets", target_is_directory=True)
        qml.write_text('import Quickshell\nimport "auth"\n'
                       'ShellRoot { Locker { account: ' + json.dumps(pwd.getpwuid(os.getuid()).pw_name)
                       + '; pamDirectory: ' + json.dumps(str(self.temp)) + '; pamService: "fixture" } }\n')
        argv = ["quickshell", "--path", str(qml)]
        with self.process(argv, self.env, "first-lock.log") as locker:
            wait_until(lambda: self.lock_secure(qml))
            self.key("key", "Tab", "space")  # Start the PAM conversation.
            time.sleep(0.35)
            self.type_and_submit("wrong-fixture-token")
            wait_until(attempt.exists)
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

    def test_greeter_protocol(self):
        self.check_greeter_protocol(remembered=False)

    def test_greeter_remembers_user(self):
        self.check_greeter_protocol(remembered=True)

    def check_greeter_protocol(self, remembered):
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
                    reply(type="success")
                    self.assertEqual(greeter.wait(timeout=4), 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
