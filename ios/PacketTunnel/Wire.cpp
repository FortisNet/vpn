#include "Wire.h"
#include "platform_key.hpp"
#include "point_worker.hpp"

struct FWHealth { vpn::point::Traffic traffic; };
FWHealth *FWHealthCreate() { return new (std::nothrow) FWHealth; }
void FWHealthDestroy(FWHealth *state) { delete state; }
void FWHealthArm(FWHealth *state, bool armed) {
  if (state) state->traffic.armed.store(armed, std::memory_order_relaxed);
}
int FWLossPermille(FWHealth *state) {
  return state ? state->traffic.loss_permille.load(std::memory_order_relaxed) : -1;
}
int FWJitterMs(FWHealth *state) {
  return state ? state->traffic.jitter_ms.load(std::memory_order_relaxed) : -1;
}
bool FWHealthSteady(FWHealth *state) {
  return state && state->traffic.steady_path.load(std::memory_order_relaxed);
}
bool FWHealthFast(FWHealth *state) {
  return state && state->traffic.fast.load(std::memory_order_relaxed);
}
#ifdef FW_LOOPBACK_TEST
void testFixed(FWHealth *state, bool fixed) {
  state->traffic.fixed_cadence.store(fixed, std::memory_order_relaxed);
}
#endif
uint64_t FWHealthReceived(FWHealth *state) {
  return state ? state->traffic.received.load(std::memory_order_relaxed) : 0;
}
int64_t FWHealthControl(FWHealth *state) {
  return state ? state->traffic.last_control_ms.load(std::memory_order_acquire) : 0;
}
int64_t FWHealthAge(FWHealth *state) {
  if (!state) return -1;
  auto last = state->traffic.last_control_ms.load(std::memory_order_relaxed);
  auto now = std::chrono::steady_clock::now().time_since_epoch();
  return last ? std::chrono::duration_cast<std::chrono::milliseconds>(now).count() - last : -1;
}

namespace {
struct DeviceSigner final : platform_key::Signer {
  SecKeyRef key;
  explicit DeviceSigner(SecKeyRef signer) : key(signer) {
    using vpn::lab::require;
    require(key && SecKeyIsAlgorithmSupported(key, kSecKeyOperationTypeSign,
            kSecKeyAlgorithmECDSASignatureMessageX962SHA256), "signing key");
    auto pub = SecKeyCopyPublicKey(key);
    require(pub, "public key");
    auto data = SecKeyCopyExternalRepresentation(pub, nullptr);
    CFRelease(pub);
    require(data, "public key encoding");
    const bool valid = CFDataGetLength(data) == static_cast<CFIndex>(point.size());
    if (valid) std::memcpy(point.data(), CFDataGetBytePtr(data), point.size());
    CFRelease(data);
    require(valid && point.front() == 4, "P-256 required");
  }
  size_t sign(std::span<const unsigned char> message, std::span<unsigned char> output) noexcept override {
    auto input = CFDataCreateWithBytesNoCopy(nullptr, message.data(), message.size(), kCFAllocatorNull);
    if (!input) return 0;
    auto signature = SecKeyCreateSignature(key, kSecKeyAlgorithmECDSASignatureMessageX962SHA256, input, nullptr);
    CFRelease(input);
    if (!signature) return 0;
    auto n = static_cast<size_t>(CFDataGetLength(signature));
    if (n <= output.size()) std::memcpy(output.data(), CFDataGetBytePtr(signature), n);
    CFRelease(signature);
    return n <= output.size() ? n : 0;
  }
};
}

static void transferWithAdapter(int packets, int control, const char* directory, const char* gateway,
                int port, bool dual, SecKeyRef signer, int promoted, FWHealth* health = nullptr, const char* ticket = "") {
  using namespace vpn::point;
  try {
    DeviceSigner device(signer);
    platform_key::Binding binding(device);
    auto key = platform_key::open();
    auto peer = address(gateway, std::to_string(port).c_str());
    Socket socket;
    require(connect(socket.fd(), reinterpret_cast<sockaddr*>(&peer), sizeof(peer)) == 0, "gateway");
    Supervisor supervisor{control, control, std::string(directory) + "/", true, true,
                          health ? &health->traffic : nullptr, key.get(), dual, promoted};
    supervisor.admission = ticket;
    transfer(false, socket, packets, true, 0, nullptr, true, supervisor);
  } catch (...) {
    // The controller observes EOF. Never cross the C boundary or log profile data.
  }
}

void FWTransferAuthorized(int packets, int control, const char* directory, const char* gateway,
                int port, bool dual, SecKeyRef signer, FWHealth* health, const char* ticket) {
  if (ticket) transferWithAdapter(packets, control, directory, gateway, port, dual, signer, -1, health, ticket);
}

void FWTransfer(int packets, int control, const char* directory, const char* gateway,
                int port, bool dual, SecKeyRef signer, FWHealth* health) {
  transferWithAdapter(packets, control, directory, gateway, port, dual, signer, -1, health);
}

#ifdef FW_LOOPBACK_TEST
void testStandby(int packets, int control, const char* directory, int port, SecKeyRef key, int adapter) {
  transferWithAdapter(packets, control, directory, "127.0.0.1", port, false, key, adapter);
}
#endif
