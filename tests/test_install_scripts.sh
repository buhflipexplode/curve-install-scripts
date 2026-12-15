#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Copyright (C) 2026 by buhflipexplode <buhflipexplode@proton.me>
#
# Test suite for curvestrap, curve-chroot, and genfstab.

set -eu

REPO_DIR=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/cis-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT INT TERM

PASS=0
FAIL=0

pass() {
	PASS=$((PASS + 1))
	printf 'PASS: %s\n' "$1"
}

fail() {
	FAIL=$((FAIL + 1))
	printf 'FAIL: %s\n' "$1" >&2
}

assert_contains() {
	_hay=$1
	_needle=$2
	_label=$3
	case "$_hay" in
	*"$_needle"*) pass "$_label" ;;
	*)
		fail "$_label (expected substring: $_needle)"
		printf '  actual:\n%s\n' "$_hay" >&2
		;;
	esac
}

assert_not_contains() {
	_hay=$1
	_needle=$2
	_label=$3
	case "$_hay" in
	*"$_needle"*)
		fail "$_label (unexpected substring: $_needle)"
		printf '  actual:\n%s\n' "$_hay" >&2
		;;
	*) pass "$_label" ;;
	esac
}

# ---- 1. CLI help/version/error tests ----

for tool in curvestrap curve-chroot genfstab curve-boot sv-enable sv-disable cfdisk; do
	out=$("$REPO_DIR/$tool" --version)
	assert_contains "$out" "$tool 0.2.0" "$tool --version"
	out=$("$REPO_DIR/$tool" -V)
	assert_contains "$out" "$tool 0.2.0" "$tool -V"
	out=$("$REPO_DIR/$tool" --help)
	assert_contains "$out" "usage: $tool" "$tool --help"
	out=$("$REPO_DIR/$tool" -h)
	assert_contains "$out" "usage: $tool" "$tool -h"
	if "$REPO_DIR/$tool" --no-such-option >/dev/null 2>&1; then
		fail "$tool rejects unknown long option"
	else
		pass "$tool rejects unknown long option"
	fi
	if "$REPO_DIR/$tool" -Z >/dev/null 2>&1; then
		fail "$tool rejects unknown short option"
	else
		pass "$tool rejects unknown short option"
	fi
done

# ---- 2. genfstab tests ----

MOCKBIN="$TMP/mockbin"
mkdir -p "$MOCKBIN"

cat > "$MOCKBIN/blkid" <<'EOF'
#!/bin/sh
tag=""
dev=""
while [ $# -gt 0 ]; do
	case "$1" in
	-s) tag=$2; shift 2 ;;
	-o) shift 2 ;;
	*) dev=$1; shift ;;
	esac
done
case "$dev:$tag" in
/dev/vda1:UUID) printf '11111111-2222-3333-4444-555555555555\n' ;;
/dev/vda1:LABEL) printf 'curve-root\n' ;;
/dev/vda1:PARTUUID) printf 'aaaa0001-01\n' ;;
/dev/vda1:PARTLABEL) printf 'root-part\n' ;;
/dev/vda2:UUID) printf '66666666-7777-8888-9999-aaaaaaaaaaaa\n' ;;
/dev/vda2:LABEL) printf 'curve-swap\n' ;;
/dev/vdb1:UUID) printf 'BBBB-CCCC\n' ;;
/dev/vdb1:LABEL) printf 'EFI SYSTEM\n' ;;
/dev/vdc1:UUID) printf 'dddddddd-eeee-ffff-0000-111111111111\n' ;;
/dev/vdd1:UUID) ;; # intentionally empty to test fallback
/dev/vde1:UUID) printf 'eeeeeeee-ffff-0000-1111-222222222222\n' ;;
/dev/vde1:LABEL) printf 'curve-kfs\n' ;;
esac
EOF
chmod 0755 "$MOCKBIN/blkid"

MOCK_ROOT="$TMP/mnt"
mkdir -p "$MOCK_ROOT"

