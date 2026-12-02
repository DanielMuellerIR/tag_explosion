#ifndef TAGX_CXZSHIM_H
#define TAGX_CXZSHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct tagx_xz_decoder tagx_xz_decoder;
typedef enum {
    TAGX_XZ_CONTINUE,
    TAGX_XZ_END,
    TAGX_XZ_LIMIT,
    TAGX_XZ_INVALID
} tagx_xz_result;

tagx_xz_decoder *tagx_xz_create(uint64_t memory_limit);
void tagx_xz_destroy(tagx_xz_decoder *decoder);

tagx_xz_result tagx_xz_decode(tagx_xz_decoder *decoder,
    const uint8_t *input, size_t *input_size,
    uint8_t *output, size_t *output_size, bool finish);

#endif
