#ifndef TINYASR_SHIM_H
#define TINYASR_SHIM_H

#include "TinyASRLibrary.h"

typedef struct TinylidModel TinylidModel;

TinylidModel *tinylid_load(const uint8_t *, size_t);
void tinylid_free(TinylidModel *);
uint32_t tinylid_num_languages(const TinylidModel *);
const char *tinylid_language(const TinylidModel *, uint32_t);
int32_t tinylid_predict(const TinylidModel *, const float *, size_t, uint32_t, int32_t, float *);

void tinyasr_use_dispatch(tinyasr_models *models, uint32_t threads);

#endif