MOUNTINFO="$TMP/mountinfo"
cat > "$MOUNTINFO" <<EOF
20 1 8:0 / / rw,relatime shared:1 - ext4 /dev/sda1 rw
21 20 0:4 / /proc rw,nosuid,nodev,noexec,relatime - proc proc rw
30 20 254:1 / ${MOCK_ROOT} rw,relatime shared:2 - ext4 /dev/vda1 rw,seclabel
31 30 254:17 / ${MOCK_ROOT}/boot rw,relatime - vfat /dev/vdb1 rw,fmask=0022,dmask=0022
32 30 0:30 /@data ${MOCK_ROOT}/data rw,relatime - btrfs /dev/vdc1 rw,space_cache=v2,subvolid=258,subvol=/@data
33 30 254:49 / ${MOCK_ROOT}/my\040dir rw,relatime - ext4 /dev/vdd1 rw
34 30 254:1 /var/cache ${MOCK_ROOT}/srv/cache rw,relatime - ext4 /dev/vda1 rw
35 30 0:5 / ${MOCK_ROOT}/proc rw,nosuid,nodev,noexec - proc proc rw
36 30 0:6 / ${MOCK_ROOT}/tmp rw,nosuid,nodev - tmpfs tmpfs rw
37 30 0:7 / ${MOCK_ROOT}/ovl rw - overlay overlay rw,lowerdir=/a,upperdir=/b,workdir=/c
38 30 254:1 / ${MOCK_ROOT}extra rw,relatime - ext4 /dev/vda9 rw
39 30 254:65 / ${MOCK_ROOT}/home rw,relatime - kestrel /dev/vde1 rw
EOF

SWAPS="$TMP/swaps"
cat > "$SWAPS" <<EOF
Filename				Type		Size		Used		Priority
/dev/vda2                               partition	131068		0		-2
${MOCK_ROOT}/swapfile                   file		65536		0		-3
/host-swapfile                          file		65536		0		-4
${MOCK_ROOT}/gone\040swap (deleted)     file		4096		0		-5
EOF

out=$(PATH="$MOCKBIN:$PATH" GENFSTAB_MOUNTINFO="$MOUNTINFO" GENFSTAB_SWAPS="$SWAPS" \
	"$REPO_DIR/genfstab" -U "$MOCK_ROOT")

assert_contains "$out" "# /dev/vda1" "genfstab -U root comment"
assert_contains "$out" "UUID=11111111-2222-3333-4444-555555555555	/	ext4	rw,relatime	0 1" "genfstab -U root entry passno 1 and seclabel stripped"
assert_contains "$out" "UUID=BBBB-CCCC	/boot	vfat	rw,relatime,fmask=0022,dmask=0022	0 2" "genfstab -U boot vfat passno 2"
assert_contains "$out" "UUID=dddddddd-eeee-ffff-0000-111111111111	/data	btrfs	rw,relatime,space_cache=v2,subvol=/@data	0 0" "genfstab -U btrfs subvol passno 0 and subvolid stripped"
assert_contains "$out" "/dev/vdd1	/my\040dir	ext4	rw,relatime	0 2" "genfstab -U fallback to dev and space-escaped mountpoint"
assert_contains "$out" "UUID=eeeeeeee-ffff-0000-1111-222222222222	/home	kestrel	rw,relatime	0 2" "genfstab -U kestrel non-root passno 2"
assert_contains "$out" "/var/cache	/srv/cache	none	defaults,bind	0 0" "genfstab -U bind mount"
assert_contains "$out" "# /dev/vda2" "genfstab -U swap partition comment"
assert_contains "$out" "UUID=66666666-7777-8888-9999-aaaaaaaaaaaa	none	swap	defaults	0 0" "genfstab -U swap partition entry"
assert_contains "$out" "/swapfile	none	swap	defaults	0 0" "genfstab -U swapfile inside root stripped"
assert_not_contains "$out" "/host-swapfile" "genfstab -U excludes host swapfile"
assert_not_contains "$out" "gone" "genfstab -U excludes deleted swap"
assert_not_contains "$out" "seclabel" "genfstab -U strips seclabel"
assert_not_contains "$out" "subvolid=" "genfstab -U strips subvolid"
assert_not_contains "$out" "/proc" "genfstab -p excludes proc"
assert_not_contains "$out" "tmpfs" "genfstab -p excludes tmpfs"
assert_not_contains "$out" "overlay" "genfstab -p excludes non-block overlay"
assert_not_contains "$out" "/dev/vda9" "genfstab strictly matches root boundary"

