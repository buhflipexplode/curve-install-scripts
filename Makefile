# SPDX-License-Identifier: 0BSD
# Copyright (C) 2026 by buhflipexplode <buhflipexplode@proton.me>

PREFIX ?= /usr
SYSCONFDIR ?= /etc
BINDIR ?= $(PREFIX)/bin
SBINDIR ?= $(PREFIX)/sbin
LIBDIR ?= $(PREFIX)/lib
MANDIR ?= $(PREFIX)/share/man
LICENSEDIR ?= $(PREFIX)/share/licenses/curve-install-scripts
SH ?= /bin/sh
CC ?= cc
CFLAGS ?= -O2 -Wall -Wextra -Werror
LDFLAGS ?=

SCRIPTS = curvestrap curve-chroot genfstab curve-boot mkinitramfs sv-enable sv-disable repoc-extra
MANPAGES = man/curvestrap.8 man/curve-chroot.8 man/genfstab.8 man/repoc-extra.8 man/mkinitramfs.8 man/curve-boot.8
BINS = cfdisk curve-boot-helper

all: $(SCRIPTS) $(BINS)

cfdisk: cfdisk.c
	$(CC) $(CFLAGS) -std=c11 $(LDFLAGS) -o cfdisk cfdisk.c -lncursesw -luuid

curve-boot-helper: curve-boot-helper.c
	$(CC) $(CFLAGS) -std=c11 $(LDFLAGS) -o curve-boot-helper curve-boot-helper.c

check: all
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

install: all
	install -Dm755 curvestrap "$(DESTDIR)$(BINDIR)/curvestrap"
	install -Dm755 curve-chroot "$(DESTDIR)$(BINDIR)/curve-chroot"
	install -Dm755 genfstab "$(DESTDIR)$(BINDIR)/genfstab"
	install -Dm755 curve-boot "$(DESTDIR)$(BINDIR)/curve-boot"
	install -Dm755 mkinitramfs "$(DESTDIR)$(BINDIR)/mkinitramfs"
	install -Dm755 sv-enable "$(DESTDIR)$(BINDIR)/sv-enable"
	install -Dm755 sv-disable "$(DESTDIR)$(BINDIR)/sv-disable"
	install -Dm755 repoc-extra "$(DESTDIR)$(BINDIR)/repoc-extra"
	install -Dm755 cfdisk "$(DESTDIR)$(SBINDIR)/cfdisk"
	install -Dm755 curve-boot-helper "$(DESTDIR)$(LIBDIR)/curve-install-scripts/curve-boot-helper"
	install -Dm644 mkinitramfs.conf "$(DESTDIR)$(SYSCONFDIR)/mkinitramfs.conf"
	install -Dm644 curve-boot.default "$(DESTDIR)$(SYSCONFDIR)/default/curve-boot"
	install -Dm644 man/curvestrap.8 "$(DESTDIR)$(MANDIR)/man8/curvestrap.8"
	install -Dm644 man/curve-chroot.8 "$(DESTDIR)$(MANDIR)/man8/curve-chroot.8"
	install -Dm644 man/genfstab.8 "$(DESTDIR)$(MANDIR)/man8/genfstab.8"
	install -Dm644 man/repoc-extra.8 "$(DESTDIR)$(MANDIR)/man8/repoc-extra.8"
	install -Dm644 man/mkinitramfs.8 "$(DESTDIR)$(MANDIR)/man8/mkinitramfs.8"
	install -Dm644 man/curve-boot.8 "$(DESTDIR)$(MANDIR)/man8/curve-boot.8"
	install -Dm644 COPYING "$(DESTDIR)$(LICENSEDIR)/COPYING"

clean:
	rm -f $(BINS)

.PHONY: all check install clean
