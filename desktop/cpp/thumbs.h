#pragma once
#include <cstdint>
#include "rust/cxx.h"

class QQmlApplicationEngine;

void kinora_register_thumbs(QQmlApplicationEngine &engine);
void kinora_set_thumb(int32_t w, int32_t h, int32_t stride, rust::Slice<const uint8_t> data);
void kinora_clear_thumb();
