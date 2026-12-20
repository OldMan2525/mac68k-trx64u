// S16: "New hard disk from template" (macse.cc op macse.new_hd_tpl). Pure functions, no Apple code of our own: the driver and the partition map come from the person's
// OWN working image (the template). The new image = the template's blocks before its Apple_HFS partition (driver descriptor map, partition map, driver partition, byte
// for byte), then zeros up to the new size; the DDM block count and the HFS partition entry are rewritten so the partition spans the rest of the new size. The Mac
// finds a driver + an empty volume and asks to initialize it. Layout facts: Inside Macintosh Devices (SCSI), block 0 'ER' = driver descriptor map (block size at 2,
// block count at 4), blocks 1.. 'PM' partition map entries (pmMapBlkCnt at 4, pmPyPartStart 8, pmPartBlkCnt 12, name 16, type 48, pmLgDataStart 80, pmDataCnt 84).
#ifndef COREAPP_MACSE_HDTPL_H
#define COREAPP_MACSE_HDTPL_H
#include <stdint.h>
#include <string.h>
#include <stdio.h>

#define HDT_BLK 512u
#define HDT_MAX_PREFIX 128u           // the most blocks before the HFS partition the template may have (64 KB, the app's buffer); Apple HD SC Setup images have 96
#define HDT_MIN_HFS 1024u             // the new HFS partition is at least 512 KB

static inline uint32_t hdt_be32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]; }
static inline void hdt_put32(uint8_t *p, uint32_t v) { p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v; }

// buf holds the template's first `avail` blocks (at least 2). On success 0, *prefix = the number of blocks to copy (= the HFS partition's start) and buf's block 0 and
// the HFS entry are patched for `new_blocks`; else 1 and the reason in msg.
static inline int hdtpl_apply(uint8_t *buf, uint32_t avail, uint64_t new_blocks, uint32_t *prefix, char *msg, int msglen)
{
    if (avail < 2 || buf[0] != 'E' || buf[1] != 'R' || ((buf[2] << 8) | buf[3]) != HDT_BLK) {
        snprintf(msg, msglen, "The template has no Apple driver descriptor (block 0 is not 'ER', 512 bytes/block): pick a hard disk image made by Apple HD SC Setup");
        return 1;
    }
    if (buf[HDT_BLK] != 'P' || buf[HDT_BLK + 1] != 'M') {
        snprintf(msg, msglen, "The template has no Apple partition map (block 1 is not 'PM')");
        return 1;
    }
    uint32_t nmap = hdt_be32(buf + HDT_BLK + 4);
    if (nmap == 0 || nmap > 64 || nmap + 1 > avail) {
        snprintf(msg, msglen, "The template's partition map is not usable (%u entries)", (unsigned)nmap);
        return 1;
    }
    int hfs = -1;
    uint32_t start = 0;
    for (uint32_t i = 0; i < nmap; i++) {
        uint8_t *e = buf + (1 + i) * HDT_BLK;
        if (e[0] != 'P' || e[1] != 'M') {
            snprintf(msg, msglen, "The template's partition map entry %u is damaged", (unsigned)(i + 1));
            return 1;
        }
        if (strncmp((const char *)e + 48, "Apple_HFS", 32) == 0 && hfs < 0) {
            hfs = (int)i;
            start = hdt_be32(e + 8);
        }
    }
    if (hfs < 0) {
        snprintf(msg, msglen, "The template has no Apple_HFS partition (initialize it once with HD SC Setup first)");
        return 1;
    }
    if (start < nmap + 1 || start > HDT_MAX_PREFIX || start > avail) {
        snprintf(msg, msglen, "The template's HFS partition starts at block %u: not a plain Apple disk layout", (unsigned)start);
        return 1;
    }
    for (uint32_t i = 0; i < nmap; i++) {               // nothing may live behind the start of the HFS partition except the HFS partition itself
        uint8_t *e = buf + (1 + i) * HDT_BLK;
        if ((int)i != hfs && hdt_be32(e + 8) >= start) {
            snprintf(msg, msglen, "The template has a partition behind its HFS volume: use a template with the HFS volume last");
            return 1;
        }
    }
    if (new_blocks < (uint64_t)start + HDT_MIN_HFS || new_blocks > 0xFFFFFFFFull) {
        snprintf(msg, msglen, "The new size is too small or too large for this template (HFS starts at block %u)", (unsigned)start);
        return 1;
    }
    uint32_t cnt = (uint32_t)(new_blocks - start);
    hdt_put32(buf + 4, (uint32_t)new_blocks);            // DDM: block count of the device
    for (uint32_t i = 0; i < nmap; i++) {
        uint8_t *e = buf + (1 + i) * HDT_BLK;
        if ((int)i == hfs) {
            hdt_put32(e + 12, cnt);                      // pmPartBlkCnt
            hdt_put32(e + 80, 0);                        // pmLgDataStart
            hdt_put32(e + 84, cnt);                      // pmDataCnt
        } else if (hdt_be32(e + 8) == 1 && strncmp((const char *)e + 48, "Apple_partition_map", 32) == 0) {
            // the map's own entry keeps its size (the template's)
        }
    }
    *prefix = start;
    return 0;
}
#endif
