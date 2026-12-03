// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
//
// Connectionless packets: the datagrams that start with
// kConnectionlessHeader (tfdemo/netchan.hpp), as a client exchanges them
// with a server before a netchan exists: the server query A2S_INFO and the
// connection handshake (engine/baseclientstate.cpp, engine/baseserver.cpp).
#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <variant>
#include <vector>

namespace tfdemo {

// The network protocol of Team Fortress 2 (PROTOCOL_VERSION).
inline constexpr std::int32_t kNetworkProtocol = 24;
// S2C_MAGICVERSION: in every connect challenge, to tell an outdated server.
inline constexpr std::uint32_t kChallengeMagic = 0x5A4F4933;

enum class AuthProtocol : std::uint32_t {
	HashedCdKey = 2,  // PROTOCOL_HASHEDCDKEY: SourceTV spectators
	Steam = 3,  // PROTOCOL_STEAM: players
};

// A2S_INFO ('T'): asks a server for its name, map, players and version.
// Servers answer an InfoChallenge first; the request is sent again with it.
struct InfoRequest {
	std::optional<std::uint32_t> challenge;
};

// The challenge a server wants with an InfoRequest (S2C_CHALLENGE without
// more: 'A' and four bytes).
struct InfoChallenge {
	std::uint32_t challenge = 0;
};

// S2A_INFO_SRC ('I'): the answer to an InfoRequest. The fields after
// `version` come only when the extra data flags announce them.
struct InfoReply {
	std::uint8_t protocol = 0;  // of the query protocol, 17
	std::string name;
	std::string map;
	std::string folder;  // the game directory, "tf"
	std::string game;  // the game's name, "Team Fortress"
	std::uint16_t app_id = 0;
	std::uint8_t players = 0;
	std::uint8_t max_players = 0;
	std::uint8_t bots = 0;
	char server_type = 0;  // 'd' dedicated, 'l' listen, 'p' SourceTV
	char environment = 0;  // 'l' Linux, 'w' Windows, 'm' macOS
	bool password = false;  // whether joining needs a password
	bool vac = false;
	// The game version a client must have to connect (ConnectRequest::version).
	std::string version;
	std::optional<std::uint16_t> port;
	std::optional<std::uint64_t> steam_id;
	std::optional<std::uint16_t> sourcetv_port;
	std::optional<std::string> sourcetv_name;
	std::optional<std::string> keywords;
	std::optional<std::uint64_t> game_id;
};

// A2S_GETCHALLENGE ('q'): the first step of connecting.
struct GetChallenge {
	std::uint32_t client_challenge = 0;  // a number the client chose, sent back to it
};

// S2C_CHALLENGE ('A' and kChallengeMagic): the server's challenge for a
// connect, and which authentication it wants.
struct ConnectChallenge {
	std::uint32_t server_challenge = 0;
	std::uint32_t client_challenge = 0;
	AuthProtocol auth_protocol = AuthProtocol::HashedCdKey;
	// With AuthProtocol::Steam: the server's own SteamID and whether it is
	// VAC secured, when it sent them.
	std::optional<std::uint64_t> server_steam_id;
	bool secure = false;
};

// The Steam authentication of a ConnectRequest: the player's SteamID and
// the ticket Steam gave its client for this server. A server that
// authenticates with Steam checks the ticket; one on sv_lan 1 only reads
// the SteamID.
struct SteamAuth {
	std::uint64_t steam_id = 0;
	std::vector<std::uint8_t> ticket;
};

// C2S_CONNECT ('k'): connects to the server that sent the challenge.
struct ConnectRequest {
	std::int32_t protocol = kNetworkProtocol;
	std::uint32_t server_challenge = 0;
	std::uint32_t client_challenge = 0;
	std::string name;  // the player's name
	std::string password;  // the server's password, "" for none
	std::string version;  // the game version, as InfoReply::version tells it
	// AuthProtocol::HashedCdKey with its key, or AuthProtocol::Steam.
	std::variant<std::string, SteamAuth> auth;

	AuthProtocol auth_protocol() const noexcept {
		return std::holds_alternative<SteamAuth>(auth) ? AuthProtocol::Steam : AuthProtocol::HashedCdKey;
	}
};

// S2C_CONNECTION ('B'): the server accepted the connect; netchan packets
// follow.
struct ConnectionAccepted {
	std::uint32_t client_challenge = 0;
};

// S2C_CONNREJECT ('9'): the server refused the challenge or the connect.
struct ConnectionRejected {
	std::uint32_t client_challenge = 0;
	std::string reason;
};

// Any other connectionless packet, by its kind byte.
struct OtherConnectionless {
	std::uint8_t kind = 0;
	std::vector<std::uint8_t> body;  // the bytes after the kind
};

using ConnectionlessPacket = std::variant<InfoRequest, InfoChallenge, InfoReply, GetChallenge, ConnectChallenge,
	ConnectRequest, ConnectionAccepted, ConnectionRejected, OtherConnectionless>;

// Reads a datagram of kind DatagramKind::Connectionless, header included.
// An 'A' of four bytes is an InfoChallenge, one with kChallengeMagic a
// ConnectChallenge. A ParseError of kind Truncated when a packet ends
// early, of kind Malformed when an 'A' is neither, or a ConnectRequest has
// an authentication protocol other than 2 and 3.
ConnectionlessPacket read_connectionless(const std::uint8_t *data, std::size_t size);

// Writes a connectionless packet as the engine does, with the padding its
// client and server append to some of them. A ParseError of kind
// Unsupported for a value that does not fit its field (a Steam ticket of
// 65528 bytes or more, a NUL inside a string).
std::vector<std::uint8_t> write_connectionless(const ConnectionlessPacket &packet);

}  // namespace tfdemo
