// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
#include "tfdemo/client_messages.hpp"

#include <limits>
#include <string>

#include "tfdemo/error.hpp"

namespace tfdemo {

namespace {

// The field widths of the clc messages (common/netmessages.h,
// common/protocol.h, game/shared/usercmd.cpp).
constexpr unsigned kNewCommandBits = 4;  // NUM_NEW_COMMAND_BITS
constexpr unsigned kBackupCommandBits = 3;  // NUM_BACKUP_COMMAND_BITS
constexpr int kMaxNewCommands = (1 << kNewCommandBits) - 1;
constexpr int kMaxBackupCommands = (1 << kBackupCommandBits) - 1;
constexpr unsigned kCvarStatusBits = 4;
constexpr unsigned kPathIdCodeBits = 2;
constexpr unsigned kPrefixCodeBits = 3;
constexpr unsigned kSaveReplayStartBits = 4;  // sizeof( m_nStartSendByte ), taken as bits
constexpr unsigned kWeaponSelectBits = kEntityIndexBits;  // MAX_EDICT_BITS
constexpr unsigned kWeaponSubtypeBits = 6;  // WEAPON_SUBTYPE_BITS
// The byte before a file name in the newer clc_FileCRCCheck.
constexpr std::uint32_t kFileCrcCheckVersionMark = 1;

// The client messages whose ids are those of the net messages.
bool is_net_message(ClientMessageType type) noexcept {
	return static_cast<std::uint8_t>(type) <= static_cast<std::uint8_t>(ClientMessageType::SignonState);
}

BitStream read_length_prefixed_bits(BitStream &stream) { return stream.read_substream(stream.read_u16()); }

void write_length_prefixed_bits(BitWriter &writer, const BitStream &data, const char *what) {
	writer.write_checked_bits(static_cast<std::int64_t>(data.bit_length()), 16, what);
	BitStream copy = data;
	copy.seek(0);
	writer.write_stream(copy);
}

ClientInfoMessage read_client_info(BitStream &stream) {
	ClientInfoMessage m;
	m.server_count = stream.read_i32();
	m.send_table_crc = stream.read_u32();
	m.is_hltv = stream.read_bool();
	m.friends_id = stream.read_u32();
	m.friends_name = stream.read_string();
	for (auto &crc : m.custom_files) {
		crc = stream.read_bool() ? stream.read_u32() : 0;
	}
	m.is_replay = stream.read_bool();
	return m;
}

MoveMessage read_move(BitStream &stream) {
	MoveMessage m;
	m.new_commands = static_cast<int>(stream.read_bits(kNewCommandBits));
	m.backup_commands = static_cast<int>(stream.read_bits(kBackupCommandBits));
	m.data = read_length_prefixed_bits(stream);
	return m;
}

RespondCvarValueMessage read_respond_cvar_value(BitStream &stream) {
	RespondCvarValueMessage m;
	m.cookie = stream.read_i32();
	const std::int32_t status = stream.read_signed_bits(kCvarStatusBits);
	if (status < 0 || status > static_cast<std::int32_t>(CvarQueryStatus::CvarProtected)) {
		fail(ErrorKind::Malformed, "clc_RespondCvarValue with status " + std::to_string(status));
	}
	m.status = static_cast<CvarQueryStatus>(status);
	m.name = stream.read_string();
	m.value = stream.read_string();
	return m;
}

std::array<std::uint8_t, 16> read_md5(BitStream &stream) {
	std::array<std::uint8_t, 16> md5{};
	for (auto &byte : md5) {
		byte = stream.read_u8();
	}
	return md5;
}

// The path id and prefix of the file checks: a code, and the text for code 0.
template <typename Check>
void read_file_check_path(BitStream &stream, Check &m) {
	stream.read_bool();  // reserved
	m.path_id_code = static_cast<int>(stream.read_bits(kPathIdCodeBits));
	if (m.path_id_code == 0) {
		m.path_id = stream.read_string();
	}
	m.prefix_code = static_cast<int>(stream.read_bits(kPrefixCodeBits));
}

template <typename Check>
void write_file_check_path(BitWriter &writer, const Check &m) {
	writer.write_bool(false);  // reserved
	writer.write_checked_bits(m.path_id_code, kPathIdCodeBits, "a path id code");
	if (m.path_id_code == 0) {
		writer.write_string(m.path_id);
	}
	writer.write_checked_bits(m.prefix_code, kPrefixCodeBits, "a prefix code");
}

FileCrcCheckMessage read_file_crc_check(BitStream &stream) {
	FileCrcCheckMessage m;
	read_file_check_path(stream, m);
	const std::uint8_t first = stream.read_u8();
	m.marked_version = first == kFileCrcCheckVersionMark;
	m.file_name = m.marked_version ? stream.read_string() : static_cast<char>(first) + stream.read_string();
	m.md5 = read_md5(stream);
	m.crc_ios = stream.read_u32();
	m.hash_type = stream.read_u32();
	m.file_length = stream.read_u32();
	m.pack_file_number = stream.read_u32();
	m.pack_file_id = stream.read_u32();
	m.file_fraction = stream.read_u32();
	return m;
}

FileMd5CheckMessage read_file_md5_check(BitStream &stream) {
	FileMd5CheckMessage m;
	read_file_check_path(stream, m);
	m.file_name = stream.read_string();
	m.md5 = read_md5(stream);
	return m;
}

SaveReplayMessage read_save_replay(BitStream &stream) {
	SaveReplayMessage m;
	m.file_name = stream.read_string();
	m.start_send_byte = static_cast<int>(stream.read_bits(kSaveReplayStartBits));
	m.post_death_record_time = stream.read_float();
	return m;
}

class ClientMessageWriter {
public:
	ClientMessageWriter(BitWriter &writer, ClientMessageType type, int protocol)
		: writer_(writer), type_(type), protocol_(protocol) {}

