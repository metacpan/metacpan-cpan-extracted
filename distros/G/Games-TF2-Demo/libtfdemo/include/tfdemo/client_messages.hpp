// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
//
// The net messages a client sends (common/netmessages.cpp): the net_*
// messages it shares with the server (ids 0 to 6, the structs of
// tfdemo/messages.hpp) and the clc_* messages, whose ids from 8 up are
// those of other svc_* messages, so that only the direction tells them
// apart. Also the user commands that clc_Move carries
// (game/shared/usercmd.cpp).
#pragma once

#include <array>
#include <cstdint>
#include <string>
#include <variant>
#include <vector>

#include "tfdemo/bitstream.hpp"
#include "tfdemo/bitwriter.hpp"
#include "tfdemo/messages.hpp"
#include "tfdemo/types.hpp"

namespace tfdemo {

enum class ClientMessageType : std::uint8_t {
	Nop = 0,
	Disconnect = 1,
	File = 2,
	NetTick = 3,
	StringCmd = 4,
	SetConVar = 5,
	SignonState = 6,
	ClientInfo = 8,
	Move = 9,
	VoiceData = 10,
	BaselineAck = 11,
	ListenEvents = 12,
	RespondCvarValue = 13,
	FileCrcCheck = 14,
	SaveReplay = 15,
	CmdKeyValues = 16,
	FileMd5Check = 17,
};

const char *to_string(ClientMessageType type) noexcept;

// clc_ClientInfo: what the client tells the server once it knows the
// server info, before it confirms signon state New.
struct ClientInfoMessage {
	std::int32_t server_count = 0;  // the server info's server count
	// The CRC of the client's send tables (send_table_crc); SourceTV
	// disconnects a client whose CRC differs from its own, a game server
	// sends its tables instead when sv_sendtables is on.
	std::uint32_t send_table_crc = 0;
	bool is_hltv = false;  // a SourceTV spectator or relay
	std::uint32_t friends_id = 0;  // the account id of the player's SteamID
	std::string friends_name;
	std::array<std::uint32_t, 4> custom_files{};  // CRCs of the spray and other files, 0 for none
	bool is_replay = false;
};

// clc_Move: user commands, the last `new_commands` of them new, the ones
// before resent in case the packet that carried them was lost.
struct MoveMessage {
	int new_commands = 0;
	int backup_commands = 0;
	BitStream data;  // the commands, each a delta of the one before it (read_move_commands)
};

// clc_VoiceData: a Steam voice packet.
struct ClientVoiceDataMessage {
	BitStream data;
};

// clc_BaselineAck: confirms an SVC_PacketEntities that updated the
// baselines, so that the server uses the new ones.
struct BaselineAckMessage {
	ServerTick baseline_tick = 0;
	int baseline = 0;  // 0 or 1, the baseline set the update was against
};

// clc_ListenEvents: the game events the client wants, one bit per event
// id of the game event list.
struct ListenEventsMessage {
	std::array<std::uint32_t, 16> event_bits{};
};

// The answers to a cvar query (EQueryCvarValueStatus).
enum class CvarQueryStatus : std::uint8_t {
	ValueIntact = 0,
	CvarNotFound = 1,
	NotACvar = 2,  // a console command of that name exists
	CvarProtected = 3,
};

// clc_RespondCvarValue: the answer to an SVC_GetCvarValue.
struct RespondCvarValueMessage {
	std::int32_t cookie = 0;  // the query's cookie
	CvarQueryStatus status = CvarQueryStatus::ValueIntact;
	std::string name;
	std::string value;
};

// clc_FileCRCCheck: a file's hash for sv_pure. The path id and the file's
// directory are sent as codes for common values (1 up) or as text (code
// 0); they are kept as sent.
struct FileCrcCheckMessage {
	int path_id_code = 0;
	std::string path_id;  // when path_id_code is 0
	int prefix_code = 0;
	// Whether the name is behind a byte 1 (the message's newer form).
	bool marked_version = true;
	std::string file_name;  // without the directory of a prefix code
	std::array<std::uint8_t, 16> md5{};
	std::uint32_t crc_ios = 0;
	std::uint32_t hash_type = 0;
	std::uint32_t file_length = 0;
	std::uint32_t pack_file_number = 0;
	std::uint32_t pack_file_id = 0;
	std::uint32_t file_fraction = 0;
};

// clc_SaveReplay: asks the replay system to save a replay.
struct SaveReplayMessage {
	std::string file_name;
	int start_send_byte = 0;  // only 4 bits are sent (sizeof as a bit count)
	float post_death_record_time = 0.0f;
};

// clc_FileMD5Check: a file's MD5, codes as FileCrcCheckMessage keeps them.
struct FileMd5CheckMessage {
	int path_id_code = 0;
	std::string path_id;
	int prefix_code = 0;
	std::string file_name;
	std::array<std::uint8_t, 16> md5{};
};

// A client message. clc_CmdKeyValues has the layout of svc_CmdKeyValues
// and shares its struct.
using ClientMessage = std::variant<NopMessage, DisconnectMessage, FileMessage, NetTickMessage, StringCmdMessage,
	SetConVarMessage, SignonStateMessage, ClientInfoMessage, MoveMessage, ClientVoiceDataMessage, BaselineAckMessage,
	ListenEventsMessage, RespondCvarValueMessage, FileCrcCheckMessage, SaveReplayMessage, CmdKeyValuesMessage,
	FileMd5CheckMessage>;

ClientMessageType client_message_type(const ClientMessage &message) noexcept;

// Reads a client message type; a ParseError of kind Unsupported for an id
// no client message has.
ClientMessageType read_client_message_type(BitStream &stream);
// Reads the client message of `type` that follows its type field.
ClientMessage read_client_message(ClientMessageType type, BitStream &stream, int protocol);
// Writes the whole client message, type first, as the engine's
// WriteToBuffer writes it. A value that does not fit its field is a
// ParseError of kind Unsupported, and nothing of the message stays in the
// writer.
void write_client_message(BitWriter &writer, const ClientMessage &message, int protocol);

// The buttons of a user command (game/shared/in_buttons.h).
namespace Button {
inline constexpr std::uint32_t Attack = 1u << 0;
inline constexpr std::uint32_t Jump = 1u << 1;
inline constexpr std::uint32_t Duck = 1u << 2;
inline constexpr std::uint32_t Forward = 1u << 3;
inline constexpr std::uint32_t Back = 1u << 4;
inline constexpr std::uint32_t Use = 1u << 5;
inline constexpr std::uint32_t Cancel = 1u << 6;
inline constexpr std::uint32_t Left = 1u << 7;
inline constexpr std::uint32_t Right = 1u << 8;
inline constexpr std::uint32_t MoveLeft = 1u << 9;
inline constexpr std::uint32_t MoveRight = 1u << 10;
inline constexpr std::uint32_t Attack2 = 1u << 11;
inline constexpr std::uint32_t Run = 1u << 12;
inline constexpr std::uint32_t Reload = 1u << 13;
inline constexpr std::uint32_t Alt1 = 1u << 14;
inline constexpr std::uint32_t Alt2 = 1u << 15;
inline constexpr std::uint32_t Score = 1u << 16;
inline constexpr std::uint32_t Speed = 1u << 17;
inline constexpr std::uint32_t Walk = 1u << 18;
inline constexpr std::uint32_t Zoom = 1u << 19;
inline constexpr std::uint32_t Weapon1 = 1u << 20;
inline constexpr std::uint32_t Weapon2 = 1u << 21;
inline constexpr std::uint32_t BullRush = 1u << 22;
inline constexpr std::uint32_t Grenade1 = 1u << 23;
inline constexpr std::uint32_t Grenade2 = 1u << 24;
inline constexpr std::uint32_t Attack3 = 1u << 25;
}  // namespace Button

// A user command (CUserCmd) as it goes over the wire.
struct UserCommand {
	std::int32_t command_number = 0;  // counts up from 1
	ServerTick tick_count = 0;  // the client's tick when it made the command
	Vector view_angles;  // pitch, yaw, roll in degrees
	float forward_move = 0.0f;
	float side_move = 0.0f;
	float up_move = 0.0f;
	std::uint32_t buttons = 0;  // Button bits
	std::uint8_t impulse = 0;
	int weapon_select = 0;  // an entity index, 0 for none
	int weapon_subtype = 0;
	std::int16_t mouse_dx = 0;
	std::int16_t mouse_dy = 0;

	bool operator==(const UserCommand &other) const noexcept;
	bool operator!=(const UserCommand &other) const noexcept { return !(*this == other); }
};

// WriteUsercmd: `to` as a delta of `from`, every field behind a bit that
// says whether it changed (command and tick numbers whether they are not
// one more than `from`'s). A ParseError of kind Unsupported for a weapon
// select or subtype that does not fit its bits.
void write_user_command(BitWriter &writer, const UserCommand &to, const UserCommand &from);
// ReadUsercmd: the command that `from` and the delta make.
UserCommand read_user_command(BitStream &stream, const UserCommand &from);

// A clc_Move of `commands`, oldest first, the last `new_commands` of them
// new: the first is a delta of an all-zero command, as CL_SendMove sends
// it. A ParseError of kind Unsupported for more than 15 new or 7 backup
// commands.
MoveMessage make_move_message(const std::vector<UserCommand> &commands, int new_commands);
// The commands of a clc_Move, oldest first.
std::vector<UserCommand> read_move_commands(const MoveMessage &message);

}  // namespace tfdemo