# KestrelFS root passno 1 test
KFS_MOUNTINFO="$TMP/kfs-mountinfo"
cat > "$KFS_MOUNTINFO" <<EOF
30 20 254:65 / ${MOCK_ROOT} rw,relatime - kestrel /dev/vde1 rw
EOF
out_kfs=$(PATH="$MOCKBIN:$PATH" GENFSTAB_MOUNTINFO="$KFS_MOUNTINFO" GENFSTAB_SWAPS="$TMP/no-swaps" \
	"$REPO_DIR/genfstab" -U "$MOCK_ROOT")
assert_contains "$out_kfs" "UUID=eeeeeeee-ffff-0000-1111-222222222222	/	kestrel	rw,relatime	0 1" "genfstab -U kestrel root passno 1"

# -L test (label with space encoding)
out_l=$(PATH="$MOCKBIN:$PATH" GENFSTAB_MOUNTINFO="$MOUNTINFO" GENFSTAB_SWAPS="$SWAPS" \
	"$REPO_DIR/genfstab" -L "$MOCK_ROOT")
assert_contains "$out_l" "LABEL=curve-root	/	ext4" "genfstab -L root label"
assert_contains "$out_l" "LABEL=EFI\040SYSTEM	/boot	vfat" "genfstab -L encodes space in label"
assert_contains "$out_l" "LABEL=curve-swap	none	swap" "genfstab -L swap label"

# -t PARTUUID and PARTLABEL
out_pu=$(PATH="$MOCKBIN:$PATH" GENFSTAB_MOUNTINFO="$MOUNTINFO" GENFSTAB_SWAPS="$SWAPS" \
	"$REPO_DIR/genfstab" -t PARTUUID "$MOCK_ROOT")
assert_contains "$out_pu" "PARTUUID=aaaa0001-01	/	ext4" "genfstab -t PARTUUID"
out_pl=$(PATH="$MOCKBIN:$PATH" GENFSTAB_MOUNTINFO="$MOUNTINFO" GENFSTAB_SWAPS="$SWAPS" \
	"$REPO_DIR/genfstab" -t PARTLABEL "$MOCK_ROOT")
assert_contains "$out_pl" "PARTLABEL=root-part	/	ext4" "genfstab -t PARTLABEL"

# -P includes pseudofilesystems
out_p=$(PATH="$MOCKBIN:$PATH" GENFSTAB_MOUNTINFO="$MOUNTINFO" GENFSTAB_SWAPS="$SWAPS" \
	"$REPO_DIR/genfstab" -P "$MOCK_ROOT")
assert_contains "$out_p" "proc	/proc	proc	rw,nosuid,nodev,noexec	0 0" "genfstab -P includes proc"
assert_contains "$out_p" "tmpfs	/tmp	tmpfs	rw,nosuid,nodev	0 0" "genfstab -P includes tmpfs"

# -f filter test (both target-relative and root-prefixed)
out_f=$(PATH="$MOCKBIN:$PATH" GENFSTAB_MOUNTINFO="$MOUNTINFO" GENFSTAB_SWAPS="$SWAPS" \
	"$REPO_DIR/genfstab" -U -f /boot "$MOCK_ROOT")
assert_contains "$out_f" "/boot" "genfstab -f /boot includes /boot"
assert_not_contains "$out_f" "	/	ext4" "genfstab -f /boot excludes /"
assert_not_contains "$out_f" "swap" "genfstab -f /boot excludes unrelated swap"

