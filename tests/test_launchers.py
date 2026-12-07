#!/usr/bin/env python3
"""Launcher checks that need no display: boot-lock detection and fail-closed refusals."""

import os
import pathlib
import subprocess
import tempfile
import unittest

BIN = pathlib.Path(__file__).resolve().parents[1] / "bin"


class BootLockedTest(unittest.TestCase):
    def check(self, ack, socket_pid="835"):
        with tempfile.TemporaryDirectory() as runtime:
            if ack is not None:
                pathlib.Path(runtime, "niri-started-locked").write_bytes(ack)
            env = {"PATH": "/usr/bin:/bin", "XDG_RUNTIME_DIR": runtime,
                   "NIRI_SOCKET": f"{runtime}/niri.wayland-1.{socket_pid}.sock"}
            return subprocess.run([BIN / "wedgewood-boot-locked"], env=env).returncode

    def test_matches_niri_ack_without_newline(self):
        # Exactly what niri writes: the PID with no trailing newline.
        self.assertEqual(self.check(b"835"), 0)

    def test_matches_ack_with_newline(self):
        self.assertEqual(self.check(b"835\n"), 0)

    def test_rejects_other_instance_missing_or_bogus(self):
        self.assertEqual(self.check(b"836"), 1)
        self.assertEqual(self.check(None), 1)
        self.assertEqual(self.check(b""), 1)
        self.assertEqual(self.check(b"835", socket_pid="x"), 1)

    def pending(self, request=False, ack=None):
        with tempfile.TemporaryDirectory() as runtime:
            if request:
                pathlib.Path(runtime, "niri-start-locked").touch()
            if ack is not None:
                pathlib.Path(runtime, "niri-started-locked").write_bytes(ack)
            env = {"PATH": "/usr/bin:/bin", "XDG_RUNTIME_DIR": runtime}  # No NIRI_SOCKET yet.
            return subprocess.run([BIN / "wedgewood-boot-locked", "--pending"], env=env).returncode

    def test_pending_while_requested_before_niri_starts(self):
        self.assertEqual(self.pending(request=True), 0)

    def test_not_pending_without_request_or_live_niri(self):
        self.assertEqual(self.pending(), 1)
        # A stale acknowledgement: the PID is not a running niri.
        self.assertEqual(self.pending(ack=str(os.getpid()).encode()), 1)
        self.assertEqual(self.pending(ack=b"999999999"), 1)
        self.assertEqual(self.pending(ack=b"bogus"), 1)

    def test_lock_startup_only_for_boot_locked_niri(self):
        with tempfile.TemporaryDirectory() as runtime:
            env = {"PATH": "/usr/bin:/bin", "XDG_RUNTIME_DIR": runtime, "WAYLAND_DISPLAY": "w",
                   "NIRI_SOCKET": f"{runtime}/niri.wayland-1.835.sock"}
            if not os.access("/etc/pam.d/wedgewood-access", os.R_OK):
                self.skipTest("needs /etc/pam.d/wedgewood-access")
            # Not boot-locked: exits quietly without starting a lock screen.
            proc = subprocess.run([BIN / "wedgewood-lock", "--startup"], env=env, timeout=5)
            self.assertEqual(proc.returncode, 0)

    def test_locked_session_refuses_without_runtime_dir(self):
        proc = subprocess.run([BIN / "wedgewood-session", "--locked"], env={"PATH": "/usr/bin:/bin"},
                              capture_output=True, text=True, timeout=5)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("refusing", proc.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
