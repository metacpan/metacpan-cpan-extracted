// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
#include "tfnet/channel.hpp"

#include <algorithm>

namespace tfnet {

namespace {

using tfdemo::kFragmentSize;

// Reliable bytes per packet: net_maxfragments' default, MAX_ROUTABLE_PAYLOAD.
constexpr std::uint32_t kFragmentsPerPacket = static_cast<std::uint32_t>(tfdemo::kMaxRoutablePayload) / kFragmentSize;
constexpr std::size_t kMessagesStream = static_cast<std::size_t>(tfdemo::TransferStream::Messages);

std::uint32_t fragments_of(std::size_t bits) noexcept {
	const std::size_t bytes = (bits + 7) / 8;
	return static_cast<std::uint32_t>((bytes + kFragmentSize - 1) / kFragmentSize);
}

std::size_t padded_bytes(std::size_t bits) noexcept { return ((bits + 7) / 8 + 3) / 4 * 4; }

}  // namespace

Channel::Channel(std::uint32_t challenge) : challenge_(challenge), receiver_(challenge) {}

void Channel::queue_reliable(const tfdemo::BitWriter &messages) {
	tfdemo::BitStream bits = messages.stream();
	reliable_.write_stream(bits);
}

bool Channel::has_reliable_data() const noexcept { return reliable_.bit_count() > 0 || !waiting_.empty(); }

// The checks of CNetChan::ProcessPacketHeader that the receiver does not
// make: a subchannel whose data the other end confirms although it was sent
// after the packet the other end acknowledges.
bool Channel::acknowledgements_are_valid(const tfdemo::NetchanHeader &header) const {
	for (unsigned i = 0; i < tfdemo::kSubchannelCount; ++i) {
		const unsigned bit = 1u << i;
		const Subchannel &subchannel = subchannels_[i];
		const bool confirmed = (out_reliable_state_ & bit) == (header.reliable_state & bit);
		if (confirmed && subchannel.state != SubchannelState::Dirty && subchannel.send_sequence > header.ack) {
			return false;
		}
	}
	return true;
}

void Channel::acknowledge(const tfdemo::NetchanHeader &header) {
	for (unsigned i = 0; i < tfdemo::kSubchannelCount; ++i) {
		const unsigned bit = 1u << i;
		Subchannel &subchannel = subchannels_[i];
		const bool confirmed = (out_reliable_state_ & bit) == (header.reliable_state & bit);
		if (confirmed) {
			if (subchannel.state == SubchannelState::Waiting) {
				Fragments &head = waiting_.front();
				head.acked += subchannel.fragment_count[kMessagesStream];
				head.pending -= subchannel.fragment_count[kMessagesStream];
			}
			if (subchannel.state == SubchannelState::Waiting || subchannel.state == SubchannelState::Dirty) {
				subchannel.free();
			}
			continue;
		}
		if (subchannel.send_sequence > header.ack || subchannel.state == SubchannelState::Free) {
			continue;
		}
		if (subchannel.state == SubchannelState::Waiting) {
			subchannel.state = SubchannelState::ToSend;  // lost on the way: sent again
		} else if (subchannel.state == SubchannelState::Dirty) {
			// The other end never got the data of a cleared subchannel.
			out_reliable_state_ = static_cast<std::uint8_t>(out_reliable_state_ ^ bit);
			subchannel.free();
		}
	}
	out_sequence_ack_ = header.ack;
	// CheckWaitingList: the head goes once all its fragments are confirmed.
	if (out_sequence_ack_ > 0 && !waiting_.empty() && waiting_.front().acked == waiting_.front().fragment_count) {
		waiting_.pop_front();
	}
}

std::variant<tfdemo::ReceivedPacket, tfdemo::DroppedPacket> Channel::receive(const tfdemo::Bytes &datagram) {
	tfdemo::BitStream stream(datagram);
	const tfdemo::NetchanHeader header = tfdemo::read_netchan_header(stream);
	const bool accepted_by_receiver = !receiver_.drop_reason(header, datagram);
	if (accepted_by_receiver && !acknowledgements_are_valid(header)) {
		return tfdemo::DroppedPacket{tfdemo::DropReason::InvalidReliableState, header.sequence};
	}
	auto result = receiver_.receive(datagram);
	if (std::holds_alternative<tfdemo::ReceivedPacket>(result)) {
		acknowledge(header);
	}
	return result;
}

// CreateFragmentsFromBuffer: the reliable messages queued join the last
// block of the waiting list unless that one may already be under way.
void Channel::move_reliable_to_waiting_list() {
	if (reliable_.bit_count() == 0) {
		return;
	}
	const bool joins_last = waiting_.size() > 1 &&
		padded_bytes(waiting_.back().data.bit_count() + reliable_.bit_count()) < tfdemo::kMaxPayload;
	if (!joins_last) {
		waiting_.emplace_back();
	}
	Fragments &block = waiting_.back();
	tfdemo::BitStream bits = reliable_.stream();
	block.data.write_stream(bits);
	block.fragment_count = fragments_of(block.data.bit_count());
	reliable_ = tfdemo::BitWriter();
}

// UpdateSubChannels: the next fragments of the head block go into a free
// subchannel, whose bit flips for the other end to flip back.
void Channel::fill_free_subchannel() {
	const auto free = std::find_if(subchannels_.begin(), subchannels_.end(),
		[](const Subchannel &subchannel) { return subchannel.state == SubchannelState::Free; });
	if (free == subchannels_.end() || waiting_.empty()) {
		return;
	}
	Fragments &head = waiting_.front();
	const std::uint32_t sent = head.acked + head.pending;
	if (sent >= head.fragment_count) {
		return;
	}
	const std::uint32_t count = std::min(kFragmentsPerPacket, head.fragment_count - sent);
	free->start_fragment[kMessagesStream] = sent;
	free->fragment_count[kMessagesStream] = count;
	head.pending += count;
	const auto index = static_cast<unsigned>(free - subchannels_.begin());
	out_reliable_state_ = static_cast<std::uint8_t>(out_reliable_state_ ^ (1u << index));
	free->state = SubchannelState::ToSend;
	free->send_sequence = 0;
}

std::optional<unsigned> Channel::subchannel_to_send() const {
	for (unsigned i = 0; i < tfdemo::kSubchannelCount; ++i) {
		if (subchannels_[i].state == SubchannelState::ToSend) {
			return i;
		}
	}
	return std::nullopt;
}

std::vector<std::uint8_t> Channel::transmit(const tfdemo::BitStream &messages) {
	move_reliable_to_waiting_list();
	fill_free_subchannel();

	tfdemo::OutgoingPacket packet;
	packet.sequence = out_sequence_;
	packet.ack = receiver_.last_sequence();
	packet.reliable_state = receiver_.reliable_state();
	packet.challenge = challenge_;
	packet.messages = messages;
	packet.subchannel = subchannel_to_send();
	if (packet.subchannel) {
		Subchannel &subchannel = subchannels_[*packet.subchannel];
		const Fragments &head = waiting_.front();
		tfdemo::OutgoingChunk chunk;
		chunk.data = tfdemo::Bytes::copy(head.data.bytes().data(), head.data.bytes().size());
		chunk.start_fragment = subchannel.start_fragment[kMessagesStream];
		chunk.fragment_count = subchannel.fragment_count[kMessagesStream];
		packet.chunks[kMessagesStream] = std::move(chunk);
		subchannel.send_sequence = out_sequence_;
		subchannel.state = SubchannelState::Waiting;
	}
	std::vector<std::uint8_t> datagram = tfdemo::write_netchan_packet(packet);
	++out_sequence_;
	return datagram;
}

void Channel::clear() {
	waiting_.clear();
	reliable_ = tfdemo::BitWriter();
	receiver_.clear_transfers();
	for (unsigned i = 0; i < tfdemo::kSubchannelCount; ++i) {
		Subchannel &subchannel = subchannels_[i];
		if (subchannel.state == SubchannelState::ToSend) {
			// Never sent: its bit flips back.
			out_reliable_state_ = static_cast<std::uint8_t>(out_reliable_state_ ^ (1u << i));
			subchannel.free();
		} else if (subchannel.state == SubchannelState::Waiting) {
			subchannel.state = SubchannelState::Dirty;
		}
	}
}

}  // namespace tfnet