out_f2=$(PATH="$MOCKBIN:$PATH" GENFSTAB_MOUNTINFO="$MOUNTINFO" GENFSTAB_SWAPS="$SWAPS" \
	"$REPO_DIR/genfstab" -U -f "${MOCK_ROOT}/data" "$MOCK_ROOT")
assert_contains "$out_f2" "/data" "genfstab -f <root>/data includes /data"
assert_not_contains "$out_f2" "/boot" "genfstab -f <root>/data excludes /boot"

if GENFSTAB_MOUNTINFO="$MOUNTINFO" "$REPO_DIR/genfstab" -t INVALID "$MOCK_ROOT" >/dev/null 2>&1; then
	fail "genfstab rejects invalid -t tag"
else
	pass "genfstab rejects invalid -t tag"
fi

# ---- 3. curvestrap unit tests with mock repoc/repoc-key ----

CS_LOG="$TMP/repoc.log"
CS_KEY_LOG="$TMP/repoc-key.log"
CS_MOCK="$TMP/cs-mockbin"
mkdir -p "$CS_MOCK"

cat > "$CS_MOCK/repoc" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$CS_LOG"
for _a in "\$@"; do
	if [ "\$_prev_si" = "1" ]; then
		case "\$_a" in
		curve-install-scripts)
			[ "\${MOCK_HAS_CIS:-1}" = "1" ] && exit 0
			exit 1
			;;
		kestrelfs)
			[ "\${MOCK_HAS_KFS:-1}" = "1" ] && exit 0
			exit 1
			;;
		*)
			exit 0
			;;
		esac
	fi
	if [ "\$_a" = "-Si" ]; then
		_prev_si=1
	else
		_prev_si=0
	fi
done
# Simulate filesystem package creating /etc/resolv.conf when installing filesystem
_root=""
_prev=""
for _a in "\$@"; do
	if [ "\$_prev" = "--root" ]; then
		_root=\$_a
	fi
	if [ "\$_a" = "filesystem" ] && [ -n "\$_root" ]; then
		mkdir -p "\$_root/etc"
		printf '# pkg filesystem resolv.conf\n' > "\$_root/etc/resolv.conf"
	fi
	_prev=\$_a
done
exit 0
EOF

cat > "$CS_MOCK/repoc-key" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$CS_KEY_LOG"
_root="/"
_prev=""
for _a in "\$@"; do
	if [ "\$_prev" = "-r" ]; then
		_root=\$_a
	fi
	_prev=\$_a
done
mkdir -p "\${_root%/}/etc/repoc.d/keyrings"
: > "\${_root%/}/etc/repoc.d/keyrings/curve.pub"
: > "\${_root%/}/etc/repoc.d/keyrings/curve-trusted"
: > "\${_root%/}/etc/repoc.d/keyrings/curve-revoked"
exit 0
EOF
chmod 0755 "$CS_MOCK/repoc" "$CS_MOCK/repoc-key"

CUSTOM_CONF="$TMP/iso-repoc.conf"
cat > "$CUSTOM_CONF" <<'EOF'
[options]
RootDir = /
DBPath = /var/lib/repoc
CacheDir = /var/cache/repoc/pkg
Architecture = x86_64
SigLevel = Required

[core]
Server = file:///mnt/iso/repo/$arch
EOF

# Test 3a: curvestrap -N -K -C <custom> <newroot> base linux
ROOT1="$TMP/root1"
mkdir -p "$ROOT1"
: > "$CS_LOG"
: > "$CS_KEY_LOG"
PATH="$CS_MOCK:$PATH" MOCK_HAS_CIS=1 MOCK_HAS_KFS=1 "$REPO_DIR/curvestrap" -N -K -C "$CUSTOM_CONF" "$ROOT1" base linux

