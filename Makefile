QT_BIN ?= /usr/lib/qt6/bin
APP_DIR = $(DESTDIR)/usr/local/share/wedgewood-access
BIN_DIR = $(DESTDIR)/usr/local/bin
PAM_DIR = $(DESTDIR)/etc/pam.d
STATE_DIR = $(DESTDIR)/var/lib/wedgewood-access

.PHONY: test test-nested install

test:
	$(QT_BIN)/qmllint -- shell.qml greeter.qml lock.qml auth/Locker.qml auth/LockSession.qml ui/AccessView.qml ui/Preview.qml tests/tst_preview.qml
	QT_QPA_PLATFORM=offscreen $(QT_BIN)/qmltestrunner -input tests
	for script in bin/wedgewood-*; do sh -n "$$script" || exit; done
	python3 tests/test_launchers.py
	niri validate -c packaging/niri/greeter.kdl

test-nested:
	xvfb-run -a -s '-screen 0 1280x900x24 +extension GLX' env WEDGEWOOD_NESTED_TEST=1 python3 tests/test_nested.py

# Install files only. Never enable greetd, replace its config, or modify Niri.
install:
	install -Dm644 -t "$(APP_DIR)" shell.qml greeter.qml lock.qml packaging/niri/greeter.kdl
	install -Dm644 -t "$(APP_DIR)/auth" auth/qmldir auth/*.qml
	install -Dm644 -t "$(APP_DIR)/ui" ui/qmldir ui/*.qml
	install -Dm644 -t "$(APP_DIR)/assets" assets/blue-hour.svg
	install -Dm755 -t "$(BIN_DIR)" bin/wedgewood-*
	install -d -m755 "$(STATE_DIR)"
	# Keep a machine-specific stack (for example, one adding face authentication).
	[ -e "$(PAM_DIR)/wedgewood-access" ] || install -Dm644 packaging/pam.d/wedgewood-access "$(PAM_DIR)/wedgewood-access"
