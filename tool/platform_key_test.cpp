#include "platform_key.hpp"
#include "session.hpp"
#include <cstdio>
#include <future>
using namespace vpn::lab;
struct TestSigner : platform_key::Signer {
  platform_key::Handle key{nullptr, EVP_PKEY_free};
  unsigned calls = 0;
  bool deny = false;
  explicit TestSigner(const char* path) {
    auto* source = BIO_new_file(path, "r");
    require(source, "fixture key");
    key.reset(PEM_read_bio_PrivateKey(source, nullptr, nullptr, nullptr));
    BIO_free(source);
    size_t size = 0;
    require(key && EVP_PKEY_get_octet_string_param(key.get(), OSSL_PKEY_PARAM_PUB_KEY,
        point.data(), point.size(), &size) && size == point.size(), "public point");
  }
  size_t sign(std::span<const unsigned char> data, std::span<unsigned char> out) noexcept override {
    ++calls;
    if (deny) return 0;
    std::unique_ptr<EVP_MD_CTX, decltype(&EVP_MD_CTX_free)> ctx(EVP_MD_CTX_new(), EVP_MD_CTX_free);
    size_t n = out.size();
    if (!ctx || EVP_DigestSignInit(ctx.get(), nullptr, EVP_sha256(), nullptr, key.get()) != 1 ||
        EVP_DigestSign(ctx.get(), out.data(), &n, data.data(), data.size()) != 1) return 0;
    return n;
  }
};
bool handshake(Suite suite, const char* role = "client") {
  auto opaque = platform_key::open();
  OSSL_PARAM* priv = nullptr;
  require(EVP_PKEY_todata(opaque.get(), EVP_PKEY_PRIVATE_KEY, &priv) <= 0 && !priv,
          "private export");
  ERR_clear_error();
  Credentials client(role, suite, BufferMode::compact, vpn::fortiswire::Profile::dual, "ca.pem", opaque.get());
  Credentials server("server", suite, BufferMode::compact, vpn::fortiswire::Profile::dual);
  Pair pair(client, server);
  return pair.establish();
}

template<typename F> bool rejected(F f) {
  try { f(); } catch (const std::runtime_error&) { ERR_clear_error(); return true; }
  return false;
}

int main() try {
  TestSigner signer("client.key");
  platform_key::Request request;
  unsigned char out[72]{};
  size_t n = 0;
  {
    platform_key::Binding binding(signer);
    require(rejected([&] { platform_key::Binding nested(signer); }), "nested signer");
    require(std::async(std::launch::async, [] {
      return rejected([] { platform_key::open(); });
    }).get(), "cross-thread signer");
    platform_key::Key key;
    char curve[] = "prime256v1";
    char wrong[] = "secp384r1";
    unsigned char secret[32]{};
    OSSL_PARAM params[] = {
      OSSL_PARAM_construct_utf8_string(OSSL_PKEY_PARAM_GROUP_NAME, wrong, 0),
      OSSL_PARAM_construct_octet_string(OSSL_PKEY_PARAM_PUB_KEY, signer.point.data(), 65),
      OSSL_PARAM_construct_end(), OSSL_PARAM_construct_end()};
    auto import = [&] { return platform_key::import_key(&key, EVP_PKEY_KEYPAIR, params); };
    require(!import(), "wrong curve");
    params[0] = OSSL_PARAM_construct_utf8_string(OSSL_PKEY_PARAM_GROUP_NAME, curve, 0);
    params[2] = OSSL_PARAM_construct_BN(OSSL_PKEY_PARAM_PRIV_KEY, secret, sizeof secret);
    require(!import(), "private import");
    params[2] = OSSL_PARAM_construct_end();
    params[1].data_size = 64;
    require(!import(), "truncated point");
    params[1].data_size = 65;
    require(import(), "valid public point");
    require(!platform_key::init(&request, "SHA1", &key, nullptr), "digest");
    require(platform_key::init(&request, "SHA256", &key, nullptr) &&
            !platform_key::update(&request, out, 65537) &&
            !platform_key::finish(&request, out, &n, sizeof out), "overflow");
    require(platform_key::init(&request, "SHA256", &key, nullptr) &&
            platform_key::update(&request, out, 1) &&
            !platform_key::finish(&request, out, &n, 71), "short buffer");
    auto renewal = std::async(std::launch::async, [] {
      TestSigner other("alternate.key");
      platform_key::Binding binding(other);
      return handshake(Suite::chacha, "alternate") && other.calls == 1;
    });
    require(handshake(Suite::aes128) && renewal.get() && signer.calls == 1, "parallel DTLS");
    signer.deny = true;
    require(!handshake(Suite::aes128) && signer.calls == 2, "denied signing");
    ERR_clear_error();
  }
  require(!platform_key::finish(&request, out, &n, sizeof out), "expired signer");
  TestSigner alternate("alternate.key");
  platform_key::Binding binding(alternate);
  require(!platform_key::finish(&request, out, &n, sizeof out), "wrong signer");
  require(rejected([] { handshake(Suite::chacha); }) && !alternate.calls, "certificate mismatch");
  std::puts("Keystore adapter DTLS passed");
} catch (const std::exception& failure) {
  ERR_print_errors_fp(stderr);
  std::fprintf(stderr, "%s\n", failure.what());
  return 1;
}
