// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
#pragma once

#include <chrono>
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

namespace tfnet::detail {

// The addresses a socket may connect to of those a name resolves to.
enum class Peers : std::uint8_t {
	Any,
	// Private addresses only (private_address.hpp): the LAN guard's first
	// half, decided before a socket exists, so that nothing is sent to
	// another address and the refusal does not depend on routing.
	PrivateOnly,
};

// A UDP socket connected to one server: it sends to it and receives only
// from it, without blocking. POSIX sockets, or Winsock on Windows. Failures
// are an Error of kind Network.
class UdpSocket {
public:
	// Resolves "host:port" ("[v6 address]:port" for IPv6) and connects to
	// the first of the name's addresses `peers` allows, its IPv4 addresses
	// first. An Error of kind Rejected, naming the resolved addresses, when
	// the name resolved but `peers` allows none of them.
	UdpSocket(const std::string &address, Peers peers);
	~UdpSocket();
	UdpSocket(UdpSocket &&other) noexcept;
	UdpSocket &operator=(UdpSocket &&other) noexcept;
	UdpSocket(const UdpSocket &) = delete;
	UdpSocket &operator=(const UdpSocket &) = delete;

	// Sends the datagram; a full send buffer drops it, as UDP may.
	void send(const std::vector<std::uint8_t> &datagram);
	// The next datagram, waiting at most `timeout` for it; nothing when none
	// arrived. An Error of kind Network when the server's port is closed
	// (an ICMP port unreachable the system reports on the socket).
	std::optional<std::vector<std::uint8_t>> receive(std::chrono::milliseconds timeout);

	// The server's address as it resolved, for messages.
	const std::string &peer() const noexcept { return peer_; }

private:
	void close() noexcept;

	std::intptr_t handle_;
	std::string peer_;
	std::vector<std::uint8_t> buffer_;
};

}  // namespace tfnet::detail
