#include "Loopback.h"
#include "Wire.h"
#include "point_worker.hpp"
#include <thread>
#include <vector>
#include <cassert>
#include <ctime>
#include <libproc.h>
#include <sys/resource.h>

void testFixed(FWHealth*, bool);
void testStandby(int, int, const char*, int, SecKeyRef, int);

using namespace vpn;
using namespace vpn::point;
namespace {
struct Pipe {
  int fd[2];
  explicit Pipe(int type) {
    assert(socketpair(AF_UNIX, type, 0, fd) == 0);
    if (type == SOCK_DGRAM) {
      int size = 65536;
      for (auto end : fd) assert(setsockopt(end, SOL_SOCKET, SO_RCVBUF, &size, sizeof(size)) == 0);
    }
    assert(fcntl(fd[1], F_SETFL, O_NONBLOCK) == 0);
  }
  ~Pipe() { close(fd[0]); close(fd[1]); }
  void command(char b) { assert(write(fd[0], &b, 1) == 1); }
  char next() {
    pollfd p{fd[0], POLLIN, 0};
    assert(poll(&p, 1, 7000) > 0);
    char b;
    assert(read(fd[0], &b, 1) == 1);
    return b;
  }
  static std::vector<Byte> makePacket(bool reverse, bool v6, size_t size) {
    assert(size >= 64 && size <= 1420);
    std::vector<Byte> packet(size);
    if (v6) {
      packet[0] = 0x60;
      write16(packet, 4, packet.size()-40);
      packet[6] = 17; packet[7] = 64;
      const Byte local[16]{0xfd,0x46,0x57,0,0,1,0,0,0,0,0,0,0,0,0,1};
      const Byte remote[16]{0x26,6,0x47,0,0x47,0,0,0,0,0,0,0,0,0,0x11,0x11};
      memcpy(packet.data()+8, reverse ? remote : local, 16);
      memcpy(packet.data()+24, reverse ? local : remote, 16);
      write16(packet,44,packet.size()-40);
      write16(packet,46,1);
    } else {
      packet[0] = 0x45; packet[8] = 64; packet[9] = 17;
      write16(packet, 2, packet.size());
      write16(packet, 24, packet.size()-20);
      const Byte local[]{192,0,2,1}, remote[]{1,1,1,1};
      memcpy(packet.data()+12, reverse ? remote : local, 4);
      memcpy(packet.data()+16, reverse ? local : remote, 4);
      write16(packet, 10, checksum(Bytes(packet).first(20)));
    }
    arc4random_buf(packet.data()+48, packet.size()-48);
    return packet;
  }
  void sendPacket(const std::vector<Byte>& packet) {
    assert(write(fd[0], packet.data(), packet.size()) == static_cast<ssize_t>(packet.size()));
  }
  void receivePacket(const std::vector<Byte>& packet) {
    std::array<Byte, 1421> received{};
    pollfd p{fd[0], POLLIN, 0};
    assert(poll(&p, 1, 3000) > 0);
    assert(read(p.fd, received.data(), received.size()) == static_cast<ssize_t>(packet.size()) &&
           std::equal(packet.begin(), packet.end(), received.begin()));
  }
  void exchange(Pipe& destination, bool reverse, bool v6, size_t size = 1420) {
    auto packet = makePacket(reverse, v6, size);
    sendPacket(packet);
    destination.receivePacket(packet);
  }
};
// Test-only encrypted datagram relay, bound to loopback at both ends.
// Apply loss and delay only during the measurement, never at teardown.
struct Radio {
  Socket front, back;
  std::atomic<bool> stopping{false}, impaired{false};
  std::atomic<unsigned> dropped{0}, observed{0};
  std::thread relay;
  sockaddr_in start(sockaddr_in target) {
    auto local = front.bind_local();
    back.bind_local();
    back.connect_local(target);
    relay = std::thread([this] {
      std::array<Byte, 65536> bytes{};
      bool paired = false;
      unsigned seq = 0;
      while (!stopping) {
        pollfd fds[]{{front.fd(), POLLIN, 0}, {back.fd(), POLLIN, 0}};
        if (poll(fds, 2, 500) <= 0) continue;
        for (int i = 0; i < 2; ++i) {
          if (!(fds[i].revents & POLLIN)) continue;
          sockaddr_in src{};
          socklen_t len = sizeof(src);
          auto n = recvfrom(fds[i].fd, bytes.data(), bytes.size(), 0,
                            reinterpret_cast<sockaddr*>(&src), &len);
          if (n <= 0) continue;
          if (!paired) {
            assert(i == 0);
            front.connect_local(src);
            paired = true;
          }
          if (impaired) {
            ++observed;
            if (++seq % 20 == 0) { ++dropped; continue; }
            std::this_thread::sleep_for(std::chrono::milliseconds(10 + seq*37 % 71));
          }
          assert(write(fds[1-i].fd, bytes.data(), n) == n);
        }
      }
    });
    return local;
  }
  ~Radio() { stopping = true; if (relay.joinable()) relay.join(); }
};
// Each association has its own packet and control channels, just as on Apple.
struct LoopbackLink {
  std::unique_ptr<FWHealth, decltype(&FWHealthDestroy)> health{FWHealthCreate(), FWHealthDestroy};
  Socket server;
  std::unique_ptr<Radio> radio;
  Pipe clientCtl{SOCK_STREAM}, serverCtl{SOCK_STREAM}, tx{SOCK_DGRAM}, rx{SOCK_DGRAM};
  std::thread client, gateway;
  char cipher = 0;

