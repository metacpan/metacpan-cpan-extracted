// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
#pragma once

#include <array>
#include <cstdint>
#include <deque>
#include <optional>
#include <variant>
#include <vector>

#include "tfdemo/bitwriter.hpp"
#include "tfdemo/netchan.hpp"

namespace tfnet {

// One end of a netchan, as CNetChan (engine/net_chan.cpp) keeps it: it
// numbers the packets it sends, cuts reliable data into fragments that go
// over eight subchannels and sends them again until the other end confirms
// them, and receives with a tfdemo::NetchanReceiver. It holds no socket:
// datagrams go in through receive() and come out of transmit().
class Channel {
public:
	// A channel whose packets carry the server's challenge from the handshake.
	explicit Channel(std::uint32_t challenge);

	// Messages that must arrive, in order: they go out with the next
	// transmit() that has room for them, and again until they are confirmed.
	void queue_reliable(const tfdemo::BitWriter &messages);

	// Takes a datagram of kind tfdemo::DatagramKind::Netchan from the other
	// end: what it confirms of the reliable data sent, and what it carries.
	// It drops what the receiver drops (NetchanReceiver::drop_reason), and a
	// packet that confirms reliable data sent after the packet it
	// acknowledges (DropReason::InvalidReliableState).
	// A tfdemo::ParseError when it is broken; the channel is then unchanged.
	std::variant<tfdemo::ReceivedPacket, tfdemo::DroppedPacket> receive(const tfdemo::Bytes &datagram);

	// The next datagram: the reliable data that may go out now, and then
	// the unreliable `messages` (a NET_Tick, user commands). Every call
	// sends a packet, which also confirms what was received.
	std::vector<std::uint8_t> transmit(const tfdemo::BitStream &messages = {});

	// Drops the reliable data not sent yet and the transfers being received,
	// as CNetChan::Clear does when a client starts its signon again.
	void clear();

	// Whether reliable data waits to be sent or confirmed.
	bool has_reliable_data() const noexcept;
	// The sequence number of the next packet transmit() sends.
	std::int32_t next_sequence() const noexcept { return out_sequence_; }
	const tfdemo::NetchanReceiver &receiver() const noexcept { return receiver_; }

private:
	// A block of reliable data of a stream (dataFragments_t).
	struct Fragments {
		tfdemo::BitWriter data;
		std::uint32_t fragment_count = 0;
		std::uint32_t acked = 0;  // fragments the other end confirmed
		std::uint32_t pending = 0;  // fragments sent and not yet confirmed
	};

	enum class SubchannelState : std::uint8_t { Free, ToSend, Waiting, Dirty };

	struct Subchannel {
		SubchannelState state = SubchannelState::Free;
		std::array<std::uint32_t, tfdemo::kTransferStreamCount> start_fragment{};
		std::array<std::uint32_t, tfdemo::kTransferStreamCount> fragment_count{};
		std::int32_t send_sequence = 0;

		void free() { *this = Subchannel{}; }
	};

	bool acknowledgements_are_valid(const tfdemo::NetchanHeader &header) const;
	void acknowledge(const tfdemo::NetchanHeader &header);
	void move_reliable_to_waiting_list();
	void fill_free_subchannel();
	std::optional<unsigned> subchannel_to_send() const;

	std::uint32_t challenge_;
	tfdemo::NetchanReceiver receiver_;
	std::int32_t out_sequence_ = 1;
	std::int32_t out_sequence_ack_ = 0;
	std::uint8_t out_reliable_state_ = 0;
	tfdemo::BitWriter reliable_;  // queued since the last transmit()
	// The waiting list of the messages stream; this channel sends no files.
	std::deque<Fragments> waiting_;
	std::array<Subchannel, tfdemo::kSubchannelCount> subchannels_{};
};

}  // namespace tfnet
