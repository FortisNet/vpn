#include "Loopback.h"
#include "Wire.h"
#include "point_worker.hpp"
#include <thread>
#include <cassert>

using namespace vpn;
using namespace vpn::point;
namespace {
struct Pipe {
  int fd[2];
  explicit Pipe(int type) {
    assert(socketpair(AF_UNIX, type, 0, fd) == 0);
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
  void exchange(Pipe& destination, bool reverse, bool v6) {
    std::array<Byte, 1420> packet{}, received{};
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
    assert(write(fd[0], packet.data(), packet.size()) == packet.size());
    pollfd p{destination.fd[0], POLLIN, 0};
    assert(poll(&p, 1, 3000) > 0);
    assert(read(p.fd, received.data(), received.size()) == packet.size() && packet == received);
  }
};
}
void testWire(SecKeyRef key, const char* directory, int dual) {
  setenv("FW_DUAL_STACK", dual ? "yes" : "no", 1);
  Socket server;
  auto address = server.bind_local();
  Pipe clientCtl(SOCK_STREAM), serverCtl(SOCK_STREAM), tx(SOCK_DGRAM), rx(SOCK_DGRAM);
  std::thread client([&] {
    FWTransfer(tx.fd[1], clientCtl.fd[1], directory, "127.0.0.1", ntohs(address.sin_port), dual, key);
  });
  assert(server.readable(4000));
  sockaddr_in peer{};
  socklen_t length = sizeof(peer);
  Byte byte;
  assert(recvfrom(server.fd(), &byte, 1, MSG_PEEK, reinterpret_cast<sockaddr*>(&peer), &length) == 1);
  server.connect_local(peer);
  std::thread gateway([&] {
    PeerCertificate pin("client-1.pem");
    transfer(true, server, rx.fd[1], true, 1, &pin, true, {serverCtl.fd[1],serverCtl.fd[1],""});
  });
  assert(serverCtl.next() == 'P');
  serverCtl.command('G');
  assert(clientCtl.next() == 'P' && clientCtl.next() == 1);
  clientCtl.command('G');
  const auto cipher = clientCtl.next();
  assert((cipher == 'A' || cipher == 'C') && clientCtl.next() == 'R' && serverCtl.next() == 'R');
  tx.exchange(rx, false, false);
  rx.exchange(tx, true, false);
  if (dual) { tx.exchange(rx, false, true); rx.exchange(tx, true, true); }
  clientCtl.command('X');
  client.join();
  gateway.join();
  printf("Apple signing and bidirectional MTU passed, dual=%d cipher=%c\n", dual, cipher);
}
