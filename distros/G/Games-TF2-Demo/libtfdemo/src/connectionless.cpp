// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
#include "tfdemo/connectionless.hpp"

#include <cstring>
#include <limits>
#include <string_view>

#include "tfdemo/error.hpp"
#include "tfdemo/netchan.hpp"

namespace tfdemo {

namespace {

// The kind bytes of common/protocol.h.
constexpr std::uint8_t kInfoRequestKind = 'T';  // A2S_INFO
constexpr std::uint8_t kInfoReplyKind = 'I';  // S2A_INFO_SRC
constexpr std::uint8_t kChallengeKind = 'A';  // S2C_CHALLENGE
constexpr std::uint8_t kGetChallengeKind = 'q';  // A2S_GETCHALLENGE
constexpr std::uint8_t kConnectKind = 'k';  // C2S_CONNECT
constexpr std::uint8_t kAcceptedKind = 'B';  // S2C_CONNECTION
constexpr std::uint8_t kRejectedKind = '9';  // S2C_CONNREJECT

constexpr std::string_view kInfoQuery = "Source Engine Query";
// The padding the engine appends to its packets.
constexpr std::string_view kClientPadding = "0000000000";
constexpr std::string_view kChallengePadding = "000000";

// The extra data flags of an InfoReply.
namespace InfoExtra {
constexpr std::uint8_t GameId = 0x01;
constexpr std::uint8_t SteamId = 0x10;
constexpr std::uint8_t Keywords = 0x20;
constexpr std::uint8_t SourceTv = 0x40;
constexpr std::uint8_t Port = 0x80;
}  // namespace InfoExtra

// Little-endian reads over the bytes of one packet; every read past its end
// is a ParseError of kind Truncated naming what was read.
class ByteReader {
public:
	ByteReader(const std::uint8_t *data, std::size_t size) : data_(data), size_(size) {}

	std::size_t left() const noexcept { return size_ - pos_; }

	std::uint64_t le(unsigned bytes, const char *what) {
		const std::uint8_t *at = take(bytes, what);
		std::uint64_t value = 0;
		for (unsigned i = 0; i < bytes; ++i) {
			value |= std::uint64_t(at[i]) << (8 * i);
		}
		return value;
	}
	std::uint8_t u8(const char *what) { return static_cast<std::uint8_t>(le(1, what)); }
	std::uint16_t u16(const char *what) { return static_cast<std::uint16_t>(le(2, what)); }
	std::uint32_t u32(const char *what) { return static_cast<std::uint32_t>(le(4, what)); }
	std::uint64_t u64(const char *what) { return le(8, what); }

	// A NUL terminated string.
	std::string string(const char *what) {
		const void *end = std::memchr(data_ + pos_, 0, left());
		if (!end) {
			fail(ErrorKind::Truncated, std::string(what) + " has no end");
		}
		const auto length = static_cast<std::size_t>(static_cast<const std::uint8_t *>(end) - (data_ + pos_));
		std::string text(reinterpret_cast<const char *>(data_ + pos_), length);
		pos_ += length + 1;
		return text;
	}

	std::vector<std::uint8_t> bytes(std::size_t count, const char *what) {
		const std::uint8_t *at = take(count, what);
		return std::vector<std::uint8_t>(at, at + count);
	}

	std::vector<std::uint8_t> rest() { return bytes(left(), "rest"); }

private:
	const std::uint8_t *take(std::size_t count, const char *what) {
		if (count > left()) {
			fail(ErrorKind::Truncated, std::string("connectionless packet ends in ") + what);
		}
		const std::uint8_t *at = data_ + pos_;
		pos_ += count;
		return at;
	}

	const std::uint8_t *data_;
	std::size_t size_;
	std::size_t pos_ = 0;
};

class ByteWriter {
public:
	void le(std::uint64_t value, unsigned bytes) {
		for (unsigned i = 0; i < bytes; ++i) {
			out_.push_back(static_cast<std::uint8_t>(value >> (8 * i)));
		}
	}
	void u8(std::uint8_t value) { out_.push_back(value); }
	void u16(std::uint16_t value) { le(value, 2); }
	void u32(std::uint32_t value) { le(value, 4); }
	void u64(std::uint64_t value) { le(value, 8); }
	void string(std::string_view text, const char *what) {
		if (text.find('\0') != std::string_view::npos) {
			fail(ErrorKind::Unsupported, std::string(what) + " holds a NUL");
		}
		out_.insert(out_.end(), text.begin(), text.end());
		out_.push_back(0);
	}
	void bytes(const std::vector<std::uint8_t> &data) { out_.insert(out_.end(), data.begin(), data.end()); }

