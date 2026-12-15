// PDF pages for the engine's Office render stand-in (pdf.c), registered by
// image.c on the same `dsh_image` binding.
#pragma once
#include <node_api.h>

napi_value dsh_pdf_info(napi_env env, napi_callback_info info);
napi_value dsh_pdf_page(napi_env env, napi_callback_info info);
