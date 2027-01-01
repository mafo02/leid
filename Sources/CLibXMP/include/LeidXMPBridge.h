#ifndef LEID_XMP_BRIDGE_H
#define LEID_XMP_BRIDGE_H

#include <stddef.h>

typedef struct LeidXMPContext LeidXMPContext;

LeidXMPContext *leid_xmp_create(void);
void leid_xmp_destroy(LeidXMPContext *context);
int leid_xmp_load_memory(LeidXMPContext *context, const void *bytes, size_t length);
void leid_xmp_copy_metadata(const LeidXMPContext *context,
                            char *title, size_t title_capacity,
                            char *format, size_t format_capacity,
                            int *duration_ms, int *channels, int *patterns,
                            int *samples, int *instruments);
int leid_xmp_start(LeidXMPContext *context, int sample_rate);
void leid_xmp_end(LeidXMPContext *context);
int leid_xmp_render(LeidXMPContext *context, void *pcm, int byte_count);
int leid_xmp_seek(LeidXMPContext *context, int milliseconds);
int leid_xmp_position(const LeidXMPContext *context);

#endif