	std::vector<std::uint8_t> take() { return std::move(out_); }

private:
	std::vector<std::uint8_t> out_;
};

InfoRequest read_info_request(ByteReader &in) {
	if (in.string("A2S_INFO query") != kInfoQuery) {
		fail(ErrorKind::Malformed, "A2S_INFO without its query string");
	}
	InfoRequest request;
	if (in.left() >= 4) {
		request.challenge = in.u32("A2S_INFO challenge");
	}
	return request;
}

InfoReply read_info_reply(ByteReader &in) {
	InfoReply reply;
	reply.protocol = in.u8("info protocol");
	reply.name = in.string("server name");
	reply.map = in.string("map");
	reply.folder = in.string("game folder");
	reply.game = in.string("game");
	reply.app_id = in.u16("app id");
	reply.players = in.u8("players");
	reply.max_players = in.u8("max players");
	reply.bots = in.u8("bots");
	reply.server_type = static_cast<char>(in.u8("server type"));
	reply.environment = static_cast<char>(in.u8("environment"));
	reply.password = in.u8("visibility") != 0;
	reply.vac = in.u8("vac") != 0;
	reply.version = in.string("version");
	if (in.left() == 0) {
		return reply;
	}
	const std::uint8_t extra = in.u8("extra data flags");
	if (extra & InfoExtra::Port) {
		reply.port = in.u16("port");
	}
	if (extra & InfoExtra::SteamId) {
		reply.steam_id = in.u64("server SteamID");
	}
	if (extra & InfoExtra::SourceTv) {
		reply.sourcetv_port = in.u16("SourceTV port");
		reply.sourcetv_name = in.string("SourceTV name");
	}
	if (extra & InfoExtra::Keywords) {
		reply.keywords = in.string("keywords");
	}
	if (extra & InfoExtra::GameId) {
		reply.game_id = in.u64("game id");
	}
	return reply;
}

ConnectionlessPacket read_challenge(ByteReader &in) {
	if (in.left() == 4) {
		return InfoChallenge{in.u32("challenge")};
	}
	if (in.left() < 16 || in.u32("challenge magic") != kChallengeMagic) {
		fail(ErrorKind::Malformed, "S2C_CHALLENGE that is neither an info nor a connect challenge");
	}
	ConnectChallenge challenge;
	challenge.server_challenge = in.u32("server challenge");
	challenge.client_challenge = in.u32("client challenge");
	const std::uint32_t auth = in.u32("auth protocol");
	if (auth != static_cast<std::uint32_t>(AuthProtocol::HashedCdKey) &&
		auth != static_cast<std::uint32_t>(AuthProtocol::Steam)) {
		fail(ErrorKind::Malformed, "S2C_CHALLENGE with auth protocol " + std::to_string(auth));
	}
	challenge.auth_protocol = static_cast<AuthProtocol>(auth);
	// The Steam data, as CBaseClientState::ProcessConnectionlessPacket reads it.
	if (challenge.auth_protocol == AuthProtocol::Steam && in.left() >= 2) {
		in.u16("Steam key size");
		if (in.left() > 8) {
			challenge.server_steam_id = in.u64("server SteamID");
			challenge.secure = in.u8("secure") == 1;
		}
	}
	return challenge;
}

ConnectRequest read_connect(ByteReader &in) {
	ConnectRequest request;
	request.protocol = static_cast<std::int32_t>(in.u32("protocol"));
	const std::uint32_t auth = in.u32("auth protocol");
	request.server_challenge = in.u32("server challenge");
	request.client_challenge = in.u32("client challenge");
	request.name = in.string("name");
	request.password = in.string("password");
	request.version = in.string("version");
	if (auth == static_cast<std::uint32_t>(AuthProtocol::HashedCdKey)) {
		request.auth = in.string("CD key");
	} else if (auth == static_cast<std::uint32_t>(AuthProtocol::Steam)) {
		const std::uint16_t length = in.u16("Steam cookie length");
		if (length < 8) {
			fail(ErrorKind::Malformed, "C2S_CONNECT with a Steam cookie of " + std::to_string(length) + " bytes");
		}
		SteamAuth steam;
		steam.steam_id = in.u64("SteamID");
		steam.ticket = in.bytes(length - 8u, "Steam ticket");
		request.auth = std::move(steam);
	} else {
		fail(ErrorKind::Malformed, "C2S_CONNECT with auth protocol " + std::to_string(auth));
	}
	return request;
}

void write_info_reply(ByteWriter &out, const InfoReply &reply) {
	out.u8(reply.protocol);
	out.string(reply.name, "server name");
	out.string(reply.map, "map");
	out.string(reply.folder, "game folder");
	out.string(reply.game, "game");
	out.u16(reply.app_id);
	out.u8(reply.players);
	out.u8(reply.max_players);
	out.u8(reply.bots);
	out.u8(static_cast<std::uint8_t>(reply.server_type));
	out.u8(static_cast<std::uint8_t>(reply.environment));
	out.u8(reply.password ? 1 : 0);
	out.u8(reply.vac ? 1 : 0);
	out.string(reply.version, "version");
	if (reply.sourcetv_port.has_value() != reply.sourcetv_name.has_value()) {
		fail(ErrorKind::Unsupported, "an InfoReply with only one of SourceTV port and name");
	}
	const auto flag_if = [](bool present, std::uint8_t flag) { return present ? flag : std::uint8_t(0); };
	const auto extra = static_cast<std::uint8_t>(flag_if(reply.port.has_value(), InfoExtra::Port) |
		flag_if(reply.steam_id.has_value(), InfoExtra::SteamId) |
		flag_if(reply.sourcetv_port.has_value(), InfoExtra::SourceTv) |
		flag_if(reply.keywords.has_value(), InfoExtra::Keywords) |
		flag_if(reply.game_id.has_value(), InfoExtra::GameId));
	if (extra == 0) {
		return;
	}
	out.u8(extra);
	if (reply.port) {
		out.u16(*reply.port);
	}
	if (reply.steam_id) {
		out.u64(*reply.steam_id);
	}
	if (reply.sourcetv_port) {
		out.u16(*reply.sourcetv_port);
		out.string(*reply.sourcetv_name, "SourceTV name");
	}
	if (reply.keywords) {
		out.string(*reply.keywords, "keywords");
	}
	if (reply.game_id) {
		out.u64(*reply.game_id);
	}
}

void write_connect(ByteWriter &out, const ConnectRequest &request) {
	out.u32(static_cast<std::uint32_t>(request.protocol));
	out.u32(static_cast<std::uint32_t>(request.auth_protocol()));
	out.u32(request.server_challenge);
	out.u32(request.client_challenge);
	out.string(request.name, "name");
	out.string(request.password, "password");
	out.string(request.version, "version");
	if (const auto *key = std::get_if<std::string>(&request.auth)) {
		out.string(*key, "CD key");
		return;
	}
	const auto &steam = std::get<SteamAuth>(request.auth);
	const std::size_t length = 8 + steam.ticket.size();
	if (length > std::numeric_limits<std::uint16_t>::max()) {
		fail(ErrorKind::Unsupported, "a Steam ticket of " + std::to_string(steam.ticket.size()) + " bytes");
	}
	out.u16(static_cast<std::uint16_t>(length));
	out.u64(steam.steam_id);
	out.bytes(steam.ticket);
}

}  // namespace

ConnectionlessPacket read_connectionless(const std::uint8_t *data, std::size_t size) {
	if (datagram_kind(data, size) != DatagramKind::Connectionless) {
		fail(ErrorKind::State, "not a connectionless packet");
	}
	ByteReader in(data + 4, size - 4);
	const std::uint8_t kind = in.u8("kind");
	switch (kind) {
	case kInfoRequestKind: return read_info_request(in);
	case kInfoReplyKind: return read_info_reply(in);
	case kChallengeKind: return read_challenge(in);
	case kGetChallengeKind: return GetChallenge{in.u32("client challenge")};
	case kConnectKind: return read_connect(in);
	case kAcceptedKind: return ConnectionAccepted{in.u32("client challenge")};
	case kRejectedKind: {
		ConnectionRejected rejected;
		rejected.client_challenge = in.u32("client challenge");
		rejected.reason = in.string("reject reason");
		return rejected;
	}
	default: return OtherConnectionless{kind, in.rest()};
	}
}

std::vector<std::uint8_t> write_connectionless(const ConnectionlessPacket &packet) {
	ByteWriter out;
	out.u32(static_cast<std::uint32_t>(kConnectionlessHeader));
	std::visit(
		[&out](const auto &p) {
			using T = std::decay_t<decltype(p)>;
			if constexpr (std::is_same_v<T, InfoRequest>) {
				out.u8(kInfoRequestKind);
				out.string(kInfoQuery, "query");
				if (p.challenge) {
					out.u32(*p.challenge);
				}
			} else if constexpr (std::is_same_v<T, InfoChallenge>) {
				out.u8(kChallengeKind);
				out.u32(p.challenge);
			} else if constexpr (std::is_same_v<T, InfoReply>) {
				out.u8(kInfoReplyKind);
				write_info_reply(out, p);
			} else if constexpr (std::is_same_v<T, GetChallenge>) {
				out.u8(kGetChallengeKind);
				out.u32(p.client_challenge);
				out.string(kClientPadding, "padding");
			} else if constexpr (std::is_same_v<T, ConnectChallenge>) {
				out.u8(kChallengeKind);
				out.u32(kChallengeMagic);
				out.u32(p.server_challenge);
				out.u32(p.client_challenge);
				out.u32(static_cast<std::uint32_t>(p.auth_protocol));
				if (p.auth_protocol == AuthProtocol::Steam) {
					out.u16(0);
					out.u64(p.server_steam_id.value_or(0));
					out.u8(p.secure ? 1 : 0);
				}
				out.string(kChallengePadding, "padding");
			} else if constexpr (std::is_same_v<T, ConnectRequest>) {
				out.u8(kConnectKind);
				write_connect(out, p);
			} else if constexpr (std::is_same_v<T, ConnectionAccepted>) {
				out.u8(kAcceptedKind);
				out.u32(p.client_challenge);
				out.string(kClientPadding, "padding");
			} else if constexpr (std::is_same_v<T, ConnectionRejected>) {
				out.u8(kRejectedKind);
				out.u32(p.client_challenge);
				out.string(p.reason, "reject reason");
			} else {
				out.u8(p.kind);
				out.bytes(p.body);
			}
		},
		packet);
	return out.take();
}

}  // namespace tfdemo
