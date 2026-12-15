#pragma once
// Bounded test fixture. Frame already encrypted datagrams over SSH or adb.
// Neither end accepts a destination address from the stream.
#include <arpa/inet.h>
#include <poll.h>
#include <unistd.h>
#include <cerrno>
#include <cstdint>

inline void exact(int fd, unsigned char* bytes, size_t left) {
  while (left) {
    auto count = fd == STDIN_FILENO ? read(fd, bytes, left) : write(fd, bytes, left);
    if (count < 0 && errno == EINTR) continue;
    if (count <= 0) _exit(3);
    bytes += count;
    left -= count;
  }
}

inline void pipe_records(int fd) {
  unsigned char data[1503];
  pollfd fds[]{{STDIN_FILENO,POLLIN,0},{fd,POLLIN,0}};
  for (;;) {
    int n = poll(fds, 2, 60000);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) _exit(4);
    if (fds[0].revents) {
      exact(STDIN_FILENO, data, 2);
      const size_t length = (unsigned(data[0]) << 8) | data[1];
      if (!length || length > 1500) _exit(5);
      exact(STDIN_FILENO, data+2, length);
      if (send(fd, data+2, length, 0) != ssize_t(length)) _exit(6);
    }
    if (fds[1].revents) {
      const auto length = recv(fd, data+2, sizeof(data)-2, 0);
      if (length <= 0 || length > 1500) _exit(7);
      data[0] = length >> 8;
      data[1] = length & 255;
      exact(STDOUT_FILENO, data, size_t(length)+2);
    }
  }
}
