// C interface of fk-engine. Keep in step with src/lib.rs (mod ffi).
#ifndef FK_ENGINE_H
#define FK_ENGINE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct FKEngine FKEngine;

typedef struct {
    float x, y;            // centre
    float width, height;
    uint8_t letter;        // 0-25 for a-z, 255 for keys that keep their exact shape
} FKKey;

// Languages: 0 auto, 1 English, 2 Kiswahili
FKEngine *_Nonnull fk_engine_new(void);
void fk_engine_free(FKEngine *_Nullable engine);
bool fk_engine_load(FKEngine *_Nullable engine, uint8_t language, const uint8_t *_Nullable data, size_t length);
void fk_set_language(FKEngine *_Nullable engine, uint8_t language);
bool fk_next_letters(const FKEngine *_Nullable engine, const uint8_t *_Nullable utf8, size_t length, float *_Nonnull out27);
size_t fk_complete(const FKEngine *_Nullable engine, const uint8_t *_Nullable utf8, size_t length,
                   size_t limit, uint8_t *_Nonnull out, size_t capacity);
void fk_learn(FKEngine *_Nullable engine, const uint8_t *_Nullable utf8, size_t length, uint32_t count);
void fk_forget_all(FKEngine *_Nullable engine);
size_t fk_resolve_key(float x, float y, const FKKey *_Nonnull keys, size_t count, size_t touched,
                      const float *_Nonnull probabilities27, float strength);

#endif
