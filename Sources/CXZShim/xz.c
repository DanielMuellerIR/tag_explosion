#include "cxzshim.h"
#include <stdlib.h>

#ifdef __APPLE__
// Das Apple-SDK enthält das System-lib, aber keine öffentlichen liblzma-Header.
// ABI nach XZ Utils 5.4.4, src/liblzma/api/lzma/{base,container}.h (Public Domain).
typedef struct {
    const uint8_t *next_in;
    size_t avail_in;
    uint64_t total_in;
    uint8_t *next_out;
    size_t avail_out;
    uint64_t total_out;
    const struct lzma_allocator *allocator;
    struct lzma_internal_s *internal;
    void *reserved_ptr1, *reserved_ptr2, *reserved_ptr3, *reserved_ptr4;
    uint64_t seek_pos, reserved_int2;
    size_t reserved_int3, reserved_int4;
    int reserved_enum1, reserved_enum2;
} lzma_stream;

typedef enum {
    LZMA_OK = 0,
    LZMA_STREAM_END = 1,
    LZMA_MEM_ERROR = 5,
    LZMA_MEMLIMIT_ERROR = 6
} lzma_ret;

typedef enum { LZMA_RUN = 0, LZMA_FINISH = 3 } lzma_action;

extern lzma_ret lzma_stream_decoder(lzma_stream *, uint64_t, uint32_t);
extern lzma_ret lzma_code(lzma_stream *, lzma_action);
extern void lzma_end(lzma_stream *);

#define LZMA_TELL_NO_CHECK UINT32_C(0x01)
#define LZMA_TELL_UNSUPPORTED_CHECK UINT32_C(0x02)
#define LZMA_CONCATENATED UINT32_C(0x08)
#else
#include <lzma.h>
#endif

struct tagx_xz_decoder { lzma_stream stream; };

tagx_xz_decoder *tagx_xz_create(uint64_t memory_limit) {
    tagx_xz_decoder *decoder = malloc(sizeof(*decoder));
    if (decoder == NULL) return NULL;
    *decoder = (tagx_xz_decoder){0};
    uint32_t flags = LZMA_CONCATENATED | LZMA_TELL_NO_CHECK | LZMA_TELL_UNSUPPORTED_CHECK;
    if (lzma_stream_decoder(&decoder->stream, memory_limit, flags) != LZMA_OK) {
        tagx_xz_destroy(decoder);
        return NULL;
    }
    return decoder;
}

void tagx_xz_destroy(tagx_xz_decoder *decoder) {
    lzma_end(&decoder->stream);
    free(decoder);
}

tagx_xz_result tagx_xz_decode(tagx_xz_decoder *decoder,
    const uint8_t *input, size_t *input_size,
    uint8_t *output, size_t *output_size, bool finish) {
    lzma_stream *stream = &decoder->stream;
    stream->next_in = input;
    stream->avail_in = *input_size;
    stream->next_out = output;
    stream->avail_out = *output_size;
    lzma_ret result = lzma_code(stream, finish ? LZMA_FINISH : LZMA_RUN);
    *input_size -= stream->avail_in;
    *output_size -= stream->avail_out;
    stream->next_in = NULL;
    stream->next_out = NULL;
    switch (result) {
        case LZMA_OK: return TAGX_XZ_CONTINUE;
        case LZMA_STREAM_END: return TAGX_XZ_END;
        case LZMA_MEM_ERROR:
        case LZMA_MEMLIMIT_ERROR: return TAGX_XZ_LIMIT;
        default: return TAGX_XZ_INVALID;
    }
}
