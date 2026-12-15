// Isolated primitive benchmark. No VPN credentials, sockets or route changes.
#include <aegis.h>
#include <openssl/evp.h>
#include <openssl/rand.h>
#include <algorithm>
#include <array>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <vector>

using Byte = unsigned char;
struct Record {
  Byte nonce[16]{}, tag[16]{}, ciphertext[16384]{};
};
struct Algorithm {
  const char* name;
  const EVP_CIPHER* evp;
  decltype(&aegis128l_encrypt_detached) seal;
  decltype(&aegis128l_decrypt_detached) open;
};
void check(bool ok) {
  if (!ok) { std::fprintf(stderr, "AEAD check failed\n"); std::exit(1); }
}

struct Trial {
  Algorithm a;
  EVP_CIPHER_CTX *enc = EVP_CIPHER_CTX_new(), *dec = EVP_CIPHER_CTX_new();
  Byte key[32], aad[13]{}, plain[16384], output[16384];
  uint64_t counter = 0;

  explicit Trial(Algorithm algorithm) : a(algorithm) {
    check(enc && dec && RAND_bytes(key, sizeof key) == 1 && RAND_bytes(plain, sizeof plain) == 1);
    if (a.evp) {
      check(EVP_EncryptInit_ex(enc, a.evp, nullptr, key, nullptr) == 1);
      check(EVP_DecryptInit_ex(dec, a.evp, nullptr, key, nullptr) == 1);
    }
  }
  ~Trial() { EVP_CIPHER_CTX_free(enc); EVP_CIPHER_CTX_free(dec); }
  void seal(Record& r, int n) {
    ++counter;
    std::memcpy(r.nonce, &counter, sizeof counter);
    if (!a.evp) {
      check(a.seal(r.ciphertext,r.tag,16,plain,n,aad,sizeof aad,r.nonce,key) == 0);
      return;
    }
    int len, tail;
    check(EVP_EncryptInit_ex(enc,nullptr,nullptr,nullptr,r.nonce) == 1 &&
          EVP_EncryptUpdate(enc,nullptr,&len,aad,sizeof aad) == 1 &&
          EVP_EncryptUpdate(enc,r.ciphertext,&len,plain,n) == 1 && len == n &&
          EVP_EncryptFinal_ex(enc,r.ciphertext+len,&tail) == 1 && tail == 0 &&
          EVP_CIPHER_CTX_ctrl(enc,EVP_CTRL_AEAD_GET_TAG,16,r.tag) == 1);
  }
  bool open(Record& r, int n) {
    if (!a.evp) return a.open(output,r.ciphertext,n,r.tag,16,aad,sizeof aad,r.nonce,key) == 0;
    int len, tail;
    check(EVP_DecryptInit_ex(dec,nullptr,nullptr,nullptr,r.nonce) == 1 &&
          EVP_CIPHER_CTX_ctrl(dec,EVP_CTRL_AEAD_SET_TAG,16,r.tag) == 1 &&
          EVP_DecryptUpdate(dec,nullptr,&len,aad,sizeof aad) == 1 &&
          EVP_DecryptUpdate(dec,output,&len,r.ciphertext,n) == 1 && len == n);
    return EVP_DecryptFinal_ex(dec,output+len,&tail) == 1 && tail == 0;
  }
  void run(int n, int round) {
    std::vector<Record> ring(16);
    for (auto& r: ring) {
      seal(r,n);
      check(open(r,n) && !std::memcmp(output,plain,n));
      r.tag[0] ^= 1;
      check(!open(r,n));
      r.tag[0] ^= 1;
    }
    using Clock = std::chrono::steady_clock;
    const int count = std::min(200000, 64000000/n);
    for (int direction : {0,1}) {
      auto start = Clock::now();
      for (int i=0;i<count;++i) {
        auto& r = ring[i%ring.size()];
        if (direction) check(open(r,n)); else seal(r,n);
      }
      double ns = std::chrono::duration<double,std::nano>(Clock::now()-start).count()/count;
      check(open(ring.front(),n) && !std::memcmp(output,plain,n));
      if (round) std::printf("%d,%s,%d,%s,%.3f,%.3f\n",round,a.name,n,direction?"open":"seal",ns,n*8/ns);
    }
  }
};

int main() {
  check(aegis_init() == 0);
  Algorithm algorithms[] = {
    {"AES-128-GCM", EVP_aes_128_gcm(),nullptr,nullptr},
    {"ChaCha20-Poly1305", EVP_chacha20_poly1305(),nullptr,nullptr},
    {"AEGIS-128L",nullptr,aegis128l_encrypt_detached,aegis128l_decrypt_detached},
    {"AEGIS-128X2",nullptr,aegis128x2_encrypt_detached,aegis128x2_decrypt_detached},
    {"AEGIS-128X4",nullptr,aegis128x4_encrypt_detached,aegis128x4_decrypt_detached}
  };
  std::fprintf(stderr,"%s\n",OpenSSL_version(OPENSSL_VERSION));
  std::puts("round,cipher,bytes,direction,ns_per_record,Gbit_per_s");
  std::mt19937 random(20261215);
  for (int round=0;round<=7;++round) {
    std::shuffle(std::begin(algorithms),std::end(algorithms),random);
    for (auto a: algorithms) {
      Trial trial(a);
      for (int n: {64,256,512,1280,1420,16384}) trial.run(n,round);
    }
  }
}