  LoopbackLink(SecKeyRef key, const char* directory, bool dual, std::string serverDir = "", int adapter = -1) {
    auto address = server.bind_local();
    if (std::getenv("FW_POWER_RADIO")) {
      radio = std::make_unique<Radio>();
      address = radio->start(address);
    }
    client = std::thread([this, key, directory, address, dual, adapter] {
      if (adapter >= 0) {
        testStandby(tx.fd[1], clientCtl.fd[1], directory, ntohs(address.sin_port), key, adapter);
        return;
      }
      FWTransfer(tx.fd[1], clientCtl.fd[1], directory, "127.0.0.1", ntohs(address.sin_port), dual, key, health.get());
    });
    assert(server.readable(4000));
    sockaddr_in peer{};
    socklen_t length = sizeof(peer);
    Byte byte;
    assert(recvfrom(server.fd(), &byte, 1, MSG_PEEK, reinterpret_cast<sockaddr*>(&peer), &length) == 1);
    server.connect_local(peer);
    gateway = std::thread([this, serverDir] {
      PeerCertificate pin("client-1.pem");
      transfer(true, server, rx.fd[1], true, 1, &pin, true, {serverCtl.fd[1],serverCtl.fd[1],serverDir});
    });
    assert(serverCtl.next() == 'P');
    serverCtl.command('G');
    assert(clientCtl.next() == 'P' && clientCtl.next() == 1);
  }

  void admit() {
    clientCtl.command('G');
    cipher = clientCtl.next();
#ifdef FW_AEGIS_LOOPBACK
    assert(cipher == 'L');
#else
    assert(cipher == 'A' || cipher == 'C');
#endif
    assert(clientCtl.next() == 'R' && serverCtl.next() == 'R');
  }

  void probe(size_t size = 1420, bool v6 = false) {
    tx.exchange(rx, false, v6, size);
    rx.exchange(tx, true, v6, size);
  }

#ifdef FW_BENCH_CAP
  void measure(bool duplex, bool mixed) {
    std::vector<std::vector<Byte>> up, down;
    size_t bytes = 0;
    for (int n : {64, 256, 1420, 1280, 256, 64, 1420, 1420}) {
      const auto size = mixed ? n : 1420;
      up.push_back(Pipe::makePacket(false, false, size));
      down.push_back(Pipe::makePacket(true, false, size));
      bytes += size * (duplex ? 2 : 1);
    }
    auto burst = [&] {
      for (size_t i = 0; i < up.size(); ++i) {
        tx.sendPacket(up[i]);
        if (duplex) rx.sendPacket(down[i]);
      }
      for (size_t i = 0; i < up.size(); ++i) {
        rx.receivePacket(up[i]);
        if (duplex) tx.receivePacket(down[i]);
      }
    };
    using Clock = std::chrono::steady_clock;
    for (int i = 0; i < 50; ++i) burst();
    for (int run = 0; run < 5; ++run) {
      std::array<double, 600> timings{};
      auto cpu = std::clock();
      const auto start = Clock::now();
      for (auto& elapsed : timings) {
        const auto before = Clock::now();
        burst();
        elapsed = std::chrono::duration<double, std::micro>(Clock::now() - before).count();
      }
      const double seconds = std::chrono::duration<double>(Clock::now() - start).count();
      const double cpuSeconds = double(std::clock() - cpu) / CLOCKS_PER_SEC;
      const double delivered = double(bytes) * timings.size();
      std::sort(timings.begin(), timings.end());
      printf("sample,%c,%d,%s,%s,%d,%.2f,%.2f,%.2f,%.2f\n", cipher, FW_BENCH_CAP,
             duplex ? "duplex" : "upload", mixed ? "mixed" : "bulk", run,
             delivered * 8e-6 / seconds, cpuSeconds * 1073741824 / delivered,
             timings[569], timings[593]);
    }
  }
#endif

  void retire() {
    clientCtl.command('X');
    client.join();
    gateway.join();
  }
};
}

void testWire(SecKeyRef key, const char* directory, int dual) {
  setenv("FW_DUAL_STACK", dual ? "yes" : "no", 1);
  LoopbackLink link(key, directory, dual);
  link.admit();
  link.probe();
  if (dual) link.probe(1420, true);
  link.retire();
  printf("Apple signing and bidirectional MTU passed, dual=%d cipher=%c\n", dual, link.cipher);
}