	template <typename NetMessage>
	void operator()(const NetMessage &m) {
		// The net messages are written as the server writes them.
		write_message(writer_, Message(m), protocol_);
	}

	void operator()(const ClientInfoMessage &m) {
		begin();
		writer_.write_i32(m.server_count);
		writer_.write_u32(m.send_table_crc);
		writer_.write_bool(m.is_hltv);
		writer_.write_u32(m.friends_id);
		writer_.write_string(m.friends_name);
		for (const std::uint32_t crc : m.custom_files) {
			writer_.write_bool(crc != 0);
			if (crc != 0) {
				writer_.write_u32(crc);
			}
		}
		writer_.write_bool(m.is_replay);
	}

	void operator()(const MoveMessage &m) {
		begin();
		writer_.write_checked_bits(m.new_commands, kNewCommandBits, "clc_Move's new commands");
		writer_.write_checked_bits(m.backup_commands, kBackupCommandBits, "clc_Move's backup commands");
		write_length_prefixed_bits(writer_, m.data, "clc_Move's bits");
	}

	void operator()(const ClientVoiceDataMessage &m) {
		begin();
		write_length_prefixed_bits(writer_, m.data, "clc_VoiceData's bits");
	}

	void operator()(const BaselineAckMessage &m) {
		begin();
		writer_.write_i32(m.baseline_tick);
		writer_.write_checked_bits(m.baseline, 1, "clc_BaselineAck's baseline");
	}

	void operator()(const ListenEventsMessage &m) {
		begin();
		for (const std::uint32_t bits : m.event_bits) {
			writer_.write_u32(bits);
		}
	}

	void operator()(const RespondCvarValueMessage &m) {
		begin();
		writer_.write_i32(m.cookie);
		writer_.write_checked_signed_bits(static_cast<std::int64_t>(m.status), kCvarStatusBits, "a cvar query status");
		writer_.write_string(m.name);
		writer_.write_string(m.value);
	}

	void operator()(const FileCrcCheckMessage &m) {
		begin();
		write_file_check_path(writer_, m);
		if (m.marked_version) {
			writer_.write_u8(kFileCrcCheckVersionMark);
		} else if (m.file_name.empty() || static_cast<std::uint8_t>(m.file_name.front()) == kFileCrcCheckVersionMark) {
			fail(ErrorKind::Unsupported, "an unmarked clc_FileCRCCheck name that reads as marked");
		}
		writer_.write_string(m.file_name);
		writer_.write_bytes(m.md5.data(), m.md5.size());
		for (const std::uint32_t value :
			{m.crc_ios, m.hash_type, m.file_length, m.pack_file_number, m.pack_file_id, m.file_fraction}) {
			writer_.write_u32(value);
		}
	}

