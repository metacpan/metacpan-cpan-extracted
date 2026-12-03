// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
#include "socket.hpp"

#include <algorithm>
#include <array>
#include <cerrno>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

#include "private_address.hpp"
#include "tfnet/error.hpp"

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>
#endif

namespace tfnet::detail {

namespace {

// Larger than any datagram: NET_MAX_MESSAGE.
constexpr std::size_t kBufferSize = 288016;

#if defined(_WIN32)
using NativeSocket = SOCKET;
constexpr std::intptr_t kNoSocket = static_cast<std::intptr_t>(INVALID_SOCKET);

int last_error() noexcept { return WSAGetLastError(); }
bool is_refused(int error) noexcept { return error == WSAECONNRESET || error == WSAECONNREFUSED; }
bool is_interrupted(int error) noexcept { return error == WSAEINTR; }
bool would_block(int error) noexcept { return error == WSAEWOULDBLOCK; }

std::string describe(int error) { return "Winsock error " + std::to_string(error); }

// Winsock needs WSAStartup before its first use, once per process.
struct Winsock {
	Winsock() {
		WSADATA data;
		if (WSAStartup(MAKEWORD(2, 2), &data) != 0) {
			fail(ErrorKind::Network, "Winsock does not start");
		}
	}
	~Winsock() { WSACleanup(); }
};

void start_sockets() { static const Winsock winsock; }
void close_socket(std::intptr_t handle) noexcept { closesocket(static_cast<SOCKET>(handle)); }
bool make_non_blocking(std::intptr_t handle) noexcept {
	u_long on = 1;
	return ioctlsocket(static_cast<SOCKET>(handle), FIONBIO, &on) == 0;
}
int wait_readable(std::intptr_t handle, int milliseconds) {
	WSAPOLLFD entry{};
	entry.fd = static_cast<SOCKET>(handle);
	entry.events = POLLRDNORM;
	return WSAPoll(&entry, 1, milliseconds);
}
#else
using NativeSocket = int;
constexpr std::intptr_t kNoSocket = -1;

int last_error() noexcept { return errno; }
bool is_refused(int error) noexcept { return error == ECONNREFUSED; }
bool is_interrupted(int error) noexcept { return error == EINTR; }
bool would_block(int error) noexcept { return error == EAGAIN || error == EWOULDBLOCK; }

std::string describe(int error) { return std::strerror(error); }

void start_sockets() {}
void close_socket(std::intptr_t handle) noexcept { ::close(static_cast<int>(handle)); }
bool make_non_blocking(std::intptr_t handle) noexcept {
	const int flags = ::fcntl(static_cast<int>(handle), F_GETFL, 0);
	return flags >= 0 && ::fcntl(static_cast<int>(handle), F_SETFL, flags | O_NONBLOCK) == 0;
}
int wait_readable(std::intptr_t handle, int milliseconds) {
	pollfd entry{};
	entry.fd = static_cast<int>(handle);
	entry.events = POLLIN;
	return ::poll(&entry, 1, milliseconds);
}
#endif

NativeSocket native(std::intptr_t handle) noexcept { return static_cast<NativeSocket>(handle); }

// Splits "host:port" and "[host]:port".
std::pair<std::string, std::string> split_address(const std::string &address) {
	const std::size_t colon = address.rfind(':');
	if (colon == std::string::npos || colon == 0 || colon + 1 == address.size()) {
		fail(ErrorKind::Argument, "not an address with a port: \"" + address + "\" (host:port)");
	}
	std::string host = address.substr(0, colon);
	if (host.size() >= 2 && host.front() == '[' && host.back() == ']') {
		host = host.substr(1, host.size() - 2);
	}
	return {host, address.substr(colon + 1)};
}

// The addresses a name resolved to, its IPv4 ones first: game servers and
// SourceTV listen on IPv4 only, so an IPv6 address is a fallback.
std::vector<const addrinfo *> ipv4_first(const addrinfo *found) {
	std::vector<const addrinfo *> entries;
	for (const addrinfo *entry = found; entry; entry = entry->ai_next) {
		entries.push_back(entry);
	}
	std::stable_partition(
		entries.begin(), entries.end(), [](const addrinfo *entry) { return entry->ai_family == AF_INET; });
	return entries;
}

// Whether a resolved address is private (private_address.hpp).
bool is_private(const sockaddr *address) noexcept {
	if (address->sa_family == AF_INET) {
		std::array<std::uint8_t, 4> bytes{};
		std::memcpy(bytes.data(), &reinterpret_cast<const sockaddr_in *>(address)->sin_addr, bytes.size());
		return is_private_ipv4(bytes);
	}
	if (address->sa_family == AF_INET6) {
		std::array<std::uint8_t, 16> bytes{};
		std::memcpy(bytes.data(), &reinterpret_cast<const sockaddr_in6 *>(address)->sin6_addr, bytes.size());
		return is_private_ipv6(bytes);
	}
	return false;
}

// A resolved address as numbers, "host:port", for messages.
std::string numeric_address(const addrinfo *entry) {
	char name[NI_MAXHOST] = {};
	char service[NI_MAXSERV] = {};
	getnameinfo(entry->ai_addr, static_cast<socklen_t>(entry->ai_addrlen), name, sizeof(name), service, sizeof(service),
		NI_NUMERICHOST | NI_NUMERICSERV);
	return std::string(name) + ":" + service;
}

// Frees what getaddrinfo() found.
struct FreeAddresses {
	void operator()(addrinfo *found) const noexcept { freeaddrinfo(found); }
};

// The LAN guard's refusal of a name whose addresses are all public: the
// address, or the name and every address it resolved to.
std::string no_private_address(const std::string &address, const std::vector<std::string> &resolved) {
	constexpr const char *kPrivate = "(loopback, RFC 1918, link-local, CGNAT, IPv6 unique local or link-local)";
	constexpr const char *kWhy = ": tfnet players only join servers on sv_lan 1";
	if (resolved.size() == 1) {
		return resolved.front() + " is no private address " + kPrivate + kWhy;
	}
	std::string names;
	for (const std::string &name : resolved) {
		names += (names.empty() ? "" : ", ") + name;
	}
	return address + " has no private address " + kPrivate + ", only " + names + kWhy;
}

}  // namespace

UdpSocket::UdpSocket(const std::string &address, Peers peers) : handle_(kNoSocket), buffer_(kBufferSize) {
	start_sockets();
	const auto [host, port] = split_address(address);
	addrinfo hints{};
	hints.ai_family = AF_UNSPEC;
	hints.ai_socktype = SOCK_DGRAM;
	hints.ai_protocol = IPPROTO_UDP;
	addrinfo *resolved_list = nullptr;
	const int resolved = getaddrinfo(host.c_str(), port.c_str(), &hints, &resolved_list);
	if (resolved != 0 || !resolved_list) {
		fail(ErrorKind::Network, "cannot resolve " + address + ": " + gai_strerror(resolved));
	}
	const std::unique_ptr<addrinfo, FreeAddresses> found(resolved_list);
	const std::vector<const addrinfo *> entries = ipv4_first(found.get());
	std::vector<std::string> refused;
	std::string last_failure = "no address";
	for (const addrinfo *entry : entries) {
		if (peers == Peers::PrivateOnly && !is_private(entry->ai_addr)) {
			refused.push_back(numeric_address(entry));
			continue;
		}
		const NativeSocket socket = ::socket(entry->ai_family, entry->ai_socktype, entry->ai_protocol);
		if (static_cast<std::intptr_t>(socket) == kNoSocket) {
			last_failure = describe(last_error());
			continue;
		}
		// Non-blocking: a datagram poll() announced may be gone when recv()
		// asks for it, which must not hold the connection past its deadline.
		if (!make_non_blocking(static_cast<std::intptr_t>(socket)) ||
			::connect(socket, entry->ai_addr, static_cast<socklen_t>(entry->ai_addrlen)) != 0) {
			last_failure = describe(last_error());
			close_socket(static_cast<std::intptr_t>(socket));
			continue;
		}
		peer_ = numeric_address(entry);
		handle_ = static_cast<std::intptr_t>(socket);
		return;
	}
	if (refused.size() == entries.size()) {
		fail(ErrorKind::Rejected, no_private_address(address, refused));
	}
	fail(ErrorKind::Network, "cannot open a UDP socket to " + address + ": " + last_failure);
}

UdpSocket::~UdpSocket() { close(); }

UdpSocket::UdpSocket(UdpSocket &&other) noexcept
	: handle_(other.handle_), peer_(std::move(other.peer_)), buffer_(std::move(other.buffer_)) {
	other.handle_ = kNoSocket;
}

UdpSocket &UdpSocket::operator=(UdpSocket &&other) noexcept {
	if (this != &other) {
		close();
		handle_ = other.handle_;
		peer_ = std::move(other.peer_);
		buffer_ = std::move(other.buffer_);
		other.handle_ = kNoSocket;
	}
	return *this;
}

void UdpSocket::close() noexcept {
	if (handle_ != kNoSocket) {
		close_socket(handle_);
		handle_ = kNoSocket;
	}
}

void UdpSocket::send(const std::vector<std::uint8_t> &datagram) {
	const auto sent =
		::send(native(handle_), reinterpret_cast<const char *>(datagram.data()), static_cast<int>(datagram.size()), 0);
	if (sent < 0) {
		const int error = last_error();
		// A refused earlier datagram is reported on the next call; receive()
		// reports it. A full send buffer drops the datagram, as UDP may: the
		// netchan sends reliable data again, as for a datagram lost on the way.
		if (!is_refused(error) && !would_block(error)) {
			fail(ErrorKind::Network, "cannot send to " + peer_ + ": " + describe(error));
		}
	}
}

std::optional<std::vector<std::uint8_t>> UdpSocket::receive(std::chrono::milliseconds timeout) {
	const auto milliseconds = static_cast<int>(std::max<std::chrono::milliseconds::rep>(0, timeout.count()));
	const int ready = wait_readable(handle_, milliseconds);
	if (ready < 0) {
		const int error = last_error();
		if (is_interrupted(error)) {
			return std::nullopt;
		}
		fail(ErrorKind::Network, "cannot wait for " + peer_ + ": " + describe(error));
	}
	if (ready == 0) {
		return std::nullopt;
	}
	const auto received =
		::recv(native(handle_), reinterpret_cast<char *>(buffer_.data()), static_cast<int>(buffer_.size()), 0);
	if (received < 0) {
		const int error = last_error();
		if (is_refused(error)) {
			fail(ErrorKind::Network, "nothing listens on " + peer_);
		}
		if (is_interrupted(error) || would_block(error)) {
			return std::nullopt;  // nothing to take after all
		}
		fail(ErrorKind::Network, "cannot receive from " + peer_ + ": " + describe(error));
	}
	return std::vector<std::uint8_t>(buffer_.begin(), buffer_.begin() + received);
}

}  // namespace tfnet::detail
