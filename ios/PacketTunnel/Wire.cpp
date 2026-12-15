#include "Wire.h"
#include "platform_key.hpp"
#include "point_worker.hpp"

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
                int port, bool dual, SecKeyRef signer, int promoted) {
  using namespace vpn::point;
  try {
    DeviceSigner device(signer);
    platform_key::Binding binding(device);
    auto key = platform_key::open();
    auto peer = address(gateway, std::to_string(port).c_str());
    Socket socket;
    require(connect(socket.fd(), reinterpret_cast<sockaddr*>(&peer), sizeof(peer)) == 0, "gateway");
    transfer(false, socket, packets, true, 0, nullptr, true,
             {control, control, std::string(directory) + "/", true, false, nullptr, key.get(), dual, promoted});
  } catch (...) {
    // The controller observes EOF. Never cross the C boundary or log profile data.
  }
}

void FWTransfer(int packets, int control, const char* directory, const char* gateway,
                int port, bool dual, SecKeyRef signer) {
  transferWithAdapter(packets, control, directory, gateway, port, dual, signer, -1);
}

#ifdef FW_LOOPBACK_TEST
void testStandby(int packets, int control, const char* directory, int port, SecKeyRef key, int adapter) {
  transferWithAdapter(packets, control, directory, "127.0.0.1", port, false, key, adapter);
}
#endif
