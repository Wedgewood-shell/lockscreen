QT_BIN ?= /usr/lib/qt6/bin
APP_DIR = $(DESTDIR)/usr/local/share/wedgewood-access
BIN_DIR = $(DESTDIR)/usr/local/bin
PAM_DIR = $(DESTDIR)/etc/pam.d

.PHONY: test test-nested install

test:
	$(QT_BIN)/qmllint -- shell.qml greeter.qml lock.qml auth/Locker.qml ui/AccessView.qml ui/Preview.qml tests/tst_preview.qml
	QT_QPA_PLATFORM=offscreen $(QT_BIN)/qmltestrunner -input tests
	sh -n bin/wedgewood-greeter
	sh -n bin/wedgewood-lock

test-nested:
	xvfb-run -a -s '-screen 0 1280x900x24 +extension GLX' env WEDGEWOOD_NESTED_TEST=1 python3 tests/test_nested.py

# Install files only. Never enable greetd, replace its config, or modify Niri.
install:
	install -Dm644 -t "$(APP_DIR)" shell.qml greeter.qml lock.qml
	install -Dm644 -t "$(APP_DIR)/auth" auth/qmldir auth/*.qml
	install -Dm644 -t "$(APP_DIR)/ui" ui/qmldir ui/*.qml
	install -Dm644 -t "$(APP_DIR)/assets" assets/blue-hour.svg
	install -Dm755 -t "$(BIN_DIR)" bin/wedgewood-greeter bin/wedgewood-lock
	install -Dm644 packaging/pam.d/wedgewood-access "$(PAM_DIR)/wedgewood-access"
