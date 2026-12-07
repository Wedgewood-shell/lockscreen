#!/usr/bin/env python3
"""A fake systemd-logind Manager for the nested tests, on a private bus.

Hands out sleep delay inhibitors (pipes, as logind does) and logs when they are released, so a
test can tell when the compositor would let the system sleep. Controlled over the
`test.FakeLogind` interface: SetLid(b), Sleep() and Wake().

Usage: fake_logind.py EVENT_LOG  (with DBUS_SYSTEM_BUS_ADDRESS set to the private bus)
"""

import os
import sys
import time

import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

MANAGER = "org.freedesktop.login1.Manager"
PROPS = "org.freedesktop.DBus.Properties"


class Logind(dbus.service.Object):
    def __init__(self, bus, log):
        super().__init__(bus, "/org/freedesktop/login1")
        self.log = log
        self.lid_closed = False

    def event(self, text):
        with open(self.log, "a") as f:
            f.write(f"{time.time():.6f} {text}\n")

    @dbus.service.method(MANAGER, in_signature="ssss", out_signature="h")
    def Inhibit(self, what, who, why, mode):
        read, write = os.pipe()
        self.event(f"inhibit {what} {mode}")

        def released(fd, _condition):
            self.event("released")
            os.close(fd)
            return False

        GLib.io_add_watch(read, GLib.IO_HUP | GLib.IO_ERR, released)
        fd = dbus.types.UnixFd(write)
        os.close(write)
        return fd

    @dbus.service.signal(MANAGER, signature="b")
    def PrepareForSleep(self, start):
        pass

    @dbus.service.signal(PROPS, signature="sa{sv}as")
    def PropertiesChanged(self, interface, changed, invalidated):
        pass

    @dbus.service.method(PROPS, in_signature="s", out_signature="a{sv}")
    def GetAll(self, interface):
        return {"LidClosed": dbus.Boolean(self.lid_closed)} if interface == MANAGER else {}

    @dbus.service.method(PROPS, in_signature="ss", out_signature="v")
    def Get(self, interface, name):
        if interface == MANAGER and name == "LidClosed":
            return dbus.Boolean(self.lid_closed)
        raise dbus.exceptions.DBusException("unknown property")

    @dbus.service.method("test.FakeLogind", in_signature="b")
    def SetLid(self, closed):
        self.lid_closed = bool(closed)
        self.PropertiesChanged(MANAGER, {"LidClosed": dbus.Boolean(self.lid_closed)}, [])

    @dbus.service.method("test.FakeLogind")
    def Sleep(self):
        self.event("sleep")
        self.PrepareForSleep(True)

    @dbus.service.method("test.FakeLogind")
    def Wake(self):
        self.event("wake")
        self.PrepareForSleep(False)


def main():
    DBusGMainLoop(set_as_default=True)
    bus = dbus.bus.BusConnection(os.environ["DBUS_SYSTEM_BUS_ADDRESS"])
    name = dbus.service.BusName("org.freedesktop.login1", bus)
    Logind(bus, sys.argv[1])
    print("ready", flush=True)
    GLib.MainLoop().run()
    del name


if __name__ == "__main__":
    main()
