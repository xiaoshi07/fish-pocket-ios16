// process._linkedBinding('dsh_root'): what Node cannot do for itself here.
// - real / virtual: the few Node entry points libc cannot reach get real paths
//   from here (engine/runtime/real-paths.mjs), so the mapping lives in one place
//   and no real path has to sit in the engine's environment.
// - dup: Node has no dup(), and the emulated child processes need one to keep
//   the descriptors a caller hands them and then closes
//   (engine/runtime/child-process.mjs). Opening /dev/fd/N does it on a Mac; the
//   iOS sandbox refuses that.
#include "root.h"

#include <errno.h>
#include <limits.h>
#include <node_api.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static napi_value convert(napi_env env, napi_callback_info info, int (*map)(const char *, char *, size_t)) {
  size_t count = 1;
  napi_value argument, result = NULL;
  char path[PATH_MAX], mapped[PATH_MAX];
  size_t length;
  if (napi_get_cb_info(env, info, &count, &argument, NULL, NULL) != napi_ok || count != 1) return NULL;
  if (napi_get_value_string_utf8(env, argument, path, sizeof path, &length) != napi_ok) return NULL;
  if (map(path, mapped, sizeof mapped) != 0) {
    napi_throw_error(env, "ENAMETOOLONG", "path too long");
    return NULL;
  }
  napi_create_string_utf8(env, mapped, NAPI_AUTO_LENGTH, &result);
  return result;
}

static napi_value real(napi_env env, napi_callback_info info) { return convert(env, info, dsh_root_real); }
static napi_value engine(napi_env env, napi_callback_info info) { return convert(env, info, dsh_root_virtual); }

/** dup(fd): a new descriptor for what `fd` refers to. */
static napi_value duplicate(napi_env env, napi_callback_info info) {
  size_t count = 1;
  napi_value argument, result = NULL;
  int32_t fd;
  if (napi_get_cb_info(env, info, &count, &argument, NULL, NULL) != napi_ok || count != 1) return NULL;
  if (napi_get_value_int32(env, argument, &fd) != napi_ok) return NULL;
  int copy = dup(fd);
  if (copy < 0) {
    napi_throw_error(env, NULL, strerror(errno));
    return NULL;
  }
  napi_create_int32(env, copy, &result);
  return result;
}

static napi_value init(napi_env env, napi_value exports) {
  const napi_property_descriptor properties[] = {
    {"real", NULL, real, NULL, NULL, NULL, napi_enumerable, NULL},
    {"virtual", NULL, engine, NULL, NULL, NULL, napi_enumerable, NULL},
    {"dup", NULL, duplicate, NULL, NULL, NULL, napi_enumerable, NULL},
  };
  napi_define_properties(env, exports, sizeof properties / sizeof *properties, properties);
  return exports;
}

static napi_module module = {.nm_version = 1, .nm_register_func = init, .nm_modname = "dsh_root"};
// Registered at load: process._linkedBinding('dsh_root') from any thread's environment.
__attribute__((constructor)) static void registerModule(void) { napi_module_register(&module); }
