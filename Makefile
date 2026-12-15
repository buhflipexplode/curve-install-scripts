# SPDX-License-Identifier: 0BSD
# Copyright (C) 2026 by buhflipexplode <buhflipexplode@proton.me>

PREFIX ?= /usr
BINDIR ?= $(PREFIX)/bin
MANDIR ?= $(PREFIX)/share/man
LICENSEDIR ?= $(PREFIX)/share/licenses/curve-install-scripts
SH ?= /bin/sh

SCRIPTS = curvestrap curve-chroot genfstab
MANPAGES = man/curvestrap.8 man/curve-chroot.8 man/genfstab.8

all: $(SCRIPTS) $(MANPAGES)

check: $(SCRIPTS) $(MANPAGES)
	for s in $(SCRIPTS) tests/test_install_scripts.sh; do \
		$(SH) -n "$$s" || exit 1; \
	done
	if command -v oksh >/dev/null 2>&1; then \
		for s in $(SCRIPTS) tests/test_install_scripts.sh; do \
			oksh -n "$$s" || exit 1; \
		done; \
	fi
	if command -v mandoc >/dev/null 2>&1; then \
		for m in $(MANPAGES); do \
			mandoc -Tlint -Wwarning "$$m" || exit 1; \
		done; \
	fi
	$(SH) tests/test_install_scripts.sh

install: $(SCRIPTS) $(MANPAGES)
	install -Dm755 curvestrap "$(DESTDIR)$(BINDIR)/curvestrap"
	install -Dm755 curve-chroot "$(DESTDIR)$(BINDIR)/curve-chroot"
	install -Dm755 genfstab "$(DESTDIR)$(BINDIR)/genfstab"
	install -Dm644 man/curvestrap.8 "$(DESTDIR)$(MANDIR)/man8/curvestrap.8"
	install -Dm644 man/curve-chroot.8 "$(DESTDIR)$(MANDIR)/man8/curve-chroot.8"
	install -Dm644 man/genfstab.8 "$(DESTDIR)$(MANDIR)/man8/genfstab.8"
	install -Dm644 COPYING "$(DESTDIR)$(LICENSEDIR)/COPYING"

clean:

.PHONY: all check install clean
