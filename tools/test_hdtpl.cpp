// S16 workspace/VM test of coreapp/macse_hdtpl.h with a working Mac hard disk image (never committed): test_hdtpl <template> <out> <new MB>
// Writes prefix blocks + zeros, then checks DDM / partition map of the output.
#include "../coreapp/macse_hdtpl.h"
#include <stdlib.h>
int main(int argc, char **argv)
{
    if (argc != 4) return 2;
    FILE *f = fopen(argv[1], "rb");
    static uint8_t buf[HDT_MAX_PREFIX * HDT_BLK];
    size_t n = fread(buf, 1, sizeof(buf), f) / HDT_BLK;
    fclose(f);
    uint64_t nb = (uint64_t)atoi(argv[3]) * 2048;
    char msg[200]; uint32_t pre = 0;
    if (hdtpl_apply(buf, (uint32_t)n, nb, &pre, msg, sizeof(msg))) { printf("REFUSED: %s\n", msg); return 1; }
    FILE *o = fopen(argv[2], "wb");
    fwrite(buf, HDT_BLK, pre, o);
    static uint8_t z[HDT_BLK];
    for (uint64_t b = pre; b < nb; b++) fwrite(z, 1, HDT_BLK, o);
    fclose(o);
    printf("prefix %u blocks, total %llu blocks, DDM count %u, hfs count %u\n", pre, (unsigned long long)nb, hdt_be32(buf + 4), hdt_be32(buf + 3 * HDT_BLK + 12));
    return 0;
}