void testHandoff(SecKeyRef key, const char* primary, const char* alternate) {
  setenv("FW_DUAL_STACK", "no", 1);
  LoopbackLink a(key, primary, false);
  a.admit();
#ifdef FW_BENCH_CAP
  for (bool duplex : {false, true})
    for (bool mixed : {false, true}) a.measure(duplex, mixed);
#endif
  // Ready confirms both grants. That frame can repeat the previous ACK,
  // so wait for fresh control progress before testing handoff health.
  const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
  while (FWHealthAge(a.health.get()) < 0 && std::chrono::steady_clock::now() < deadline)
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
  assert(FWHealthAge(a.health.get()) >= 0);
  LoopbackLink* active = &a;
  active->probe();
#ifdef FW_AEGIS_LOOPBACK
  if (std::getenv("FW_POWER_SAMPLE")) {
    auto usage = [] {
      rusage_info_v6 u{};
      assert(proc_pid_rusage(getpid(), RUSAGE_INFO_V6, reinterpret_cast<rusage_info_t*>(&u)) == 0);
      return u;
    };
    // Includes both loopback endpoints. Compare ABBA to reduce order bias.
    const bool compare = std::getenv("FW_POWER_COMPARE") != nullptr;
    for (bool variant : {false, true, true, false}) {
      const bool armed = compare || variant;
      const bool fixed = compare ? !variant : armed;
      std::unique_ptr<LoopbackLink> spare;
      if (armed) {
        spare = std::make_unique<LoopbackLink>(key, alternate, false, "second/");
        spare->admit();
        spare->probe();
      }
      testFixed(a.health.get(), fixed);
      FWHealthArm(a.health.get(), armed);
      std::this_thread::sleep_for(std::chrono::seconds(compare ? 10 : 2));
      if (compare) assert(FWHealthFast(a.health.get()) == fixed);
      unsigned before = 0, lost = 0;
      if (a.radio) {
        before = a.radio->observed;
        lost = a.radio->dropped;
        a.radio->impaired = true;
        if (spare) spare->radio->impaired = true;
      }
      auto first = usage();
      auto cpu = std::clock();
      for (int i = 0; i < 40; ++i) {
        std::this_thread::sleep_for(std::chrono::milliseconds(500));
        assert(FWHealthAge(a.health.get()) >= 0);
        if (spare) assert(FWHealthAge(spare->health.get()) >= 0);
      }
      double ms = double(std::clock()-cpu)*1000/CLOCKS_PER_SEC;
      auto last = usage();
      if (compare) {
        assert(FWHealthFast(a.health.get()) == fixed);
        printf("cadence=%s\n", fixed ? "fixed" : "adaptive");
      }
      if (a.radio) {
        a.radio->impaired = false;
        if (spare) spare->radio->impaired = false;
        printf("radio packets=%u dropped=%u\n",
               a.radio->observed-before + (spare ? spare->radio->observed.load() : 0),
               a.radio->dropped-lost + (spare ? spare->radio->dropped.load() : 0));
      }
      printf("power armed=%d cpu_ms=%.3f energy_nj=%llu idle_wakeups=%llu resident=%llu\n",
          armed, ms, last.ri_energy_nj-first.ri_energy_nj,
          last.ri_pkg_idle_wkups-first.ri_pkg_idle_wkups, last.ri_resident_size);
      fflush(stdout);
      if (compare && !fixed) {
        a.probe(256);
        for (int i = 0; i < 100 && !FWHealthFast(a.health.get()); ++i)
          std::this_thread::sleep_for(std::chrono::milliseconds(1));
        assert(FWHealthFast(a.health.get()));
      }
      if (spare) spare->retire();
    }
    testFixed(a.health.get(), false);
    FWHealthArm(a.health.get(), false);
  }
#endif

  // Simulate a rejected health check after admission. A must survive.
  {
    LoopbackLink rejected(key, alternate, false, "second/");
    active->probe(64);
    rejected.admit();
    rejected.retire();
    active->probe();
  }

  LoopbackLink b(key, alternate, false, "second/");
  active->probe(1280);  // B is waiting for its grant.
  b.admit();
  for (size_t size : {64, 1280, 1360, 1420}) {
    b.probe(size);      // Isolated candidate traffic.
    active->probe(size);
  }
  active = &b;
  active->probe();
  a.retire();
  active->probe();
  b.retire();
  // Android keeps one TUN. The standby uses isolated datagrams until it
  // receives T, which the supervisor issues only after A acknowledges M.
  LoopbackLink owner(key, primary, false);
  owner.admit();
  LoopbackLink standby(key, alternate, false, "second/", owner.tx.fd[1]);
  standby.admit();
  standby.probe();
  owner.probe();
  owner.clientCtl.command('M');
  assert(owner.clientCtl.next() == 'M');
  owner.clientCtl.command('U');
  assert(owner.clientCtl.next() == 'U');
  owner.probe();
  owner.clientCtl.command('M');
  assert(owner.clientCtl.next() == 'M');
  standby.clientCtl.command('T');
  assert(standby.clientCtl.next() == 'T');
  owner.tx.exchange(standby.rx, false, false);
  standby.rx.exchange(owner.tx, true, false);
  owner.retire();
  owner.tx.exchange(standby.rx, false, false);
  standby.retire();
  printf("Exclusive adapter promotion passed, cipher=%c\n", standby.cipher);
  printf("Two pinned exits: cancellation, overlap and cutover passed, cipher=%c\n", b.cipher);
}
