.. SPDX-License-Identifier: 0BSD

=====================
curve-install-scripts
=====================

``curve-install-scripts`` provides POSIX ``/bin/sh`` bootstrap and
installation utilities for Curve Linux, written from scratch under the 0BSD
license and compatible with Curve's ``oksh`` shell, ``curio`` userland, and
``repoc`` package manager.

Utilities
=========

``curvestrap``
   Bootstraps a Curve Linux root filesystem into a target directory using
   ``repoc``. Creates the initial target layout, mounts kernel API
   filesystems (with reverse-order unmount cleanup on exit or signal), sets
   up the Ed25519 trust store under ``etc/repoc.d/keyrings``, expands the
   ``base`` package set, and writes a clean standalone ``/etc/repoc.conf``
   into the installed system.

``curve-chroot``
   Mounts API filesystems and DNS resolver configuration into a target root
   directory, runs a command (default ``/bin/sh``) inside the chroot, and
   unmounts all mounts in reverse order on exit. Supports user/group
   switching via ``-u <user>[:<group>]`` and unprivileged namespace mode via
   ``-N``.

``genfstab``
   Reads ``/proc/self/mountinfo`` and ``/proc/swaps`` and generates
   ``fstab(5)`` entries for filesystems mounted at or beneath a target root
   directory and active swap devices or swap files. Supports ``UUID``,
   ``LABEL``, ``PARTUUID``, and ``PARTLABEL`` tags, bind-mount detection,
   pseudofilesystem filtering, octal escape decoding, and path filtering.

Requirements
============

* POSIX ``/bin/sh`` (tested with ``oksh`` 7.9)
* ``curio`` (``mount``, ``umount``, ``chroot``, ``unshare``, ``blkid``,
  ``readlink``, ``sed``, ``cp``, ``mkdir``, ``chmod``, ``mktemp``)
* ``repoc`` and ``repoc-key`` (for ``curvestrap``)
* ``chpst`` from ``runit`` (optional, for ``curve-chroot -u`` group overrides)

Installation and Testing
========================

.. code-block:: sh

   make check
   make DESTDIR=/path/to/stage PREFIX=/usr install

Manual pages are installed under ``$(PREFIX)/share/man/man8/``:

* ``curvestrap(8)``
* ``curve-chroot(8)``
* ``genfstab(8)``

License
=======

All scripts, manual pages, tests, and build files are licensed under the
Zero-Clause BSD (0BSD) license. See ``COPYING`` for full terms.
