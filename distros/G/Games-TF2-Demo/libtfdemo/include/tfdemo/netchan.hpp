// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
//
// The datagrams of a live connection (engine/net_chan.cpp, engine/net_ws.cpp):
// what a UDP payload is, split and compressed datagrams, and netchan packets
// with their header, reliable data and messages. Everything here reads and
// writes bytes; sockets, timing and the sending side's resends are the
// business of a connection (libtfnet) or of the caller.
#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <utility>
#include <variant>
#include <vector>

#include "tfdemo/bitstream.hpp"

namespace tfdemo {

// The first four bytes of a datagram that is no netchan packet.
inline constexpr std::int32_t kConnectionlessHeader = -1;  // CONNECTIONLESS_HEADER
inline constexpr std::int32_t kSplitPacketHeader = -2;  // NET_HEADER_FLAG_SPLITPACKET
inline constexpr std::int32_t kCompressedPacketHeader = -3;  // NET_HEADER_FLAG_COMPRESSEDPACKET

// The flags byte of a netchan packet (common/protocol.h, PACKET_FLAG_*).
// Its bits 5 to 7 also carry the number of one bits that pad the packet to
// whole bytes (ENCODE_PAD_BITS); the challenge bit stays set below them,
// since every packet carries the challenge.
namespace PacketFlag {
inline constexpr std::uint8_t Reliable = 1u << 0;
inline constexpr std::uint8_t Compressed = 1u << 1;
inline constexpr std::uint8_t Encrypted = 1u << 2;
inline constexpr std::uint8_t Split = 1u << 3;
inline constexpr std::uint8_t Choked = 1u << 4;
inline constexpr std::uint8_t Challenge = 1u << 5;
}  // namespace PacketFlag

inline constexpr unsigned kSubchannelCount = 8;  // MAX_SUBCHANNELS
inline constexpr unsigned kTransferStreamCount = 2;  // MAX_STREAMS
inline constexpr std::uint32_t kFragmentSize = 256;  // FRAGMENT_SIZE
inline constexpr std::uint32_t kMaxTransferBytes = (1u << 26) - 1;  // MAX_FILE_SIZE
inline constexpr std::size_t kMaxRoutablePayload = 1260;  // MAX_ROUTABLE_PAYLOAD
inline constexpr std::size_t kMinRoutablePayload = 16;  // MIN_ROUTABLE_PAYLOAD
inline constexpr std::size_t kMaxPayload = 288000;  // NET_MAX_PAYLOAD
inline constexpr std::size_t kNetchanHeaderBytes = 11;  // sequence, ack, flags, checksum
inline constexpr std::size_t kSplitHeaderBytes = 12;  // SPLITPACKET
inline constexpr std::size_t kMinSplitSize = 576 - kSplitHeaderBytes;  // MIN_SPLIT_SIZE
inline constexpr std::size_t kMaxSplitSize = kMaxRoutablePayload - kSplitHeaderBytes;  // MAX_SPLIT_SIZE

// The two streams of reliable data: net messages, and files.
enum class TransferStream : std::uint8_t {
	Messages = 0,  // FRAG_NORMAL_STREAM
	File = 1,  // FRAG_FILE_STREAM
};

// ---------------------------------------------------------------- datagrams

enum class DatagramKind : std::uint8_t {
	Connectionless,  // starts with kConnectionlessHeader (tfdemo/connectionless.hpp)
	SplitPart,  // one part of a larger datagram
	Compressed,  // a datagram compressed as a whole
	Netchan,  // a netchan packet: a sequence number first
};

const char *to_string(DatagramKind kind) noexcept;

// What a datagram is, by its first four bytes; a ParseError of kind
// Truncated for fewer than four.
DatagramKind datagram_kind(const std::uint8_t *data, std::size_t size);

// The datagram that a datagram of kind Compressed holds, decompressed as
// NET_ReceiveDatagram does (LZSS or Snappy). A ParseError when it is broken
// or larger than kMaxPayload.
std::vector<std::uint8_t> decompress_datagram(const std::uint8_t *data, std::size_t size);

// One part of a split datagram.
struct SplitPart {
	std::int32_t sequence = 0;  // the sender's split sequence, shared by all parts
	int number = 0;  // 0 to count - 1
	int count = 0;
	// The data bytes of every part but the last, which may be shorter.
	int split_size = 0;
	std::vector<std::uint8_t> data;
};

// Reads a datagram of kind SplitPart. A ParseError of kind Malformed for a
// split size outside [kMinSplitSize, kMaxSplitSize], a count of 0, a number
// not below its count, or more data than its split size (NET_GetLong checks
// only the split size).
SplitPart read_split_part(const std::uint8_t *data, std::size_t size);

// The datagram split into parts of at most `max_routable` bytes, header
// included, as NET_SendLong splits a datagram larger than that. A ParseError
// of kind Unsupported for a size the parts cannot carry.
std::vector<std::vector<std::uint8_t>> split_datagram(
	const std::vector<std::uint8_t> &datagram, std::int32_t sequence, std::size_t max_routable = kMaxRoutablePayload);

// Joins the parts of the split datagrams of one sender, as NET_GetLong
// does: one datagram at a time; a part of another sequence starts that
// sequence over, and a part received twice counts once. A ParseError of
// kind Malformed for a datagram larger than the engine takes
// (NET_MAX_MESSAGE).
class SplitReassembler {
public:
	// The whole datagram once its last missing part arrived, nothing before.
	// A part, also one built by hand, must pass the checks of
	// read_split_part, and its count must not exceed the parts of
	// NET_MAX_MESSAGE; otherwise a ParseError of kind Malformed, and nothing
	// changes.
	std::optional<std::vector<std::uint8_t>> add(const SplitPart &part);

private:
	std::optional<std::int32_t> sequence_;
	int missing_ = 0;
	int split_size_ = 0;
	std::size_t total_size_ = 0;
	// Per part number, the sequence it was last received for.
	std::vector<std::optional<std::int32_t>> part_sequences_;
	std::vector<std::uint8_t> buffer_;
};

// ----------------------------------------------------------- netchan packets

// The header of a netchan packet, up to the reliable data.
struct NetchanHeader {
	std::int32_t sequence = 0;  // this packet's number
	std::int32_t ack = 0;  // the newest packet of the other side that the sender received
	std::uint8_t flags = 0;  // PacketFlag bits
	std::uint16_t checksum = 0;  // over every byte behind it
	// One bit per subchannel of the other side, flipped by the sender for
	// every reliable data it received on it.
	std::uint8_t reliable_state = 0;
	std::optional<std::uint8_t> choked;  // packets the sender held back before this one
	std::optional<std::uint32_t> challenge;  // the server's challenge from the handshake

