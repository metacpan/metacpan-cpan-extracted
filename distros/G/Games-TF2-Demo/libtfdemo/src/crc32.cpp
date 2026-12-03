// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
#include "crc32.hpp"

#include <array>

namespace tfdemo::detail {

namespace {

constexpr std::uint32_t kPolynomial = 0xEDB88320u;

constexpr std::array<std::uint32_t, 256> make_table() noexcept {
	std::array<std::uint32_t, 256> table{};
	for (std::uint32_t i = 0; i < 256; ++i) {
		std::uint32_t value = i;
		for (int bit = 0; bit < 8; ++bit) {
			value = (value & 1) ? (value >> 1) ^ kPolynomial : value >> 1;
		}
		table[i] = value;
	}
	return table;
}

constexpr std::array<std::uint32_t, 256> kTable = make_table();

}  // namespace

void Crc32::add(const void *data, std::size_t size) noexcept {
	const auto *bytes = static_cast<const std::uint8_t *>(data);
	for (std::size_t i = 0; i < size; ++i) {
		state_ = kTable[(state_ ^ bytes[i]) & 0xFF] ^ (state_ >> 8);
	}
}

std::uint32_t crc32(const void *data, std::size_t size) noexcept {
	Crc32 crc;
	crc.add(data, size);
	return crc.value();
}

}  // namespace tfdemo::detail
