// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
#pragma once

#include <cstddef>
#include <cstdint>

namespace tfdemo::detail {

// The engine's CRC32 (tier1/checksum_crc.cpp): the IEEE 802.3 polynomial,
// reflected, started at 0xFFFFFFFF and inverted at the end. A Crc32 is fed
// piece by piece; crc32() does it for one buffer.
class Crc32 {
public:
	void add(const void *data, std::size_t size) noexcept;
	std::uint32_t value() const noexcept { return state_ ^ 0xFFFFFFFFu; }

private:
	std::uint32_t state_ = 0xFFFFFFFFu;
};

std::uint32_t crc32(const void *data, std::size_t size) noexcept;

}  // namespace tfdemo::detail
