#pragma once
// OpenSSL 3 provider for DTLS client authentication. Only the public point is
// imported. The platform owns the signing key and hashes the handshake itself.
#include <openssl/core_dispatch.h>
#include <openssl/core_names.h>
#include <openssl/evp.h>
#include <openssl/params.h>
#include <openssl/provider.h>
#include <array>
#include <cstring>
#include <memory>
#include <new>
#include <stdexcept>
#include <span>

namespace platform_key {
using Point = std::array<unsigned char, 65>;
struct Signer {
  Point point{};
  virtual size_t sign(std::span<const unsigned char>, std::span<unsigned char>) noexcept = 0;
  virtual ~Signer() = default;
};

// Each JNI transfer and its synchronous handshake run on one thread. Renewal
// uses a different thread. Never retain a Java local reference in an EVP key.
inline thread_local Signer* active = nullptr;
struct Binding {
  explicit Binding(Signer& signer) {
    if (active) throw std::runtime_error("nested platform signer");
    active = &signer;
  }
  ~Binding() { active = nullptr; }
  Binding(const Binding&) = delete;
  Binding& operator=(const Binding&) = delete;
};

struct Key {
  Point point{};
  bool signing = false;
};
inline void* create(void*) { return new(std::nothrow) Key; }
inline void destroy(void* key) { delete static_cast<Key*>(key); }
inline int has(const void* key, int selection) {
  auto& k = *static_cast<const Key*>(key);
  return k.point[0] == 4 && (!(selection & OSSL_KEYMGMT_SELECT_PRIVATE_KEY) || k.signing);
}
inline int match(const void* a, const void* b, int selection) {
  return has(a, selection) && has(b, selection) &&
         static_cast<const Key*>(a)->point == static_cast<const Key*>(b)->point;
}
inline const OSSL_PARAM* types(int) {
  static const OSSL_PARAM list[] = {
    OSSL_PARAM_utf8_string(OSSL_PKEY_PARAM_GROUP_NAME, nullptr, 0),
    OSSL_PARAM_octet_string(OSSL_PKEY_PARAM_PUB_KEY, nullptr, 0), OSSL_PARAM_END};
  return list;
}
inline int import_key(void* key, int selection, const OSSL_PARAM params[]) {
  auto* group = OSSL_PARAM_locate_const(params, OSSL_PKEY_PARAM_GROUP_NAME);
  auto* pub = OSSL_PARAM_locate_const(params, OSSL_PKEY_PARAM_PUB_KEY);
  const char* curve = nullptr;
  if (!group || !OSSL_PARAM_get_utf8_string_ptr(group, &curve) || !curve ||
      std::strcmp(curve, "prime256v1") || !pub || pub->data_type != OSSL_PARAM_OCTET_STRING ||
      !pub->data || pub->data_size != 65 || OSSL_PARAM_locate_const(params, OSSL_PKEY_PARAM_PRIV_KEY))
    return 0;
  Key next;
  std::memcpy(next.point.data(), pub->data, 65);
  next.signing = (selection & OSSL_KEYMGMT_SELECT_PRIVATE_KEY) != 0;
  if (next.point[0] != 4 || (next.signing && (!active || active->point != next.point))) return 0;
  *static_cast<Key*>(key) = next;
  return 1;
}
inline int export_key(void* key, int selection, OSSL_CALLBACK* cb, void* arg) {
  if (selection & OSSL_KEYMGMT_SELECT_PRIVATE_KEY) return 0;
  auto& k = *static_cast<Key*>(key);
  char group[] = "prime256v1";
  OSSL_PARAM params[] = {OSSL_PARAM_construct_utf8_string(OSSL_PKEY_PARAM_GROUP_NAME, group, 0),
    OSSL_PARAM_construct_octet_string(OSSL_PKEY_PARAM_PUB_KEY, k.point.data(), k.point.size()),
    OSSL_PARAM_construct_end()};
  return cb(params, arg);
}
inline const OSSL_PARAM* gettable(void*) {
  static const OSSL_PARAM list[] = {
    OSSL_PARAM_int(OSSL_PKEY_PARAM_BITS, nullptr),
    OSSL_PARAM_int(OSSL_PKEY_PARAM_SECURITY_BITS, nullptr),
    OSSL_PARAM_int(OSSL_PKEY_PARAM_MAX_SIZE, nullptr),
    OSSL_PARAM_utf8_string(OSSL_PKEY_PARAM_DEFAULT_DIGEST, nullptr, 0),
    OSSL_PARAM_utf8_string(OSSL_PKEY_PARAM_GROUP_NAME, nullptr, 0),
    OSSL_PARAM_octet_string(OSSL_PKEY_PARAM_ENCODED_PUBLIC_KEY, nullptr, 0), OSSL_PARAM_END};
  return list;
}
inline int describe(void* key, OSSL_PARAM params[]) {
  auto& k = *static_cast<Key*>(key);
  for (auto* p = params; p->key; ++p) {
    if (!std::strcmp(p->key, OSSL_PKEY_PARAM_BITS)) { if (!OSSL_PARAM_set_int(p, 256)) return 0; }
    else if (!std::strcmp(p->key, OSSL_PKEY_PARAM_SECURITY_BITS)) { if (!OSSL_PARAM_set_int(p, 128)) return 0; }
    else if (!std::strcmp(p->key, OSSL_PKEY_PARAM_MAX_SIZE)) { if (!OSSL_PARAM_set_int(p, 72)) return 0; }
    else if (!std::strcmp(p->key, OSSL_PKEY_PARAM_DEFAULT_DIGEST)) {
      if (!OSSL_PARAM_set_utf8_string(p, "SHA256")) return 0;
    } else if (!std::strcmp(p->key, OSSL_PKEY_PARAM_GROUP_NAME)) {
      if (!OSSL_PARAM_set_utf8_string(p, "prime256v1")) return 0;
    } else if (!std::strcmp(p->key, OSSL_PKEY_PARAM_ENCODED_PUBLIC_KEY)) {
      if (!OSSL_PARAM_set_octet_string(p, k.point.data(), k.point.size())) return 0;
    }
  }
  return 1;
}
inline const char* operation(int op) {
  return op == OSSL_OP_SIGNATURE ? "FORTIS-P256" : nullptr;
}
struct Request {
  Point point{};
  std::array<unsigned char, 65536> data{};
  size_t length = 0;
};
inline void* begin(void*, const char*) { return new(std::nothrow) Request; }
inline void release(void* p) { delete static_cast<Request*>(p); }
inline void* duplicate(void* p) { return new(std::nothrow) Request(*static_cast<Request*>(p)); }
inline int init(void* ctx, const char* digest, void* key, const OSSL_PARAM*) {
  auto& request = *static_cast<Request*>(ctx);
  request.point = {};
  request.length = 0;
  if (!key || !digest || !active || !EVP_MD_is_a(EVP_sha256(), digest) ||
      !has(key, OSSL_KEYMGMT_SELECT_KEYPAIR) || static_cast<Key*>(key)->point != active->point)
    return 0;
  request.point = active->point;
  return 1;
}
inline int update(void* ctx, const unsigned char* input, size_t len) {
  auto& r = *static_cast<Request*>(ctx);
  if (len > r.data.size() - r.length || (!input && len)) { r.point = {}; return 0; }
  if (len) std::memcpy(r.data.data() + r.length, input, len);
  r.length += len;
  return 1;
}
inline int finish(void* ctx, unsigned char* sig, size_t* len, size_t size) {
  auto& r = *static_cast<Request*>(ctx);
  if (!len || !active || r.point[0] != 4 || r.point != active->point) return 0;
  if (!sig) { *len = 72; return 1; }
  if (size < 72 || !r.length) return 0;
  *len = active->sign({r.data.data(), r.length}, {sig, 72});
  return *len >= 8 && *len <= 72;
}

#define FW_FN(id, fn) {OSSL_FUNC_##id, reinterpret_cast<void (*)(void)>(fn)}
inline const OSSL_ALGORITHM* query(void*, int op, int* no_cache) {
  *no_cache = 0;
  static const OSSL_DISPATCH keys[] = {
    FW_FN(KEYMGMT_NEW, create), FW_FN(KEYMGMT_FREE, destroy), FW_FN(KEYMGMT_HAS, has),
    FW_FN(KEYMGMT_MATCH, match), FW_FN(KEYMGMT_GET_PARAMS, describe),
    FW_FN(KEYMGMT_QUERY_OPERATION_NAME, operation), FW_FN(KEYMGMT_GETTABLE_PARAMS, gettable),
    FW_FN(KEYMGMT_IMPORT, import_key), FW_FN(KEYMGMT_IMPORT_TYPES, types),
    FW_FN(KEYMGMT_EXPORT, export_key), FW_FN(KEYMGMT_EXPORT_TYPES, types), {0, nullptr}};
  static const OSSL_DISPATCH signatures[] = {
    FW_FN(SIGNATURE_NEWCTX, begin), FW_FN(SIGNATURE_FREECTX, release),
    FW_FN(SIGNATURE_DUPCTX, duplicate), FW_FN(SIGNATURE_DIGEST_SIGN_INIT, init),
    FW_FN(SIGNATURE_DIGEST_SIGN_UPDATE, update), FW_FN(SIGNATURE_DIGEST_SIGN_FINAL, finish),
    {0, nullptr}};
  static const OSSL_ALGORITHM km[] = {{"EC:id-ecPublicKey:1.2.840.10045.2.1", "provider=fortismobile", keys, nullptr}, {}};
  static const OSSL_ALGORITHM sig[] = {{"FORTIS-P256", "provider=fortismobile", signatures, nullptr}, {}};
  return op == OSSL_OP_KEYMGMT ? km : op == OSSL_OP_SIGNATURE ? sig : nullptr;
}
inline int provider(const OSSL_CORE_HANDLE*, const OSSL_DISPATCH*, const OSSL_DISPATCH** out, void** ctx) {
  static const OSSL_DISPATCH table[] = {FW_FN(PROVIDER_QUERY_OPERATION, query), {0, nullptr}};
  *ctx = nullptr;
  *out = table;
  return 1;
}
#undef FW_FN

using Handle = std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)>;
inline Handle open() {
  // Process-lifetime provider handles. Keep OpenSSL's standard algorithms first.
  static const bool ready = OSSL_PROVIDER_load(nullptr, "default") &&
      OSSL_PROVIDER_add_builtin(nullptr, "fortismobile", provider) &&
      OSSL_PROVIDER_load(nullptr, "fortismobile");
  if (!ready || !active) throw std::runtime_error("missing platform signer");
  std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> ctx(
      EVP_PKEY_CTX_new_from_name(nullptr, "EC", "provider=fortismobile"), EVP_PKEY_CTX_free);
  char curve[] = "prime256v1";
  OSSL_PARAM params[] = {OSSL_PARAM_construct_utf8_string(OSSL_PKEY_PARAM_GROUP_NAME, curve, 0),
      OSSL_PARAM_construct_octet_string(OSSL_PKEY_PARAM_PUB_KEY, active->point.data(), 65),
      OSSL_PARAM_construct_end()};
  EVP_PKEY* key = nullptr;
  if (!ctx || EVP_PKEY_fromdata_init(ctx.get()) <= 0 ||
      EVP_PKEY_fromdata(ctx.get(), &key, EVP_PKEY_KEYPAIR, params) <= 0)
    throw std::runtime_error("platform key");
  return {key, EVP_PKEY_free};
}
}
