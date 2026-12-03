// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
#include "tfdemo/netchan.hpp"

#include <algorithm>
#include <limits>
#include <string>

#include "compression.hpp"
#include "crc32.hpp"
#include "tfdemo/bitwriter.hpp"
#include "tfdemo/messages.hpp"

namespace tfdemo {

namespace {

// The widths of the reliable data (engine/net_chan.cpp).
constexpr unsigned kSubchannelBits = 3;
constexpr unsigned kTransferSizeBits = 26;  // MAX_FILE_SIZE_BITS
constexpr unsigned kStartFragmentBits = kTransferSizeBits - 8;  // MAX_FILE_SIZE_BITS - FRAGMENT_BITS
constexpr unsigned kFragmentCountBits = 3;
constexpr std::uint32_t kMaxFragmentsPerChunk = (1u << kFragmentCountBits) - 1;
// NET_MAX_MESSAGE: the largest datagram, a netchan payload and its header.
constexpr std::size_t kMaxMessageBytes = (kMaxPayload + 9 + 15) / 16 * 16;
// NET_MAX_MESSAGE / MIN_SPLIT_SIZE: the most parts a split datagram has.
constexpr int kMaxSplitParts = static_cast<int>(kMaxMessageBytes / kMinSplitSize);
// The bit positions of the flags and the checksum in a netchan header.
constexpr std::size_t kFlagsBit = 64;
constexpr std::size_t kChecksumBit = 72;

std::uint32_t load_le32(const std::uint8_t *at) noexcept {
	return std::uint32_t(at[0]) | (std::uint32_t(at[1]) << 8) | (std::uint32_t(at[2]) << 16) |
		(std::uint32_t(at[3]) << 24);
}

std::uint16_t load_le16(const std::uint8_t *at) noexcept { return static_cast<std::uint16_t>(at[0] | (at[1] << 8)); }

void store_le32(std::vector<std::uint8_t> &out, std::uint32_t value) {
	for (int i = 0; i < 4; ++i) {
		out.push_back(static_cast<std::uint8_t>(value >> (8 * i)));
	}
}

void store_le16(std::vector<std::uint8_t> &out, std::uint16_t value) {
	out.push_back(static_cast<std::uint8_t>(value));
	out.push_back(static_cast<std::uint8_t>(value >> 8));
}

std::uint32_t fragments_of(std::size_t bytes) noexcept {
	return static_cast<std::uint32_t>((bytes + kFragmentSize - 1) / kFragmentSize);
}

// The bytes of fragments [start, start + count) of a transfer of `size`
// bytes: the last fragment is cut to the transfer's end. In 64 bits, so that
// no start and count wrap around to the last fragment; the callers check the
// range against the transfer's fragments first.
std::size_t chunk_length(std::uint32_t start, std::uint32_t count, std::size_t size) noexcept {
	std::uint64_t length = std::uint64_t(count) * kFragmentSize;
	const bool ends_the_transfer = std::uint64_t(start) + count == fragments_of(size);
	if (ends_the_transfer && size % kFragmentSize != 0) {
		length -= kFragmentSize - size % kFragmentSize;
	}
	return static_cast<std::size_t>(length);
}

// Every check a split part must pass before its number and data are used:
// a split size in [kMinSplitSize, kMaxSplitSize] (NET_GetLong's own check),
// a count of 1 to kMaxSplitParts, a number below it, and no more data than
// the split size. A ParseError of kind Malformed otherwise.
void require_valid_split_part(const SplitPart &part) {
	const std::string which = "split part " + std::to_string(part.number) + "/" + std::to_string(part.count) +
		" of sequence " + std::to_string(part.sequence);
	if (part.split_size < static_cast<int>(kMinSplitSize) || part.split_size > static_cast<int>(kMaxSplitSize)) {
		fail(ErrorKind::Malformed, which + " has a split size of " + std::to_string(part.split_size));
	}
	if (part.count <= 0 || part.count > kMaxSplitParts || part.number < 0 || part.number >= part.count) {
		fail(ErrorKind::Malformed, which + " is not a part of its datagram");
	}
	if (part.data.size() > static_cast<std::size_t>(part.split_size)) {
		fail(ErrorKind::Malformed, which + " carries more than its split size");
	}
}

}  // namespace

const char *to_string(DatagramKind kind) noexcept {
	switch (kind) {
	case DatagramKind::Connectionless: return "Connectionless";
	case DatagramKind::SplitPart: return "SplitPart";
	case DatagramKind::Compressed: return "Compressed";
	case DatagramKind::Netchan: return "Netchan";
	}
	return "Unknown";
}

const char *to_string(DropReason reason) noexcept {
	switch (reason) {
	case DropReason::BadChecksum: return "BadChecksum";
	case DropReason::WrongChallenge: return "WrongChallenge";
	case DropReason::MissingChallenge: return "MissingChallenge";
	case DropReason::Stale: return "Stale";
	case DropReason::InvalidReliableState: return "InvalidReliableState";
	}
	return "Unknown";
}

DatagramKind datagram_kind(const std::uint8_t *data, std::size_t size) {
	if (size < 4) {
		fail(ErrorKind::Truncated, "a datagram of " + std::to_string(size) + " bytes has no header");
	}
	switch (static_cast<std::int32_t>(load_le32(data))) {
	case kConnectionlessHeader: return DatagramKind::Connectionless;
	case kSplitPacketHeader: return DatagramKind::SplitPart;
	case kCompressedPacketHeader: return DatagramKind::Compressed;
	default: return DatagramKind::Netchan;
	}
}

std::vector<std::uint8_t> decompress_datagram(const std::uint8_t *data, std::size_t size) {
	if (datagram_kind(data, size) != DatagramKind::Compressed) {
		fail(ErrorKind::State, "not a compressed datagram");
	}
	// NET_ReceiveDatagram refuses one whose header tells more than NET_MAX_PAYLOAD.
	std::vector<std::uint8_t> datagram = detail::decompress(data + 4, size - 4, kMaxPayload);
	if (datagram.empty()) {
		fail(ErrorKind::Malformed, "a compressed datagram holds " + std::to_string(datagram.size()) + " bytes");
	}
	return datagram;
}

SplitPart read_split_part(const std::uint8_t *data, std::size_t size) {
	if (datagram_kind(data, size) != DatagramKind::SplitPart) {
		fail(ErrorKind::State, "not a split datagram");
	}
	if (size < kSplitHeaderBytes) {
		fail(ErrorKind::Truncated, "a split part of " + std::to_string(size) + " bytes has no header");
	}
	SplitPart part;
	part.sequence = static_cast<std::int32_t>(load_le32(data + 4));
	const std::uint16_t id = load_le16(data + 8);
	part.number = id >> 8;
	part.count = id & 0xFF;
	part.split_size = load_le16(data + 10);
	part.data.assign(data + kSplitHeaderBytes, data + size);
	require_valid_split_part(part);
	return part;
}

std::vector<std::vector<std::uint8_t>> split_datagram(
	const std::vector<std::uint8_t> &datagram, std::int32_t sequence, std::size_t max_routable) {
	if (max_routable < kMinSplitSize + kSplitHeaderBytes || max_routable > kMaxRoutablePayload) {
		fail(ErrorKind::Unsupported, "split parts of " + std::to_string(max_routable) + " bytes");
	}
	const std::size_t split_size = max_routable - kSplitHeaderBytes;
	const std::size_t count = (datagram.size() + split_size - 1) / split_size;
	if (count == 0 || count > 0xFF) {
		fail(ErrorKind::Unsupported, "a datagram of " + std::to_string(datagram.size()) + " bytes cannot be split");
	}
	std::vector<std::vector<std::uint8_t>> parts;
	for (std::size_t number = 0; number < count; ++number) {
		std::vector<std::uint8_t> part;
		store_le32(part, static_cast<std::uint32_t>(kSplitPacketHeader));
		store_le32(part, static_cast<std::uint32_t>(sequence));
		store_le16(part, static_cast<std::uint16_t>((number << 8) | count));
		store_le16(part, static_cast<std::uint16_t>(split_size));
		const std::size_t begin = number * split_size;
		const std::size_t end = std::min(begin + split_size, datagram.size());
		part.insert(part.end(), datagram.begin() + static_cast<std::ptrdiff_t>(begin),
			datagram.begin() + static_cast<std::ptrdiff_t>(end));
		parts.push_back(std::move(part));
	}
	return parts;
}

std::optional<std::vector<std::uint8_t>> SplitReassembler::add(const SplitPart &part) {
	// A part may be built by hand: its number and data size index the buffers.
	require_valid_split_part(part);
	if (!sequence_ || *sequence_ != part.sequence) {
		sequence_ = part.sequence;
		missing_ = part.count;
		split_size_ = part.split_size;
	}
	// NET_GetLong ignores a part whose split size differs from the first's.
	if (part.split_size != split_size_) {
		return std::nullopt;
	}
	if (part_sequences_.empty()) {
		part_sequences_.resize(static_cast<std::size_t>(kMaxSplitParts));
	}
	const auto number = static_cast<std::size_t>(part.number);
	if (part_sequences_[number] != part.sequence) {
		if (part.number == part.count - 1) {
			total_size_ =
				static_cast<std::size_t>(part.count - 1) * static_cast<std::size_t>(split_size_) + part.data.size();
		}
		part_sequences_[number] = part.sequence;
		--missing_;
	}
	const std::size_t offset = number * static_cast<std::size_t>(split_size_);
	if (buffer_.size() < offset + part.data.size()) {
		buffer_.resize(offset + part.data.size());
	}
	std::copy(part.data.begin(), part.data.end(), buffer_.begin() + static_cast<std::ptrdiff_t>(offset));
	if (missing_ > 0) {
		return std::nullopt;
	}
	sequence_.reset();
	if (total_size_ > kMaxMessageBytes) {
		fail(ErrorKind::Malformed,
			"split datagram " + std::to_string(part.sequence) + " of " + std::to_string(total_size_) + " bytes");
	}
	if (total_size_ > buffer_.size()) {
		fail(ErrorKind::Malformed, "split datagram " + std::to_string(part.sequence) + " lacks its last part");
	}
	return std::vector<std::uint8_t>(buffer_.begin(), buffer_.begin() + static_cast<std::ptrdiff_t>(total_size_));
}

std::uint16_t netchan_checksum(const std::uint8_t *data, std::size_t size) noexcept {
	const std::uint32_t crc = detail::crc32(data, size);
	return static_cast<std::uint16_t>((crc & 0xFFFF) ^ (crc >> 16));
}

NetchanHeader read_netchan_header(BitStream &stream) {
	NetchanHeader header;
	header.sequence = stream.read_i32();
	header.ack = stream.read_i32();
	header.flags = stream.read_u8();
	header.checksum = stream.read_u16();
	if ((header.flags & (PacketFlag::Compressed | PacketFlag::Encrypted | PacketFlag::Split)) != 0) {
		fail(ErrorKind::Unsupported,
			"netchan packet " + std::to_string(header.sequence) + " is flagged compressed, encrypted or split");
	}
	header.reliable_state = stream.read_u8();
	if ((header.flags & PacketFlag::Choked) != 0) {
		header.choked = stream.read_u8();
	}
	if ((header.flags & PacketFlag::Challenge) != 0) {
		header.challenge = stream.read_u32();
	}
	return header;
}

std::optional<std::pair<std::size_t, std::size_t>> NetchanReceiver::progress(TransferStream stream) const {
	const auto &transfer = transfers_[static_cast<std::size_t>(stream)];
	if (!transfer) {
		return std::nullopt;
	}
	const std::size_t size = transfer->size;
	return std::make_pair(std::min(std::size_t(transfer->received_fragments) * kFragmentSize, size), size);
}

std::optional<DropReason> NetchanReceiver::drop_reason(const NetchanHeader &header, const Bytes &datagram) const {
	if (datagram.size() < kNetchanHeaderBytes) {
		fail(ErrorKind::Truncated, "a netchan packet of " + std::to_string(datagram.size()) + " bytes");
	}
	const std::uint16_t checksum =
		netchan_checksum(datagram.data() + kNetchanHeaderBytes, datagram.size() - kNetchanHeaderBytes);
	if (checksum != header.checksum) {
		return DropReason::BadChecksum;
	}
	if (header.challenge && challenge_ && *header.challenge != *challenge_) {
		return DropReason::WrongChallenge;
	}
	if (!header.challenge && saw_challenge_) {
		return DropReason::MissingChallenge;
	}
	if (header.sequence <= last_sequence_) {
		return DropReason::Stale;
	}
	return std::nullopt;
}

std::variant<ReceivedPacket, DroppedPacket> NetchanReceiver::receive(const Bytes &datagram) {
	if (datagram.size() < kNetchanHeaderBytes) {
		fail(ErrorKind::Truncated, "a netchan packet of " + std::to_string(datagram.size()) + " bytes");
	}
	if (datagram_kind(datagram.data(), datagram.size()) != DatagramKind::Netchan) {
		fail(ErrorKind::State, "not a netchan packet");
	}
	BitStream stream(datagram);
	ReceivedPacket packet;
	packet.header = read_netchan_header(stream);
	const NetchanHeader &header = packet.header;
	if (const std::optional<DropReason> reason = drop_reason(header, datagram)) {
		return DroppedPacket{*reason, header.sequence};
	}

	// Every chunk is read before anything changes, so that a packet that turns
	// out truncated leaves the receiver as it was.
	std::vector<ChunkRead> chunks;
	unsigned subchannel = 0;
	if (header.has_reliable_data()) {
		subchannel = stream.read_bits(kSubchannelBits);
		for (std::size_t index = 0; index < kTransferStreamCount; ++index) {
			if (!stream.read_bool()) {
				continue;
			}
			chunks.push_back(read_chunk(stream, index));
			if (chunks.back().error) {
				break;  // ReadSubChannelData failed: the engine reads no further
			}
		}
	}
	const BitStream messages = stream.rest();

	packet.lost_before = static_cast<int>(std::max<std::int64_t>(std::numeric_limits<int>::min(),
		std::int64_t(header.sequence) - (std::int64_t(last_sequence_) + header.choked.value_or(0) + 1)));
	last_sequence_ = header.sequence;
	saw_challenge_ = saw_challenge_ || header.challenge.has_value();
	for (ChunkRead &chunk : chunks) {
		packet.reliable_error = apply_chunk(std::move(chunk));
		if (packet.reliable_error) {
			return packet;  // not acknowledged, and the messages dropped
		}
	}
	if (header.has_reliable_data()) {
		reliable_state_ = static_cast<std::uint8_t>(reliable_state_ ^ (1u << subchannel));
		packet.reliable_error = complete_transfers(packet.transfers);
	}
	if (!packet.reliable_error) {
		packet.messages = messages;
	}
	return packet;
}

NetchanReceiver::ChunkRead NetchanReceiver::read_chunk(BitStream &stream, std::size_t index) const {
	ChunkRead chunk;
	chunk.index = index;
	const bool single_block = !stream.read_bool();
	std::uint32_t start = 0;
	std::uint32_t count = 0;
	if (!single_block) {
		start = stream.read_bits(kStartFragmentBits);
		count = stream.read_bits(kFragmentCountBits);
	}
	const auto &current = transfers_[index];
	const Transfer *transfer = current.has_value() ? &current.value() : nullptr;
	if (start == 0) {
		Transfer started;
		if (!single_block && stream.read_bool()) {
			FileTransferInfo file;
			file.transfer_id = stream.read_u32();
			file.name = stream.read_string();
			started.file = std::move(file);
		}
		if (stream.read_bool()) {
			started.uncompressed_size = stream.read_bits(kTransferSizeBits);
		}
		const std::uint32_t bytes = single_block ? stream.read_var_u32() : stream.read_bits(kTransferSizeBits);
		// A transfer under way is abandoned, as the engine aborts it.
		chunk.abandons_transfer = true;
		if (bytes > kMaxTransferBytes) {
			chunk.error = "a transfer of " + std::to_string(bytes) + " bytes";
			return chunk;
		}
		started.size = bytes;
		started.fragment_count = fragments_of(bytes);
		if (single_block) {
			count = started.fragment_count;
		}
		chunk.started = std::move(started);
		transfer = &*chunk.started;
	} else if (!transfer) {
		// Its first fragment was lost; the sender sends the chunk again.
		chunk.error = "fragment " + std::to_string(start) + " of a transfer whose start did not arrive";
		return chunk;
	}
	if (start + count > transfer->fragment_count) {
		chunk.error = "fragments " + std::to_string(start) + "+" + std::to_string(count) + " of a transfer of " +
			std::to_string(transfer->fragment_count);
		return chunk;
	}
	chunk.offset = std::size_t(start) * kFragmentSize;
	const std::size_t length = chunk_length(start, count, transfer->size);
	if (length == 0 || chunk.offset + length > transfer->size) {
		chunk.error = "an empty or oversized chunk at fragment " + std::to_string(start);
		chunk.drops_transfer = true;
		return chunk;
	}
	chunk.data = stream.read_bytes(length);
	chunk.count = count;
	return chunk;
}

std::optional<std::string> NetchanReceiver::apply_chunk(ChunkRead chunk) {
	auto &transfer = transfers_[chunk.index];
	if (chunk.abandons_transfer) {
		transfer.reset();
	}
	if (chunk.started) {
		transfer = std::move(chunk.started);
	}
	if (chunk.error) {
		if (chunk.drops_transfer) {
			transfer.reset();
		}
		return chunk.error;
	}
	// read_chunk only passes data for a transfer under way or started by it.
	if (!transfer) {
		fail(ErrorKind::State, "a chunk of no transfer");
	}
	transfer->chunks.emplace_back(chunk.offset, std::move(chunk.data));
	transfer->received_fragments += chunk.count;
	return std::nullopt;
}

std::vector<std::uint8_t> NetchanReceiver::Transfer::joined() const {
	std::vector<std::uint8_t> bytes(size, 0);
	// In their order of arrival: a chunk received again overwrites, as the
	// engine copies every chunk into its buffer.
	for (const auto &[offset, data] : chunks) {
		std::copy(data.begin(), data.end(), bytes.begin() + static_cast<std::ptrdiff_t>(offset));
	}
	return bytes;
}

std::optional<std::string> NetchanReceiver::complete_transfers(std::vector<ReliableTransfer> &transfers) {
	for (std::size_t index = 0; index < kTransferStreamCount; ++index) {
		auto &transfer = transfers_[index];
		if (!transfer || transfer->received_fragments < transfer->fragment_count) {
			continue;
		}
		if (transfer->received_fragments > transfer->fragment_count) {
			transfer.reset();
			return "more fragments than the transfer has";
		}
		ReliableTransfer done;
		done.stream = static_cast<TransferStream>(index);
		done.file = std::move(transfer->file);
		std::vector<std::uint8_t> bytes = transfer->joined();
		if (transfer->uncompressed_size) {
			done.compressed_size = bytes.size();
			try {
				done.data =
					Bytes::take(detail::decompress_exactly(bytes.data(), bytes.size(), *transfer->uncompressed_size));
			} catch (const ParseError &error) {
				transfer.reset();
				return std::string("a transfer that does not decompress: ") + error.what();
			}
		} else {
			done.data = Bytes::take(std::move(bytes));
		}
		transfer.reset();
		transfers.push_back(std::move(done));
	}
	return std::nullopt;
}

namespace {

void write_chunk(BitWriter &out, const OutgoingChunk &chunk) {
	const std::size_t size = chunk.data.size();
	const std::uint32_t total = fragments_of(size);
	if (size == 0 || size > kMaxTransferBytes) {
		fail(ErrorKind::Unsupported, "a transfer of " + std::to_string(size) + " bytes");
	}
	const bool inside_the_transfer =
		chunk.start_fragment <= total && chunk.fragment_count <= total - chunk.start_fragment;
	if (chunk.fragment_count == 0 || !inside_the_transfer) {
		fail(ErrorKind::Unsupported,
			"fragments " + std::to_string(chunk.start_fragment) + "+" + std::to_string(chunk.fragment_count) +
				" of a transfer of " + std::to_string(total));
	}
	const bool single_block = chunk.fragment_count == total && !chunk.file;
	if (!single_block && chunk.fragment_count > kMaxFragmentsPerChunk) {
		fail(ErrorKind::Unsupported, std::to_string(chunk.fragment_count) + " fragments in one chunk");
	}
	const auto write_compression = [&] {
		out.write_bool(chunk.uncompressed_size.has_value());
		if (chunk.uncompressed_size) {
			out.write_checked_bits(*chunk.uncompressed_size, kTransferSizeBits, "the uncompressed size of a transfer");
		}
	};
	if (single_block) {
		out.write_bool(false);
		write_compression();
		out.write_var_u32(static_cast<std::uint32_t>(size));
	} else {
		out.write_bool(true);
		out.write_checked_bits(chunk.start_fragment, kStartFragmentBits, "a start fragment");
		out.write_bits(chunk.fragment_count, kFragmentCountBits);
		if (chunk.start_fragment == 0) {
			out.write_bool(chunk.file.has_value());
			if (chunk.file) {
				out.write_u32(chunk.file->transfer_id);
				out.write_string(chunk.file->name);
			}
			write_compression();
			out.write_bits(static_cast<std::uint32_t>(size), kTransferSizeBits);
		}
	}
	const std::size_t offset = std::size_t(chunk.start_fragment) * kFragmentSize;
	out.write_bytes(chunk.data.data() + offset, chunk_length(chunk.start_fragment, chunk.fragment_count, size));
}

}  // namespace

std::vector<std::uint8_t> write_netchan_packet(const OutgoingPacket &packet) {
	BitWriter out;
	out.write_i32(packet.sequence);
	out.write_i32(packet.ack);
	out.write_u8(0);  // the flags, written below
	out.write_u16(0);  // the checksum, written below
	std::uint8_t flags = PacketFlag::Challenge;
	out.write_u8(packet.reliable_state);
	if (packet.choked > 0) {
		flags |= PacketFlag::Choked;
		out.write_u8(packet.choked);
	}
	out.write_u32(packet.challenge);
	if (packet.subchannel) {
		if (*packet.subchannel >= kSubchannelCount) {
			fail(ErrorKind::Unsupported, "subchannel " + std::to_string(*packet.subchannel));
		}
		flags |= PacketFlag::Reliable;
		out.write_bits(*packet.subchannel, kSubchannelBits);
		for (const auto &chunk : packet.chunks) {
			out.write_bool(chunk.has_value());
			if (chunk) {
				write_chunk(out, *chunk);
			}
		}
	}
	out.write_stream(BitStream(packet.messages));
	while (out.bit_count() < kMinRoutablePayload * 8) {
		out.write_bits(static_cast<std::uint32_t>(MessageType::Nop), kMessageTypeBits);
	}
	// No partial message type may be left in the last byte.
	const std::size_t partial = out.bit_count() % 8;
	if (partial > 0 && partial <= 8 - kMessageTypeBits) {
		out.write_bits(static_cast<std::uint32_t>(MessageType::Nop), kMessageTypeBits);
	}
	const unsigned pad_bits = static_cast<unsigned>((8 - out.bit_count() % 8) % 8);
	if (pad_bits > 0) {
		flags |= static_cast<std::uint8_t>((pad_bits << 5) & 0xFF);
		out.write_bits((1u << pad_bits) - 1, pad_bits);
	}
	if (out.bit_count() / 8 > kMaxPayload) {
		fail(ErrorKind::Unsupported, "a netchan packet of " + std::to_string(out.bit_count() / 8) + " bytes");
	}
	out.overwrite_bits(kFlagsBit, flags, 8);
	const std::vector<std::uint8_t> &bytes = out.bytes();
	out.overwrite_bits(
		kChecksumBit, netchan_checksum(bytes.data() + kNetchanHeaderBytes, bytes.size() - kNetchanHeaderBytes), 16);
	return out.take_bytes();
}

}  // namespace tfdemo
