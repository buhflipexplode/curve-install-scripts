/* SPDX-License-Identifier: 0BSD */
/*
 * curve-boot-helper - newc cpio packager and UEFI efivarfs BootXXXX writer.
 * Copyright (C) 2026 buhflipexplode <buhflipexplode@proton.me>
 */
#define _POSIX_C_SOURCE 200809L
#define _DEFAULT_SOURCE

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <linux/fs.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

#define EFI_GLOBAL_GUID "8be4df61-93ca-11d2-aa0d-00e098032b8c"
#define EFIVAR_ATTR_NV_BS_RT 0x00000007U
#define LOAD_OPTION_ACTIVE 0x00000001U

/* --- newc (070701) cpio generator --- */

static uint32_t g_ino = 1;

static int write_all_fd(int fd, const void *buf, size_t len)
{
	const uint8_t *p = (const uint8_t *)buf;
	while (len > 0) {
		ssize_t n = write(fd, p, len);
		if (n <= 0) return -1;
		p += n;
		len -= (size_t)n;
	}
	return 0;
}

static int cpio_emit(int outfd, const char *name, const struct stat *st,
                     const void *data, size_t dlen)
{
	char hdr[111];
	size_t nlen = strlen(name) + 1;
	uint32_t maj = st ? major(st->st_rdev) : 0;
	uint32_t min = st ? minor(st->st_rdev) : 0;
	uint32_t mode = st ? (uint32_t)st->st_mode : 0;
	uint32_t nlink = st ? (uint32_t)st->st_nlink : 1;
	static const uint8_t zeros[4] = {0, 0, 0, 0};

	snprintf(hdr, sizeof(hdr),
		 "070701%08x%08x%08x%08x%08x%08x%08x%08x%08x%08x%08x%08x%08x",
		 g_ino++, mode, 0U, 0U, nlink, 0U, (uint32_t)dlen,
		 0U, 0U, maj, min, (uint32_t)nlen, 0U);
	if (write_all_fd(outfd, hdr, 110) != 0) return -1;
	if (write_all_fd(outfd, name, nlen) != 0) return -1;
	size_t pad = (4 - ((110 + nlen) % 4)) % 4;
	if (pad && write_all_fd(outfd, zeros, pad) != 0) return -1;
	if (dlen > 0) {
		if (write_all_fd(outfd, data, dlen) != 0) return -1;
		size_t dpad = (4 - (dlen % 4)) % 4;
		if (dpad && write_all_fd(outfd, zeros, dpad) != 0) return -1;
	}
	return 0;
}

static int cmp_names(const void *a, const void *b)
{
	return strcmp(*(const char *const *)a, *(const char *const *)b);
}