repoc_calls=$(cat "$CS_LOG")
key_calls=$(cat "$CS_KEY_LOG")
assert_contains "$repoc_calls" "--root $ROOT1 -b $ROOT1/var/lib/repoc --cachedir $ROOT1/var/cache/repoc/pkg" "curvestrap passes --root, -b, and target cachedir"
assert_contains "$repoc_calls" "-Sy" "curvestrap refreshes sync DB"
assert_contains "$repoc_calls" "--noconfirm -S filesystem lovelibc" "curvestrap expands base with filesystem first"
assert_contains "$repoc_calls" "kestrelfs curve-install-scripts linux" "curvestrap includes kestrelfs, curve-install-scripts, and extra pkgs"
assert_contains "$key_calls" "--init -r $ROOT1" "curvestrap -K runs repoc-key --init"

target_conf=$(cat "$ROOT1/etc/repoc.conf")
assert_contains "$target_conf" "https://huggingface.co/datasets/buhflipexplode/curve-bin/resolve/main/packages/\$arch" "curvestrap default writes clean standalone repoc.conf"
assert_not_contains "$target_conf" "file:///mnt/iso" "curvestrap default does not leak live-ISO file:// URL"

# Verify target resolv.conf was NOT clobbered since filesystem created it
target_resolv=$(cat "$ROOT1/etc/resolv.conf")
assert_contains "$target_resolv" "# pkg filesystem resolv.conf" "curvestrap preserves target resolv.conf created by filesystem"

# Check directory modes
tmp_mode=$(stat -c '%a' "$ROOT1/tmp")
root_mode=$(stat -c '%a' "$ROOT1/root")
[ "$tmp_mode" = "1777" ] && pass "curvestrap tmp mode 1777" || fail "curvestrap tmp mode 1777 (got $tmp_mode)"
[ "$root_mode" = "750" ] && pass "curvestrap root mode 0750" || fail "curvestrap root mode 0750 (got $root_mode)"

# Test 3b: curvestrap -N -G -P -c -D -i -C <custom> <newroot> oksh (without curve-install-scripts in DB)
ROOT2="$TMP/root2"
mkdir -p "$ROOT2"
: > "$CS_LOG"
: > "$CS_KEY_LOG"
PATH="$CS_MOCK:$PATH" MOCK_HAS_CIS=0 MOCK_HAS_KFS=0 "$REPO_DIR/curvestrap" -NGPcDi -C "$CUSTOM_CONF" "$ROOT2" base

repoc_calls2=$(cat "$CS_LOG")
key_calls2=$(cat "$CS_KEY_LOG")
assert_contains "$repoc_calls2" "--cachedir /var/cache/repoc/pkg" "curvestrap -c uses host cache"
assert_contains "$repoc_calls2" "-dd -S filesystem" "curvestrap -D passes -dd and -i omits --noconfirm"
assert_not_contains "$repoc_calls2" "--noconfirm" "curvestrap -i omits --noconfirm"
assert_not_contains "$repoc_calls2" "curve-install-scripts -S" "curvestrap omits curve-install-scripts if absent from sync DB"
assert_not_contains "$repoc_calls2" "orsync curve-install-scripts" "curvestrap base omits curve-install-scripts when unavailable"
assert_not_contains "$repoc_calls2" "orsync kestrelfs" "curvestrap base omits kestrelfs when unavailable"
[ -z "$key_calls2" ] && pass "curvestrap -G skips repoc-key" || fail "curvestrap -G skips repoc-key"

target_conf2=$(cat "$ROOT2/etc/repoc.conf")
assert_contains "$target_conf2" "file:///mnt/iso/repo/\$arch" "curvestrap -P copies host config verbatim"