	void operator()(const SaveReplayMessage &m) {
		begin();
		writer_.write_string(m.file_name);
		writer_.write_checked_bits(m.start_send_byte, kSaveReplayStartBits, "clc_SaveReplay's start byte");
		writer_.write_float(m.post_death_record_time);
	}

	void operator()(const CmdKeyValuesMessage &m) {
		// The layout of svc_CmdKeyValues behind another id.
		BitWriter body;
		write_message(body, Message(m), protocol_);
		BitStream fields = body.stream();
		fields.skip(kMessageTypeBits);
		begin();
		writer_.write_stream(fields);
	}

	void operator()(const FileMd5CheckMessage &m) {
		begin();
		write_file_check_path(writer_, m);
		writer_.write_string(m.file_name);
		writer_.write_bytes(m.md5.data(), m.md5.size());
	}

private:
	void begin() { writer_.write_bits(static_cast<std::uint32_t>(type_), kMessageTypeBits); }

	BitWriter &writer_;
	ClientMessageType type_;
	int protocol_;
};

void write_float_if_changed(BitWriter &writer, float to, float from) {
	writer.write_bool(to != from);
	if (to != from) {
		writer.write_float(to);
	}
}

float read_float_if_changed(BitStream &stream, float from) { return stream.read_bool() ? stream.read_float() : from; }

}  // namespace

const char *to_string(ClientMessageType type) noexcept {
	switch (type) {
	case ClientMessageType::Nop: return "Nop";
	case ClientMessageType::Disconnect: return "Disconnect";
	case ClientMessageType::File: return "File";
	case ClientMessageType::NetTick: return "NetTick";
	case ClientMessageType::StringCmd: return "StringCmd";
	case ClientMessageType::SetConVar: return "SetConVar";
	case ClientMessageType::SignonState: return "SignonState";
	case ClientMessageType::ClientInfo: return "ClientInfo";
	case ClientMessageType::Move: return "Move";
	case ClientMessageType::VoiceData: return "VoiceData";
	case ClientMessageType::BaselineAck: return "BaselineAck";
	case ClientMessageType::ListenEvents: return "ListenEvents";
	case ClientMessageType::RespondCvarValue: return "RespondCvarValue";
	case ClientMessageType::FileCrcCheck: return "FileCrcCheck";
	case ClientMessageType::SaveReplay: return "SaveReplay";
	case ClientMessageType::CmdKeyValues: return "CmdKeyValues";
	case ClientMessageType::FileMd5Check: return "FileMd5Check";
	}
	return "Unknown";
}

// std::visit throws only for a valueless variant, which a ClientMessage never is.
// NOLINTNEXTLINE(bugprone-exception-escape)
ClientMessageType client_message_type(const ClientMessage &message) noexcept {
	struct Visitor {
		ClientMessageType operator()(const NopMessage &) const { return ClientMessageType::Nop; }
		ClientMessageType operator()(const DisconnectMessage &) const { return ClientMessageType::Disconnect; }
		ClientMessageType operator()(const FileMessage &) const { return ClientMessageType::File; }
		ClientMessageType operator()(const NetTickMessage &) const { return ClientMessageType::NetTick; }
		ClientMessageType operator()(const StringCmdMessage &) const { return ClientMessageType::StringCmd; }
		ClientMessageType operator()(const SetConVarMessage &) const { return ClientMessageType::SetConVar; }
		ClientMessageType operator()(const SignonStateMessage &) const { return ClientMessageType::SignonState; }
		ClientMessageType operator()(const ClientInfoMessage &) const { return ClientMessageType::ClientInfo; }
		ClientMessageType operator()(const MoveMessage &) const { return ClientMessageType::Move; }
		ClientMessageType operator()(const ClientVoiceDataMessage &) const { return ClientMessageType::VoiceData; }
		ClientMessageType operator()(const BaselineAckMessage &) const { return ClientMessageType::BaselineAck; }
		ClientMessageType operator()(const ListenEventsMessage &) const { return ClientMessageType::ListenEvents; }
		ClientMessageType operator()(const RespondCvarValueMessage &) const {
			return ClientMessageType::RespondCvarValue;
		}
		ClientMessageType operator()(const FileCrcCheckMessage &) const { return ClientMessageType::FileCrcCheck; }
		ClientMessageType operator()(const SaveReplayMessage &) const { return ClientMessageType::SaveReplay; }
		ClientMessageType operator()(const CmdKeyValuesMessage &) const { return ClientMessageType::CmdKeyValues; }
		ClientMessageType operator()(const FileMd5CheckMessage &) const { return ClientMessageType::FileMd5Check; }
	};
	return std::visit(Visitor{}, message);
}

ClientMessageType read_client_message_type(BitStream &stream) {
	const std::uint32_t raw = stream.read_bits(kMessageTypeBits);
	if (raw == 7 || raw > static_cast<std::uint32_t>(ClientMessageType::FileMd5Check)) {
		fail(ErrorKind::Unsupported, "client message type " + std::to_string(raw));
	}
	return static_cast<ClientMessageType>(raw);
}

ClientMessage read_client_message(ClientMessageType type, BitStream &stream, int protocol) {
	if (is_net_message(type)) {
		return std::visit(
			[](auto &&m) -> ClientMessage {
				using T = std::decay_t<decltype(m)>;
				if constexpr (std::is_constructible_v<ClientMessage, T>) {
					return ClientMessage(std::forward<decltype(m)>(m));
				} else {
					fail(ErrorKind::State, "a net message that is no client message");
				}
			},
			read_message(static_cast<MessageType>(type), stream, protocol));
	}
	switch (type) {
	case ClientMessageType::ClientInfo: return read_client_info(stream);
	case ClientMessageType::Move: return read_move(stream);
	case ClientMessageType::VoiceData: return ClientVoiceDataMessage{read_length_prefixed_bits(stream)};
	case ClientMessageType::BaselineAck: {
		BaselineAckMessage m;
		m.baseline_tick = stream.read_i32();
		m.baseline = static_cast<int>(stream.read_bits(1));
		return m;
	}
	case ClientMessageType::ListenEvents: {
		ListenEventsMessage m;
		for (auto &bits : m.event_bits) {
			bits = stream.read_u32();
		}
		return m;
	}
	case ClientMessageType::RespondCvarValue: return read_respond_cvar_value(stream);
	case ClientMessageType::FileCrcCheck: return read_file_crc_check(stream);
	case ClientMessageType::SaveReplay: return read_save_replay(stream);
	case ClientMessageType::CmdKeyValues:
		return std::get<CmdKeyValuesMessage>(read_message(MessageType::CmdKeyValues, stream, protocol));
	case ClientMessageType::FileMd5Check: return read_file_md5_check(stream);
	default: break;
	}
	fail(ErrorKind::Unsupported, std::string("client message ") + to_string(type));
}

void write_client_message(BitWriter &writer, const ClientMessage &message, int protocol) {
	const std::size_t begin = writer.bit_count();
	try {
		std::visit(ClientMessageWriter(writer, client_message_type(message), protocol), message);
	} catch (...) {
		writer.truncate(begin);
		throw;
	}
}

bool UserCommand::operator==(const UserCommand &other) const noexcept {
	return command_number == other.command_number && tick_count == other.tick_count &&
		view_angles == other.view_angles && forward_move == other.forward_move && side_move == other.side_move &&
		up_move == other.up_move && buttons == other.buttons && impulse == other.impulse &&
		weapon_select == other.weapon_select && weapon_subtype == other.weapon_subtype && mouse_dx == other.mouse_dx &&
		mouse_dy == other.mouse_dy;
}

void write_user_command(BitWriter &writer, const UserCommand &to, const UserCommand &from) {
	// Checked first, so that a command that cannot be written leaves nothing.
	require_bits(to.weapon_select, kWeaponSelectBits, "a weapon select");
	require_bits(to.weapon_subtype, kWeaponSubtypeBits, "a weapon subtype");
	const bool new_number = to.command_number != static_cast<std::int32_t>(std::uint32_t(from.command_number) + 1);
	writer.write_bool(new_number);
	if (new_number) {
		writer.write_i32(to.command_number);
	}
	const bool new_tick = to.tick_count != static_cast<std::int32_t>(std::uint32_t(from.tick_count) + 1);
	writer.write_bool(new_tick);
	if (new_tick) {
		writer.write_i32(to.tick_count);
	}
	write_float_if_changed(writer, to.view_angles.x, from.view_angles.x);
	write_float_if_changed(writer, to.view_angles.y, from.view_angles.y);
	write_float_if_changed(writer, to.view_angles.z, from.view_angles.z);
	write_float_if_changed(writer, to.forward_move, from.forward_move);
	write_float_if_changed(writer, to.side_move, from.side_move);
	write_float_if_changed(writer, to.up_move, from.up_move);
	writer.write_bool(to.buttons != from.buttons);
	if (to.buttons != from.buttons) {
		writer.write_u32(to.buttons);
	}
	writer.write_bool(to.impulse != from.impulse);
	if (to.impulse != from.impulse) {
		writer.write_u8(to.impulse);
	}
	writer.write_bool(to.weapon_select != from.weapon_select);
	if (to.weapon_select != from.weapon_select) {
		writer.write_bits(static_cast<std::uint32_t>(to.weapon_select), kWeaponSelectBits);
		writer.write_bool(to.weapon_subtype != from.weapon_subtype);
		if (to.weapon_subtype != from.weapon_subtype) {
			writer.write_bits(static_cast<std::uint32_t>(to.weapon_subtype), kWeaponSubtypeBits);
		}
	}
	writer.write_bool(to.mouse_dx != from.mouse_dx);
	if (to.mouse_dx != from.mouse_dx) {
		writer.write_u16(static_cast<std::uint16_t>(to.mouse_dx));
	}
	writer.write_bool(to.mouse_dy != from.mouse_dy);
	if (to.mouse_dy != from.mouse_dy) {
		writer.write_u16(static_cast<std::uint16_t>(to.mouse_dy));
	}
}

UserCommand read_user_command(BitStream &stream, const UserCommand &from) {
	UserCommand to = from;
	to.command_number =
		stream.read_bool() ? stream.read_i32() : static_cast<std::int32_t>(std::uint32_t(from.command_number) + 1);
	to.tick_count =
		stream.read_bool() ? stream.read_i32() : static_cast<std::int32_t>(std::uint32_t(from.tick_count) + 1);
	to.view_angles.x = read_float_if_changed(stream, from.view_angles.x);
	to.view_angles.y = read_float_if_changed(stream, from.view_angles.y);
	to.view_angles.z = read_float_if_changed(stream, from.view_angles.z);
	to.forward_move = read_float_if_changed(stream, from.forward_move);
	to.side_move = read_float_if_changed(stream, from.side_move);
	to.up_move = read_float_if_changed(stream, from.up_move);
	if (stream.read_bool()) {
		to.buttons = stream.read_u32();
	}
	if (stream.read_bool()) {
		to.impulse = stream.read_u8();
	}
	if (stream.read_bool()) {
		to.weapon_select = static_cast<int>(stream.read_bits(kWeaponSelectBits));
		if (stream.read_bool()) {
			to.weapon_subtype = static_cast<int>(stream.read_bits(kWeaponSubtypeBits));
		}
	}
	if (stream.read_bool()) {
		to.mouse_dx = stream.read_i16();
	}
	if (stream.read_bool()) {
		to.mouse_dy = stream.read_i16();
	}
	return to;
}

MoveMessage make_move_message(const std::vector<UserCommand> &commands, int new_commands) {
	const bool fits = new_commands >= 0 && new_commands <= kMaxNewCommands &&
		commands.size() >= static_cast<std::size_t>(new_commands) &&
		commands.size() - static_cast<std::size_t>(new_commands) <= static_cast<std::size_t>(kMaxBackupCommands);
	if (!fits) {
		fail(ErrorKind::Unsupported,
			"clc_Move of " + std::to_string(commands.size()) + " commands, " + std::to_string(new_commands) + " new");
	}
	const int backup_commands = static_cast<int>(commands.size()) - new_commands;
	BitWriter data;
	UserCommand from;
	for (const UserCommand &to : commands) {
		write_user_command(data, to, from);
		from = to;
	}
	if (data.bit_count() > std::numeric_limits<std::uint16_t>::max()) {
		fail(ErrorKind::Unsupported, "clc_Move of " + std::to_string(data.bit_count()) + " bits");
	}
	MoveMessage message;
	message.new_commands = new_commands;
	message.backup_commands = backup_commands;
	message.data = data.stream();
	return message;
}

std::vector<UserCommand> read_move_commands(const MoveMessage &message) {
	BitStream data = message.data;
	data.seek(0);
	std::vector<UserCommand> commands;
	UserCommand from;
	for (int i = 0; i < message.new_commands + message.backup_commands; ++i) {
		from = read_user_command(data, from);
		commands.push_back(from);
	}
	return commands;
}

}  // namespace tfdemo