	bool has_reliable_data() const noexcept { return (flags & PacketFlag::Reliable) != 0; }
};

// The netchan checksum of bytes: their CRC32 folded to 16 bits
// (BufferToShortChecksum).
std::uint16_t netchan_checksum(const std::uint8_t *data, std::size_t size) noexcept;

// Reads the header of a netchan packet from the start of `stream`, which
// is left at the reliable data (or the messages). A ParseError of kind
// Unsupported for a packet flagged compressed, encrypted or split, which
// no engine of protocol 24 sends.
NetchanHeader read_netchan_header(BitStream &stream);

// A file sent over the file stream.
struct FileTransferInfo {
	std::uint32_t transfer_id = 0;
	std::string name;
};

// Reliable data that arrived completely: one transfer of a stream.
struct ReliableTransfer {
	TransferStream stream = TransferStream::Messages;
	std::optional<FileTransferInfo> file;
	// The bytes on the wire, when the transfer was compressed.
	std::optional<std::size_t> compressed_size;
	// The data, decompressed: net messages for TransferStream::Messages.
	Bytes data;
};

// A netchan packet as a receiver takes it.
struct ReceivedPacket {
	NetchanHeader header;
	// Packets of the sender lost between the one before and this one (not
	// counting the choked ones it held back).
	int lost_before = 0;
	// The transfers this packet completed, messages stream first.
	std::vector<ReliableTransfer> transfers;
	// Set when the packet's reliable data was refused, as the engine refuses
	// a fragment out of order or out of bounds, or a transfer that does not
	// decompress; the sender sends it again. The packet's messages are then
	// dropped too, as the engine drops them.
	std::optional<std::string> reliable_error;
	// The net messages behind the reliable data.
	BitStream messages;
};

// Why a receiver dropped a packet whole.
enum class DropReason : std::uint8_t {
	BadChecksum,  // corrupted on the way
	WrongChallenge,  // not of this connection
	MissingChallenge,  // no challenge after packets that had one
	Stale,  // a duplicate, or older than a packet already received
	// The packet acknowledges reliable data of a packet the other side
	// never received (CNetChan's check of the sending side; a
	// NetchanReceiver alone never drops for it).
	InvalidReliableState,
};

const char *to_string(DropReason reason) noexcept;

struct DroppedPacket {
	DropReason reason = DropReason::Stale;
	std::int32_t sequence = 0;
};

// The receiving end of one direction of a netchan, as CNetChan receives:
// it drops what the engine drops, keeps the reliable state that tells the
// sender what arrived, and joins the fragments of reliable transfers. It is
// what a client keeps between packets, and what a capture decoder keeps per
// direction.
class NetchanReceiver {
public:
	// A receiver that takes packets with any challenge (a capture decoder).
	NetchanReceiver() = default;
	// A receiver of one connection, whose packets must carry `challenge`.
	explicit NetchanReceiver(std::uint32_t challenge) : challenge_(challenge) {}