# Test 3c: curvestrap -N -M -U <newroot> <pkgfile>
ROOT3="$TMP/root3"
mkdir -p "$ROOT3"
FAKE_PKG="$TMP/demo-1.0-1-any.pkg.tar.zst"
: > "$FAKE_PKG"
: > "$CS_LOG"
PATH="$CS_MOCK:$PATH" "$REPO_DIR/curvestrap" -N -G -M -U -C "$CUSTOM_CONF" "$ROOT3" "$FAKE_PKG"
repoc_calls3=$(cat "$CS_LOG")
assert_contains "$repoc_calls3" "--noconfirm -U $FAKE_PKG" "curvestrap -U runs repoc -U"
assert_not_contains "$repoc_calls3" "-Sy" "curvestrap -U does not run -Sy"
[ ! -e "$ROOT3/etc/repoc.conf" ] && pass "curvestrap -M does not write repoc.conf" || fail "curvestrap -M does not write repoc.conf"
if [ -s /etc/resolv.conf ]; then
	[ -s "$ROOT3/etc/resolv.conf" ] && pass "curvestrap copies host resolv.conf when target lacks one" || fail "curvestrap copies host resolv.conf when target lacks one"
fi

# Test 3d: curvestrap base-devel and gui/desktop aliases
ROOT4="$TMP/root4"
mkdir -p "$ROOT4"
: > "$CS_LOG"
PATH="$CS_MOCK:$PATH" MOCK_HAS_CIS=1 MOCK_HAS_KFS=1 "$REPO_DIR/curvestrap" -N -G -M -C "$CUSTOM_CONF" "$ROOT4" base base-devel gui
repoc_calls4=$(cat "$CS_LOG")
assert_contains "$repoc_calls4" "clang" "curvestrap base-devel includes clang"
assert_contains "$repoc_calls4" "cmake" "curvestrap base-devel includes cmake"
assert_contains "$repoc_calls4" "bmake" "curvestrap base-devel includes bmake"
assert_contains "$repoc_calls4" "curvewm" "curvestrap gui includes curvewm"
assert_contains "$repoc_calls4" "yserver" "curvestrap gui includes yserver"
assert_contains "$repoc_calls4" "seatd" "curvestrap gui includes seatd"

# Conflicting flags
if "$REPO_DIR/curvestrap" -G -K "$ROOT1" >/dev/null 2>&1; then
	fail "curvestrap rejects -G -K"
else
	pass "curvestrap rejects -G -K"
fi
if "$REPO_DIR/curvestrap" -M -P "$ROOT1" >/dev/null 2>&1; then
	fail "curvestrap rejects -M -P"
else
	pass "curvestrap rejects -M -P"
fi

# ---- 4. curve-chroot unit tests ----

CR_LOG="$TMP/chroot.log"
CR_MOCK="$TMP/cr-mockbin"
mkdir -p "$CR_MOCK"

cat > "$CR_MOCK/chroot" <<EOF
#!/bin/sh
printf '%s\n' "\$*" > "$CR_LOG"
exit 0
EOF
chmod 0755 "$CR_MOCK/chroot"

CR_ROOT="$TMP/cr-root"
mkdir -p "$CR_ROOT/etc"
printf 'original-resolv\n' > "$CR_ROOT/etc/resolv.conf"

PATH="$CR_MOCK:$PATH" "$REPO_DIR/curve-chroot" "$CR_ROOT"
cr_call=$(cat "$CR_LOG")
assert_contains "$cr_call" "$CR_ROOT /bin/sh" "curve-chroot defaults to /bin/sh"
resolv_after=$(cat "$CR_ROOT/etc/resolv.conf")
assert_contains "$resolv_after" "original-resolv" "curve-chroot restores original resolv.conf on exit"

PATH="$CR_MOCK:$PATH" "$REPO_DIR/curve-chroot" -u nobody:users "$CR_ROOT" /usr/bin/id -a
cr_call_u=$(cat "$CR_LOG")
assert_contains "$cr_call_u" "$CR_ROOT /bin/sh -c" "curve-chroot -u invokes user-switch helper inside chroot"
assert_contains "$cr_call_u" "nobody:users /usr/bin/id -a" "curve-chroot -u passes user:group and command args"

if "$REPO_DIR/curve-chroot" "$TMP/does-not-exist" >/dev/null 2>&1; then
	fail "curve-chroot rejects non-existent directory"