static int cpio_walk(int outfd, const char *root, const char *rel)
{
	char full[4096];
	if (*rel) snprintf(full, sizeof(full), "%s/%s", root, rel);
	else snprintf(full, sizeof(full), "%s", root);

	DIR *dp = opendir(full);
	if (!dp) return -1;
	char **names = NULL;
	size_t n = 0;
	struct dirent *de;
	while ((de = readdir(dp)) != NULL) {
		if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, "..")) continue;
		names = realloc(names, (n + 1) * sizeof(*names));
		if (!names) { closedir(dp); return -1; }
		names[n++] = strdup(de->d_name);
	}
	closedir(dp);
	if (n > 1) qsort(names, n, sizeof(*names), cmp_names);

	int rc = 0;
	for (size_t i = 0; i < n && rc == 0; i++) {
		char subrel[4096], subfull[4096];
		if (*rel) snprintf(subrel, sizeof(subrel), "%s/%s", rel, names[i]);
		else snprintf(subrel, sizeof(subrel), "%s", names[i]);
		snprintf(subfull, sizeof(subfull), "%s/%s", root, subrel);

		struct stat st;
		if (lstat(subfull, &st) != 0) { rc = -1; break; }
		if (S_ISDIR(st.st_mode)) {
			rc = cpio_emit(outfd, subrel, &st, NULL, 0);
			if (rc == 0) rc = cpio_walk(outfd, root, subrel);
		} else if (S_ISLNK(st.st_mode)) {
			char target[4096];
			ssize_t tl = readlink(subfull, target, sizeof(target) - 1);
			if (tl < 0) { rc = -1; break; }
			rc = cpio_emit(outfd, subrel, &st, target, (size_t)tl);
		} else if (S_ISREG(st.st_mode)) {
			size_t fsz = (size_t)st.st_size;
			uint8_t *buf = fsz ? malloc(fsz) : NULL;
			if (fsz && !buf) { rc = -1; break; }
			if (fsz) {
				int infd = open(subfull, O_RDONLY);
				if (infd < 0) { free(buf); rc = -1; break; }
				size_t got = 0;
				while (got < fsz) {
					ssize_t r = read(infd, buf + got, fsz - got);
					if (r <= 0) { rc = -1; break; }
					got += (size_t)r;
				}
				close(infd);
			}
			if (rc == 0) rc = cpio_emit(outfd, subrel, &st, buf, fsz);
			free(buf);
		} else {
			rc = cpio_emit(outfd, subrel, &st, NULL, 0);
		}
	}
	for (size_t i = 0; i < n; i++) free(names[i]);
	free(names);
	return rc;
}