	// Takes a datagram of kind Netchan. A ParseError when it is truncated or
	// contradicts the format; the receiver's state is then unchanged (its
	// reliable data is read whole before any of it is applied).
	std::variant<ReceivedPacket, DroppedPacket> receive(const Bytes &datagram);
	// Why receive() would drop the netchan packet `datagram`, whose header
	// read_netchan_header read, nothing when it would take it: CNetChan's
	// checks of the checksum, the challenge and the sequence. For a sending
	// side that adds checks of its own before the receiver takes a packet
	// (tfnet::Channel). A ParseError of kind Truncated for a datagram
	// shorter than a header.
	std::optional<DropReason> drop_reason(const NetchanHeader &header, const Bytes &datagram) const;

	// The sequence of the newest packet taken, 0 before the first.
	std::int32_t last_sequence() const noexcept { return last_sequence_; }
	// The reliable state to send back in every packet (NetchanHeader::reliable_state).
	std::uint8_t reliable_state() const noexcept { return reliable_state_; }
	// The bytes received so far of the transfer under way on a stream, and
	// its size; nothing when no transfer is under way.
	std::optional<std::pair<std::size_t, std::size_t>> progress(TransferStream stream) const;
	// Abandons the transfers under way, as CNetChan::Clear does when a client
	// starts its signon again (a level change).
	void clear_transfers() noexcept { transfers_ = {}; }

private:
	struct Transfer {
		std::size_t size = 0;  // bytes on the wire
		// The chunks received, by offset, in their order of arrival. They
		// are joined only once every fragment arrived, so that a start that
		// merely claims a large size allocates nothing for it.
		std::vector<std::pair<std::size_t, std::vector<std::uint8_t>>> chunks;
		std::uint32_t fragment_count = 0;
		std::uint32_t received_fragments = 0;
		std::optional<std::uint32_t> uncompressed_size;
		std::optional<FileTransferInfo> file;

		// The transfer's bytes from its chunks.
		std::vector<std::uint8_t> joined() const;
	};

	// One stream's chunk of a packet as read, before it changes anything.
	struct ChunkRead {
		std::size_t index = 0;
		bool abandons_transfer = false;  // it starts a transfer: the one under way goes
		std::optional<Transfer> started;
		std::optional<std::string> error;  // refused, as ReadSubChannelData refuses it
		bool drops_transfer = false;  // the refusal also drops the transfer
		std::size_t offset = 0;
		std::uint32_t count = 0;
		std::vector<std::uint8_t> data;
	};

	ChunkRead read_chunk(BitStream &stream, std::size_t index) const;
	std::optional<std::string> apply_chunk(ChunkRead chunk);
	std::optional<std::string> complete_transfers(std::vector<ReliableTransfer> &transfers);

	std::optional<std::uint32_t> challenge_;
	bool saw_challenge_ = false;
	std::int32_t last_sequence_ = 0;
	std::uint8_t reliable_state_ = 0;
	std::array<std::optional<Transfer>, kTransferStreamCount> transfers_;
};

// The fragments of one stream that an outgoing packet carries: [start,
// start + count) of the transfer's data.
struct OutgoingChunk {
	Bytes data;  // the whole transfer, compressed when uncompressed_size is set
	std::optional<FileTransferInfo> file;
	std::optional<std::uint32_t> uncompressed_size;
	std::uint32_t start_fragment = 0;
	std::uint32_t fragment_count = 0;
};

// Everything a netchan packet carries.
struct OutgoingPacket {
	std::int32_t sequence = 0;
	std::int32_t ack = 0;
	std::uint8_t reliable_state = 0;
	std::uint8_t choked = 0;
	std::uint32_t challenge = 0;
	// The subchannel of the reliable data, when there is some.
	std::optional<unsigned> subchannel;
	std::array<std::optional<OutgoingChunk>, kTransferStreamCount> chunks;
	// The net messages behind the reliable data.
	BitStream messages;
};

// Writes a netchan packet as CNetChan::SendDatagram does: the header with
// the challenge, the reliable data (a single block when a chunk holds all
// of a transfer that is no file), the messages, padding with net_NOP up to
// kMinRoutablePayload bytes and so that no partial message type is left,
// one bits to the last byte, and the checksum. A ParseError of kind
// Unsupported for chunks outside their data or a packet larger than
// kMaxPayload.
std::vector<std::uint8_t> write_netchan_packet(const OutgoingPacket &packet);

}  // namespace tfdemo