else
	pass "curve-chroot rejects non-existent directory"
fi

# ---- 5. sv-enable / sv-disable unit tests ----

SV_ROOT="$TMP/svroot"
mkdir -p "$SV_ROOT/etc/sv/dhcpcd" "$SV_ROOT/etc/sv/seatd"
printf '#!/bin/sh\nexec dhcpcd -B\n' > "$SV_ROOT/etc/sv/dhcpcd/run"
printf '#!/bin/sh\nexec seatd\n' > "$SV_ROOT/etc/sv/seatd/run"
chmod 0755 "$SV_ROOT/etc/sv/dhcpcd/run" "$SV_ROOT/etc/sv/seatd/run"

"$REPO_DIR/sv-enable" -r "$SV_ROOT" dhcpcd seatd >/dev/null
[ -L "$SV_ROOT/etc/runit/runsvdir/default/dhcpcd" ] && pass "sv-enable creates dhcpcd symlink" || fail "sv-enable creates dhcpcd symlink"
[ -L "$SV_ROOT/etc/runit/runsvdir/default/seatd" ] && pass "sv-enable creates seatd symlink" || fail "sv-enable creates seatd symlink"
sv_list=$("$REPO_DIR/sv-enable" -r "$SV_ROOT" -l)
assert_contains "$sv_list" "dhcpcd" "sv-enable -l lists dhcpcd"
assert_contains "$sv_list" "seatd" "sv-enable -l lists seatd"
"$REPO_DIR/sv-disable" -r "$SV_ROOT" seatd >/dev/null
[ ! -e "$SV_ROOT/etc/runit/runsvdir/default/seatd" ] && [ ! -L "$SV_ROOT/etc/runit/runsvdir/default/seatd" ] && pass "sv-disable removes seatd symlink" || fail "sv-disable removes seatd symlink"
if "$REPO_DIR/sv-enable" -r "$SV_ROOT" nonexistent >/dev/null 2>&1; then
	fail "sv-enable rejects missing service"
else
	pass "sv-enable rejects missing service"
fi

# ---- 6. cfdisk GPT & MBR tests ----

CF_IMG="$TMP/disk.img"
truncate -s 64M "$CF_IMG"
"$REPO_DIR/cfdisk" --script "label gpt; new 16M efi; new 100% linux; write" "$CF_IMG"
cf_gpt=$("$REPO_DIR/cfdisk" -p "$CF_IMG")
assert_contains "$cf_gpt" "label gpt" "cfdisk writes valid GPT label"
assert_contains "$cf_gpt" "EFI System" "cfdisk creates GPT EFI System partition"
assert_contains "$cf_gpt" "Linux filesystem" "cfdisk creates GPT Linux filesystem partition"

"$REPO_DIR/cfdisk" --script "label dos; new 16M efi; boot 1; new 100% linux; write" "$CF_IMG"
cf_mbr=$("$REPO_DIR/cfdisk" -p "$CF_IMG")
assert_contains "$cf_mbr" "label dos" "cfdisk writes valid MBR label"
assert_contains "$cf_mbr" "*" "cfdisk sets MBR bootable flag"
assert_contains "$cf_mbr" "Linux filesystem" "cfdisk creates MBR Linux partition"

# ---- 7. curve-boot UEFI, BIOS & initramfs tests ----

CB_ROOT="$TMP/cbroot"
CB_EFI="$TMP/cbefi"
CB_EV="$TMP/efivars"
CB_SYS="$TMP/sysblock"
CB_BIN="$TMP/cbbin"
mkdir -p "$CB_ROOT/boot" "$CB_ROOT/usr/share/limine" "$CB_EFI/EFI/GRUB" "$CB_EV" "$CB_SYS/nvme0n1p1" "$CB_BIN"
printf 'FAKEKERNEL' > "$CB_ROOT/boot/vmlinuz-6.16.1-curve"
printf 'FAKEEFI' > "$CB_ROOT/usr/share/limine/BOOTX64.EFI"
printf 'FAKEBIOS' > "$CB_ROOT/usr/share/limine/limine-bios.sys"
printf 'HOSTGRUB' > "$CB_EFI/EFI/GRUB/grubx64.efi"
printf '1\n' > "$CB_SYS/nvme0n1p1/partition"
printf '2048\n' > "$CB_SYS/nvme0n1p1/start"
printf '204800\n' > "$CB_SYS/nvme0n1p1/size"
printf 'PARTUUID=12345678-1234-5678-9abc-def012345678\n' > "$CB_SYS/nvme0n1p1/uevent"

