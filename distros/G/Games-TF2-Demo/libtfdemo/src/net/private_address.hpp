// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
//
// The private addresses of the LAN guard (a player connects only to a
// private address, where a LAN server on sv_lan 1 is).
#pragma once

#include <array>
#include <cstdint>

namespace tfnet::detail {

// Loopback 127/8, RFC 1918 (10/8, 172.16/12, 192.168/16), link-local
// 169.254/16 and CGNAT 100.64/10; the bytes in network order.
constexpr bool is_private_ipv4(const std::array<std::uint8_t, 4> &address) noexcept {
	const std::uint8_t first = address[0];
	const std::uint8_t second = address[1];
	return first == 127 || first == 10 || (first == 172 && (second & 0xF0) == 16) || (first == 192 && second == 168) ||
		(first == 169 && second == 254) || (first == 100 && (second & 0xC0) == 64);
}

// Loopback ::1, unique local fc00::/7 and link-local fe80::/10; an
// IPv4-mapped address (::ffff:a.b.c.d) as its IPv4 address.
constexpr bool is_private_ipv6(const std::array<std::uint8_t, 16> &address) noexcept {
	bool zero_up_to_ten = true;
	for (std::size_t i = 0; i < 10; ++i) {
		zero_up_to_ten = zero_up_to_ten && address[i] == 0;
	}
	if (zero_up_to_ten && address[10] == 0xFF && address[11] == 0xFF) {
		return is_private_ipv4({address[12], address[13], address[14], address[15]});
	}
	const bool loopback = zero_up_to_ten && address[10] == 0 && address[11] == 0 && address[12] == 0 &&
		address[13] == 0 && address[14] == 0 && address[15] == 1;
	const bool unique_local = (address[0] & 0xFE) == 0xFC;
	const bool link_local = address[0] == 0xFE && (address[1] & 0xC0) == 0x80;
	return loopback || unique_local || link_local;
}

}  // namespace tfnet::detail
