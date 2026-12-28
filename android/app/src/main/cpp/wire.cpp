#include <jni.h>
#include <sys/socket.h>
#include <map>
#include <mutex>
#include <android/log.h>
#include "point_worker.hpp"
#include "platform_key.hpp"

namespace {
std::mutex registry;
std::map<jlong, vpn::point::Traffic*> live;

// The UI only reads counters while the owning transfer is registered.
struct Meter {
  jlong id;
  vpn::point::Traffic counters;
  explicit Meter(jlong key) : id(key) {
    std::lock_guard lock(registry);
    vpn::lab::require(live.emplace(id, &counters).second, "duplicate association");
  }
  ~Meter() {
    std::lock_guard lock(registry);
    live.erase(id);
  }
};

struct AndroidSigner final : platform_key::Signer {
  JNIEnv* env;
  jobject material;
  jmethodID method;
  AndroidSigner(JNIEnv* e, jobject obj, jbyteArray bytes) : env(e), material(obj) {
    vpn::lab::require(bytes && env->GetArrayLength(bytes) == 65, "public key size");
    env->GetByteArrayRegion(bytes, 0, 65, reinterpret_cast<jbyte*>(point.data()));
    method = env->GetMethodID(env->GetObjectClass(obj), "sign", "([B)[B");
    vpn::lab::require(!env->ExceptionCheck() && method && point.front() == 4, "platform signer");
  }

  size_t sign(std::span<const unsigned char> data, std::span<unsigned char> out) noexcept override {
    if (env->PushLocalFrame(4) < 0) return 0;
    auto input = env->NewByteArray(jsize(data.size()));
    if (input) env->SetByteArrayRegion(input, 0, jsize(data.size()),
                                       reinterpret_cast<const jbyte*>(data.data()));
    auto reply = !input || env->ExceptionCheck() ? nullptr :
        static_cast<jbyteArray>(env->CallObjectMethod(material, method, input));
    size_t n = env->ExceptionCheck() || !reply ? 0 : size_t(env->GetArrayLength(reply));
    if (n && n <= out.size())
      env->GetByteArrayRegion(reply, 0, jsize(n), reinterpret_cast<jbyte*>(out.data()));
    if (env->ExceptionCheck()) {
      env->ExceptionClear();
      n = 0;
    }
    env->PopLocalFrame(nullptr);
    return n <= out.size() ? n : 0;
  }
};

struct Utf {
  JNIEnv* env;
  jstring value;
  const char* text;
  Utf(JNIEnv* e, jstring s) : env(e), value(s), text(e->GetStringUTFChars(s, nullptr)) {}
  ~Utf() { if (text) env->ReleaseStringUTFChars(value, text); }
};
}