CB_MI="$TMP/cb-mountinfo"
cat > "$CB_MI" <<EOF
30 20 259:1 / ${CB_ROOT} rw,relatime - kestrel /dev/nvme1n1p2 rw
31 20 259:2 / ${CB_EFI} rw,relatime - vfat /dev/nvme0n1p1 rw
EOF

cat > "$CB_BIN/limine" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" > "${CB_LIMINE_LOG}"
exit 0
EOF
chmod 0755 "$CB_BIN/limine"

CURVE_BOOT_HELPER="$REPO_DIR/curve-boot-helper" \
CURVE_BOOT_MOUNTINFO="$CB_MI" \
CURVE_BOOT_EFIVARS="$CB_EV" \
CURVE_BOOT_SYSBLOCK="$CB_SYS" \
"$REPO_DIR/curve-boot" install --root "$CB_ROOT" --efi-directory "$CB_EFI" \
	--bootloader-id Curve --root-uuid 11111111-2222-3333-4444-555555555555 \
	--root-fstype kestrel >/dev/null

[ -f "$CB_EFI/EFI/Curve/BOOTX64.EFI" ] && pass "curve-boot installs Limine BOOTX64.EFI" || fail "curve-boot installs Limine BOOTX64.EFI"
[ -s "$CB_EFI/EFI/Curve/initramfs-6.16.1-curve.img" ] && pass "curve-boot generates initramfs in EFI dir" || fail "curve-boot generates initramfs in EFI dir"
[ -f "$CB_EFI/EFI/GRUB/grubx64.efi" ] && pass "curve-boot preserves existing host GRUB EFI" || fail "curve-boot preserves existing host GRUB EFI"
cb_lconf=$(cat "$CB_EFI/EFI/Curve/limine.conf")
assert_contains "$cb_lconf" "root=UUID=11111111-2222-3333-4444-555555555555 rootfstype=kestrel rw" "curve-boot writes KestrelFS UUID cmdline"
[ -s "$CB_EV/Boot0000-8be4df61-93ca-11d2-aa0d-00e098032b8c" ] && pass "curve-boot writes UEFI Boot0000 efivar" || fail "curve-boot writes UEFI Boot0000 efivar"
[ -s "$CB_EV/BootOrder-8be4df61-93ca-11d2-aa0d-00e098032b8c" ] && pass "curve-boot writes UEFI BootOrder efivar" || fail "curve-boot writes UEFI BootOrder efivar"

CB_LIMINE_LOG="$TMP/limine.log"
export CB_LIMINE_LOG
PATH="$CB_BIN:$PATH" \
CURVE_BOOT_HELPER="$REPO_DIR/curve-boot-helper" \
CURVE_BOOT_MOUNTINFO="$CB_MI" \
"$REPO_DIR/curve-boot" install --root "$CB_ROOT" --boot-directory "$CB_ROOT/boot" \
	--bios /dev/fakebios --root-uuid 11111111-2222-3333-4444-555555555555 \
	--root-fstype kestrel >/dev/null 2>&1
[ -f "$CB_ROOT/boot/limine/limine-bios.sys" ] && pass "curve-boot --bios installs limine-bios.sys" || fail "curve-boot --bios installs limine-bios.sys"
cb_blog=$(cat "$CB_LIMINE_LOG")
assert_contains "$cb_blog" "bios-install /dev/fakebios" "curve-boot --bios invokes limine bios-install"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