static int cmd_cpio(const char *rootdir, const char *outpath)
{
	int fd = (!strcmp(outpath, "-")) ? STDOUT_FILENO :
		 open(outpath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	if (fd < 0) {
		fprintf(stderr, "curve-boot-helper: cannot open %s: %s\n", outpath, strerror(errno));
		return 1;
	}
	int rc = cpio_walk(fd, rootdir, "");
	if (rc == 0) rc = cpio_emit(fd, "TRAILER!!!", NULL, NULL, 0);
	if (fd != STDOUT_FILENO) close(fd);
	if (rc != 0) {
		fprintf(stderr, "curve-boot-helper: cpio generation failed\n");
		return 1;
	}
	return 0;
}

/* --- UEFI efivarfs BootXXXX + BootOrder writer --- */

static void wr_le16(uint8_t *p, uint16_t v)
{
	p[0] = (uint8_t)(v & 0xFF);
	p[1] = (uint8_t)((v >> 8) & 0xFF);
}

static void wr_le32(uint8_t *p, uint32_t v)
{
	p[0] = (uint8_t)(v & 0xFF);
	p[1] = (uint8_t)((v >> 8) & 0xFF);
	p[2] = (uint8_t)((v >> 16) & 0xFF);
	p[3] = (uint8_t)((v >> 24) & 0xFF);
}

static void wr_le64(uint8_t *p, uint64_t v)
{
	wr_le32(p, (uint32_t)(v & 0xFFFFFFFFULL));
	wr_le32(p + 4, (uint32_t)(v >> 32));
}

static uint16_t rd_le16(const uint8_t *p)
{
	return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static int parse_guid_to_gpt(const char *s, uint8_t out[16])
{
	unsigned d1, d2, d3, d4[8];
	if (sscanf(s, "%8x-%4x-%4x-%2x%2x-%2x%2x%2x%2x%2x%2x",
		   &d1, &d2, &d3, &d4[0], &d4[1], &d4[2], &d4[3],
		   &d4[4], &d4[5], &d4[6], &d4[7]) != 11)
		return -1;
	wr_le32(out, d1);
	wr_le16(out + 4, (uint16_t)d2);
	wr_le16(out + 6, (uint16_t)d3);
	for (int i = 0; i < 8; i++) out[8 + i] = (uint8_t)d4[i];
	return 0;
}

static int write_efivar_file(const char *path, const uint8_t *payload, size_t plen)
{
	/* Clear immutable flag if file already exists in efivarfs */
	int fd = open(path, O_RDONLY);
	if (fd >= 0) {
		unsigned int flags = 0;
		if (ioctl(fd, FS_IOC_GETFLAGS, &flags) == 0 && (flags & FS_IMMUTABLE_FL)) {
			flags &= ~FS_IMMUTABLE_FL;
			ioctl(fd, FS_IOC_SETFLAGS, &flags);
		}
		close(fd);
	}

	uint8_t *buf = malloc(4 + plen);
	if (!buf) return -1;
	wr_le32(buf, EFIVAR_ATTR_NV_BS_RT);
	memcpy(buf + 4, payload, plen);

	fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	if (fd < 0) { free(buf); return -1; }
	ssize_t n = write(fd, buf, 4 + plen);
	close(fd);
	free(buf);
	return (n == (ssize_t)(4 + plen)) ? 0 : -1;
}

static int efivar_desc_matches(const char *path, const char *label)
{
	int fd = open(path, O_RDONLY);
	if (fd < 0) return 0;
	uint8_t buf[1024];
	ssize_t n = read(fd, buf, sizeof(buf));
	close(fd);
	if (n < 12) return 0;
	/* Bytes 0..3: efivar attrs; 4..7: load option attrs; 8..9: fp len; 10..: UTF-16LE desc */
	size_t llen = strlen(label);
	if ((size_t)n < 10 + (llen + 1) * 2) return 0;
	for (size_t i = 0; i <= llen; i++) {
		uint16_t w = rd_le16(buf + 10 + i * 2);
		if (w != (uint16_t)(unsigned char)label[i]) return 0;
	}
	return 1;
}

static int cmd_efivar(int argc, char **argv)
{
	/* curve-boot-helper efivar <efivars-dir> <partnum> <start_lba> <size_lba> <partuuid> <efi_path> <label> */
	if (argc != 7) {
		fprintf(stderr, "usage: curve-boot-helper efivar <efivars_dir> <partnum> <start_lba> <size_lba> <partuuid> <efi_path> <label>\n");
		return 2;
	}
	const char *efivars = argv[0];
	uint32_t partnum = (uint32_t)strtoul(argv[1], NULL, 10);
	uint64_t start_lba = strtoull(argv[2], NULL, 10);
	uint64_t size_lba = strtoull(argv[3], NULL, 10);
	const char *partuuid = argv[4];
	const char *efi_path = argv[5];
	const char *label = argv[6];

	uint8_t gpt_guid[16];
	if (parse_guid_to_gpt(partuuid, gpt_guid) != 0) {
		fprintf(stderr, "curve-boot-helper: invalid PARTUUID: %s\n", partuuid);
		return 1;
	}

	/* Build FilePathList: HARDDRIVE_DEVICE_PATH (42B) + FILEPATH_DEVICE_PATH + END (4B) */
	size_t plen = strlen(efi_path);
	uint16_t fp_node_len = (uint16_t)(4 + (plen + 1) * 2);
	uint16_t fplist_len = (uint16_t)(42 + fp_node_len + 4);
	size_t desc_bytes = (strlen(label) + 1) * 2;
	size_t opt_len = 4 + 2 + desc_bytes + fplist_len;
	uint8_t *opt = calloc(1, opt_len);
	if (!opt) return 1;

	size_t off = 0;
	wr_le32(opt + off, LOAD_OPTION_ACTIVE); off += 4;
	wr_le16(opt + off, fplist_len); off += 2;
	for (size_t i = 0; i <= strlen(label); i++) {
		wr_le16(opt + off, (uint16_t)(unsigned char)label[i]);
		off += 2;
	}

	/* HARDDRIVE_DEVICE_PATH (type 4, subtype 1, len 42) */
	opt[off + 0] = 0x04;
	opt[off + 1] = 0x01;
	wr_le16(opt + off + 2, 42);
	wr_le32(opt + off + 4, partnum);
	wr_le64(opt + off + 8, start_lba);
	wr_le64(opt + off + 16, size_lba);
	memcpy(opt + off + 24, gpt_guid, 16);
	opt[off + 40] = 0x02; /* MBR_TYPE_EFI_PARTITION_TABLE_HEADER (GPT) */
	opt[off + 41] = 0x02; /* SIGNATURE_TYPE_GUID */
	off += 42;

	/* FILEPATH_DEVICE_PATH (type 4, subtype 4) with backslashes */
	opt[off + 0] = 0x04;
	opt[off + 1] = 0x04;
	wr_le16(opt + off + 2, fp_node_len);
	off += 4;
	for (size_t i = 0; i <= plen; i++) {
		char ch = efi_path[i];
		if (ch == '/') ch = '\\';
		wr_le16(opt + off, (uint16_t)(unsigned char)ch);
		off += 2;
	}

	/* END_DEVICE_PATH (type 0x7F, subtype 0xFF, len 4) */
	opt[off + 0] = 0x7F;
	opt[off + 1] = 0xFF;
	wr_le16(opt + off + 2, 4);

	/* Reuse existing BootXXXX matching label, or pick first free slot */
	int chosen = -1;
	char varpath[512];
	for (int i = 0; i < 0x1000; i++) {
		snprintf(varpath, sizeof(varpath), "%s/Boot%04X-%s", efivars, i, EFI_GLOBAL_GUID);
		if (access(varpath, F_OK) == 0) {
			if (efivar_desc_matches(varpath, label)) {
				chosen = i;
				break;
			}
		} else if (chosen < 0) {
			chosen = i;
		}
	}
	if (chosen < 0) {
		fprintf(stderr, "curve-boot-helper: no free BootXXXX slot\n");
		free(opt);
		return 1;
	}

	snprintf(varpath, sizeof(varpath), "%s/Boot%04X-%s", efivars, chosen, EFI_GLOBAL_GUID);
	if (write_efivar_file(varpath, opt, opt_len) != 0) {
		fprintf(stderr, "curve-boot-helper: failed writing %s: %s\n", varpath, strerror(errno));
		free(opt);
		return 1;
	}
	free(opt);

	/* Update BootOrder: prepend chosen without losing existing entries */
	char orderpath[512];
	snprintf(orderpath, sizeof(orderpath), "%s/BootOrder-%s", efivars, EFI_GLOBAL_GUID);
	uint16_t order[512];
	size_t norder = 0;
	order[norder++] = (uint16_t)chosen;

	int ofd = open(orderpath, O_RDONLY);
	if (ofd >= 0) {
		uint8_t obuf[1028];
		ssize_t on = read(ofd, obuf, sizeof(obuf));
		close(ofd);
		if (on > 4) {
			for (ssize_t p = 4; p + 2 <= on && norder < 512; p += 2) {
				uint16_t v = rd_le16(obuf + p);
				if (v != (uint16_t)chosen) order[norder++] = v;
			}
		}
	}
	uint8_t outorder[1024];
	for (size_t i = 0; i < norder; i++) wr_le16(outorder + i * 2, order[i]);
	if (write_efivar_file(orderpath, outorder, norder * 2) != 0) {
		fprintf(stderr, "curve-boot-helper: failed updating %s: %s\n", orderpath, strerror(errno));
		return 1;
	}
	printf("Boot%04X\n", chosen);
	return 0;
}

int main(int argc, char **argv)
{
	if (argc >= 4 && !strcmp(argv[1], "cpio"))
		return cmd_cpio(argv[2], argv[3]);
	if (argc >= 2 && !strcmp(argv[1], "efivar"))
		return cmd_efivar(argc - 2, argv + 2);
	fprintf(stderr, "usage: curve-boot-helper cpio <rootdir> <out.cpio> | efivar ...\n");
	return 2;
}
