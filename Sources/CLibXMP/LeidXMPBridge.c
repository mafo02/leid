#include "LeidXMPBridge.h"
#include <xmp.h>

#include <limits.h>
#include <stdlib.h>
#include <string.h>

struct LeidXMPContext {
    xmp_context player;
    int player_started;
    int sample_rate;
};

static void copy_text(char *destination, size_t capacity,
                      const char *source, size_t source_capacity)
{
    size_t length;

    if (destination == NULL || capacity == 0) {
        return;
    }
    destination[0] = '\0';
    if (source == NULL) {
        return;
    }

    length = 0;
    while (length < source_capacity && source[length] != '\0') {
        length++;
    }
    if (length >= capacity) {
        length = capacity - 1;
    }
    memcpy(destination, source, length);
    destination[length] = '\0';
}

LeidXMPContext *leid_xmp_create(void)
{
    LeidXMPContext *context = (LeidXMPContext *)calloc(1, sizeof(*context));
    if (context == NULL) {
        return NULL;
    }
    context->player = xmp_create_context();
    if (context->player == NULL) {
        free(context);
        return NULL;
    }
    return context;
}

void leid_xmp_end(LeidXMPContext *context)
{
    if (context != NULL && context->player_started) {
        xmp_end_player(context->player);
        context->player_started = 0;
    }
}

void leid_xmp_destroy(LeidXMPContext *context)
{
    if (context == NULL) {
        return;
    }
    leid_xmp_end(context);
    xmp_release_module(context->player);
    xmp_free_context(context->player);
    free(context);
}

int leid_xmp_load_memory(LeidXMPContext *context, const void *bytes, size_t length)
{
    if (context == NULL || context->player == NULL || bytes == NULL || length == 0 ||
        length > (size_t)LONG_MAX) {
        return XMP_ERROR_INVALID;
    }
    leid_xmp_end(context);
    xmp_release_module(context->player);
    return xmp_load_module_from_memory(context->player, bytes, (long)length);
}

void leid_xmp_copy_metadata(const LeidXMPContext *context,
                            char *title, size_t title_capacity,
                            char *format, size_t format_capacity,
                            int *duration_ms, int *channels, int *patterns,
                            int *samples, int *instruments)
{
    struct xmp_module_info info;
    const struct xmp_module *module;

    if (context == NULL || context->player == NULL) {
        return;
    }
    xmp_get_module_info(context->player, &info);
    module = info.mod;
    if (module == NULL) {
        return;
    }
    copy_text(title, title_capacity, module->name, sizeof(module->name));
    copy_text(format, format_capacity, module->type, sizeof(module->type));
    if (duration_ms != NULL) {
        *duration_ms = info.num_sequences > 0 && info.seq_data != NULL
            ? info.seq_data[0].duration : 0;
    }
    if (channels != NULL) *channels = module->chn;
    if (patterns != NULL) *patterns = module->pat;
    if (samples != NULL) *samples = module->smp;
    if (instruments != NULL) *instruments = module->ins;
}

int leid_xmp_start(LeidXMPContext *context, int sample_rate)
{
    int result;

    if (context == NULL || context->player == NULL || sample_rate < XMP_MIN_SRATE ||
        sample_rate > XMP_MAX_SRATE) {
        return XMP_ERROR_INVALID;
    }
    leid_xmp_end(context);
    result = xmp_start_player(context->player, sample_rate, 0);
    if (result == 0) {
        context->player_started = 1;
        context->sample_rate = sample_rate;
    }
    return result;
}

int leid_xmp_render(LeidXMPContext *context, void *pcm, int byte_count)
{
    if (context == NULL || !context->player_started || pcm == NULL || byte_count <= 0) {
        return -XMP_ERROR_STATE;
    }
    return xmp_play_buffer(context->player, pcm, byte_count, 0);
}

int leid_xmp_seek(LeidXMPContext *context, int milliseconds)
{
    int result;

    if (context == NULL || !context->player_started || milliseconds < 0) {
        return -XMP_ERROR_STATE;
    }
    result = xmp_seek_time(context->player, milliseconds);
    if (result == 0) {
        /* xmp_play_buffer retains a partially consumed PCM block internally.
         * Discard it so the next render starts at the newly selected position. */
        xmp_play_buffer(context->player, NULL, 0, 0);
    }
    return result;
}

int leid_xmp_position(const LeidXMPContext *context)
{
    struct xmp_frame_info frame;
    if (context == NULL || !context->player_started) {
        return 0;
    }
    xmp_get_frame_info(context->player, &frame);
    return frame.time;
}
