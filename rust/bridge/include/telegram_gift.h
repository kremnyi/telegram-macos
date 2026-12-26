#ifndef TELEGRAM_GIFT_H
#define TELEGRAM_GIFT_H

#include "telegram_bridge.h"

#define TELEGRAM_GIFT_MAX_SIDE 4096.0
#define TELEGRAM_GIFT_MAX_PIXELS 8388608.0

uint32_t telegram_gift_background(const double *_Nonnull numbers, size_t count, const uint8_t *_Nonnull alpha, size_t alpha_length,
                                  uint32_t glyph_width, uint32_t glyph_height, uint8_t *_Nonnull bgra, size_t length);

#endif