// Kotlin retains the TUN and control descriptors until this call returns.
extern "C" JNIEXPORT jboolean JNICALL
Java_io_fortisnet_vpn_FortisService_transferWithAdapter(JNIEnv* env, jobject service, jint tun,
                                                     jint control, jint isolated, jstring dir, jstring host, jint slot, jboolean overlap, jboolean dual, jlong id, jbyteArray identity, jobject material) {
  using namespace vpn::point;
  try {
    require(material, "platform signer");
    AndroidSigner signer(env, material, identity);
    platform_key::Binding binding(signer);
    auto key = platform_key::open();
    Utf path(env, dir), ip(env, host);
    require(path.text && ip.text && tun >= 0 && control >= 0, "invalid session");
    require(slot >= 1 && slot <= 32, "slot");
    auto peer = address(ip.text, std::to_string(41201 + slot).c_str());
    Socket socket;
    auto protect = env->GetMethodID(env->GetObjectClass(service), "protect", "(I)Z");
    require(protect && env->CallBooleanMethod(service, protect, socket.fd()) && !env->ExceptionCheck(), "protect");
    require(connect(socket.fd(), reinterpret_cast<sockaddr*>(&peer), sizeof(peer)) == 0, "endpoint");
    Meter meter(id);
    Supervisor supervisor{control, control, std::string(path.text) + "/", true, overlap == JNI_TRUE,
                          &meter.counters, key.get(), dual == JNI_TRUE, isolated >= 0 ? tun : -1};
    auto getter = env->GetMethodID(env->GetObjectClass(material), "getAdmission", "()Ljava/lang/String;");
    require(getter && !env->ExceptionCheck(), "admission method");
    auto value = static_cast<jstring>(env->CallObjectMethod(material, getter));
    require(value && !env->ExceptionCheck(), "admission value");
    Utf admission(env, value);
    require(admission.text, "admission encoding");
    supervisor.admission = admission.text;
    supervisor.rapid_controls = true;
    vpn::point::transfer(false, socket, isolated >= 0 ? isolated : tun, true, 0, nullptr, true, supervisor);
    return JNI_TRUE;
  } catch (const std::runtime_error& e) {
    // Only record the failing stage, never endpoints or certificate paths.
    std::string_view stage(e.what());
    const char* reason = "transport";
    if (stage == "expired" || stage == "lease or peer expired") reason = "heartbeat or lease";
    if (stage == "packet write" || stage == "adapter closed") reason = "TUN";
    if (stage == "packet send" || stage == "control write") {
      reason = "DTLS write";
      // transfer has unwound and can no longer read the TUN. Only this
      // terminal write failure permits takeover without an M acknowledgement.
      (void)::send(control, "E", 1, MSG_NOSIGNAL | MSG_DONTWAIT);
    }
    if (stage == "handshake expired" || stage == "handshake refused") reason = "handshake";
    // The endpoint can fail immediately (for example, UDP port closed).
    // Only this pre-admission event allows a cold alternate. A pin error,
    // account denial or generic control-channel EOF must not signal it.
    if (stage == "handshake refused")
      (void)::send(control, "F", 1, MSG_NOSIGNAL | MSG_DONTWAIT);
    if (stage == "peer pin") reason = "pin";
    __android_log_print(ANDROID_LOG_WARN, "FortisWire", "Worker stopped at %s", reason);
    return JNI_FALSE;
  } catch (...) {
    return JNI_FALSE;
  }
}

extern "C" JNIEXPORT jlongArray JNICALL
Java_io_fortisnet_vpn_FortisService_traffic(JNIEnv* env, jclass, jlong id) {
  jlong bytes[11];
  {
    std::lock_guard lock(registry);
    auto it = live.find(id);
    if (it == live.end()) return nullptr;
    bytes[0] = jlong(it->second->sent.load(std::memory_order_relaxed));
    bytes[1] = jlong(it->second->received.load(std::memory_order_relaxed));
    auto last = it->second->last_control_ms.load(std::memory_order_acquire);
    auto received = it->second->ack_received_ms.load(std::memory_order_relaxed);
    auto now = std::chrono::steady_clock::now().time_since_epoch();
    bytes[4] = it->second->loss_permille.load(std::memory_order_relaxed);
    bytes[5] = it->second->jitter_ms.load(std::memory_order_relaxed);
    bytes[3] = it->second->fast.load(std::memory_order_relaxed);
    const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(now).count();
    bytes[2] = last ? ms - last : -1;
    bytes[8] = it->second->control_window.load(std::memory_order_relaxed);
    bytes[7] = it->second->steady_path.load(std::memory_order_relaxed);
    bytes[9] = last;
    bytes[10] = received;
    bytes[6] = received ? ms - received : -1;
  }
  auto result = env->NewLongArray(11);
  if (result) env->SetLongArrayRegion(result, 0, 11, bytes);
  return result;
}

extern "C" JNIEXPORT void JNICALL
Java_io_fortisnet_vpn_FortisService_arm(JNIEnv*, jclass, jlong id, jboolean enabled) {
  std::lock_guard lock(registry);
  auto it = live.find(id);
  if (it != live.end()) it->second->armed.store(enabled == JNI_TRUE, std::memory_order_relaxed);
}
