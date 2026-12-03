// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace tfdemo::detail {

// Decompressed buffers larger than this are refused: no engine buffer
// comes close, and a hostile size must not allocate gigabytes.
inline constexpr std::size_t kMaxDecompressedSize = 64 * 1024 * 1024;

// The engine's compressed buffers (COM_BufferToBufferDecompress): a four
// byte magic, "LZSS" (Valve's LZSS, followed by its own size) or "SNAP" (raw
// Snappy). Throws a ParseError when the data is broken, or its size (which
// its header tells, COM_GetUncompressedSize) is above `limit`.
std::vector<std::uint8_t> decompress(
	const std::uint8_t *data, std::size_t size, std::size_t limit = kMaxDecompressedSize);
// The same, and a ParseError of kind Malformed when the size is not
// `expected_size`; a header that tells more is refused before anything is
// decompressed.
std::vector<std::uint8_t> decompress_exactly(const std::uint8_t *data, std::size_t size, std::size_t expected_size);

std::vector<std::uint8_t> lzss_decompress(
	const std::uint8_t *data, std::size_t size, std::size_t limit = kMaxDecompressedSize);
std::vector<std::uint8_t> snappy_decompress(
	const std::uint8_t *data, std::size_t size, std::size_t limit = kMaxDecompressedSize);

}  // namespace tfdemo::detail
