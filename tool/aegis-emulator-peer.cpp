// One disposable loopback gateway. Count accepted inner packets without
// forwarding or logging their contents. No external address or route changes.
#ifndef FW_REQUIRE_AEGIS
#error "Strict AEGIS test only"
#endif
#include "point_worker.hpp"
#include <thread>
#include "aegis-test-pipe.hpp"
using namespace vpn::point;
int main(int argc, char** argv) {
  alarm(120);
  try {
    Socket sock;
#ifdef FW_SSH_TEST_PEER
    auto bound = sock.bind_local();
    Socket bridge;
    sock.connect_local(bridge.bind_local());
    bridge.connect_local(bound);
    std::thread([fd = bridge.fd()] { pipe_records(fd); }).detach();
#else
    auto local = address("127.0.0.1", "41202");
    require(bind(sock.fd(), reinterpret_cast<sockaddr*>(&local), sizeof local) == 0, "bind");
    fprintf(stderr, "Waiting on loopback\n");
    fflush(stderr);
    require(sock.readable(90000), "timeout");
    sockaddr_in client{};
    socklen_t length = sizeof client;
    char b;
    require(recvfrom(sock.fd(), &b, 1, MSG_PEEK, reinterpret_cast<sockaddr*>(&client), &length) == 1, "hello");
    sock.connect_local(client);
    if (argc == 2 && std::string_view(argv[1]) == "--pipe") {
      pipe_records(sock.fd());
      return 1;
    }
#endif
    int ctl[2], packets[2];
    require(!socketpair(AF_UNIX, SOCK_STREAM, 0, ctl) && !socketpair(AF_UNIX, SOCK_DGRAM, 0, packets),
            "socketpair");
    require(fcntl(packets[1], F_SETFL, O_NONBLOCK) == 0, "nonblocking");
    std::thread controller([ctl, packets] {
      char state = 0;
      if (read(ctl[0], &state, 1) != 1 || state != 'P' || write(ctl[0], "G", 1) != 1 ||
          read(ctl[0], &state, 1) != 1 || state != 'R') _exit(2);
      fprintf(stderr, "AEGIS-128L authenticated\n");
      fflush(stderr);
      unsigned char payload[1500];
      if (read(packets[0], payload, sizeof payload) > 0) {
        fprintf(stderr, "Authenticated inner packet received\n");
        fflush(stderr);
      }
    });
    controller.detach();
    transfer(true, sock, packets[1], true, 1, nullptr, true, {ctl[1], ctl[1], ""});
  } catch (const std::exception& error) {
    fprintf(stderr, "Test peer stopped: %s\n", error.what());
    return 1;
  }
}
