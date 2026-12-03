// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
//
// What the C API's source files share: the structs behind the opaque
// handles and the helpers that turn exceptions into statuses.
#pragma once

#include <cstring>
#include <memory>
#include <new>
#include <optional>
#include <stdexcept>
#include <string>
#include <type_traits>
#include <variant>
#include <vector>

#include "tfdemo.h"
#include "tfdemo/encoder.hpp"
#include "tfdemo/gamestate.hpp"
#include "tfdemo/match.hpp"
#include "tfdemo/parser.hpp"

// The int a C caller passed for an enum. C allows any int there, but C++
// must not load an enum outside its range, so its bytes are read as an int
// before any check (`value` is the parameter itself, never a copy of it).
template <typename Enum>
int c_enum_value(const Enum &value) noexcept {
	static_assert(std::is_enum_v<Enum> && sizeof(Enum) == sizeof(int), "a C enum the size of an int");
	int raw = 0;
	std::memcpy(&raw, &value, sizeof raw);
	return raw;
}

// The analysers a parser runs with the summary option.
struct ParserSummary {
	tfdemo::MatchAnalyser match;
	tfdemo::DirectHitAnalyser direct_hits;
};

// The type and tick of a frame the parser handled; type -1 before the first.
struct FrameSeen {
	std::int32_t type = -1;
	tfdemo::DemoTick tick = 0;
};

// The callback tfdemo_set_on_message set, for every later step.
struct MessageCallback {
	void (*fn)(
		void *user_data, const tfdemo_parser *parser, int32_t type, size_t bit_offset, size_t bit_length) = nullptr;
	void *user_data = nullptr;
};

// A demo's parser, or a view of a live connection's state (libtfnet), which
// has no parser: the state accessors work on both.
struct tfdemo_parser {
	std::optional<tfdemo::DemoParser> parser;
	const tfdemo::ParserState *view = nullptr;
	// Storage for strings handed out by the player lookups.
	std::string player_name;
	std::string player_steam_id;
	// Only with the summary option.
	std::unique_ptr<ParserSummary> summary;
	FrameSeen last_frame;
	MessageCallback on_message;

	const tfdemo::ParserState &state() const { return parser ? parser->state() : *view; }
};

struct tfdemo_game_state {
	tfdemo::GameState state;
};

// The message being built and the classes it is built for, shared with
// the parser that had them.
struct tfdemo_encoder {
	std::shared_ptr<const tfdemo::SendTableRegistry> classes;
	int protocol;  // the parser's network protocol, which the messages are written for
	std::variant<std::monostate, tfdemo::PacketEntitiesBuilder, tfdemo::TempEntitiesBuilder> message;
};

// A copy of a parser's entities, with the parser's classes.
struct tfdemo_state {
	tfdemo::EntitySnapshot snapshot;
};

// A user message as the C API sees it: the decoded message and what the C
// accessors need to keep alive while the callback runs.
struct tfdemo_user_message {
	const tfdemo::UserMessage *message;
	std::vector<std::uint8_t> bytes;
	tfdemo::ChatLine chat;  // the last chat line tfdemo_user_message_chat filled in
};

namespace tfdemo::capi {

// Defined once in c_api.cpp: Apple's linker refuses an inline thread_local
// that two object files of the same library carry.
extern thread_local std::string g_last_error;

// What to_string(MessageType) gives for a number that is no message type.
constexpr const char *kUnknownMessageType = "Unknown";

static_assert(TFDEMO_FRAME_SIGNON == static_cast<int>(PacketType::Signon) &&
		TFDEMO_FRAME_PACKET == static_cast<int>(PacketType::Packet) &&
		TFDEMO_FRAME_SYNC_TICK == static_cast<int>(PacketType::SyncTick) &&
		TFDEMO_FRAME_CONSOLE_CMD == static_cast<int>(PacketType::ConsoleCmd) &&
		TFDEMO_FRAME_USER_CMD == static_cast<int>(PacketType::UserCmd) &&
		TFDEMO_FRAME_DATA_TABLES == static_cast<int>(PacketType::DataTables) &&
		TFDEMO_FRAME_STOP == static_cast<int>(PacketType::Stop) &&
		TFDEMO_FRAME_STRING_TABLES == static_cast<int>(PacketType::StringTables),
	"tfdemo_frame_type has the numbers of PacketType");
static_assert(TFDEMO_MAX_ENTITIES == kMaxEdicts, "TFDEMO_MAX_ENTITIES is the engine's MAX_EDICTS");

// A wrong argument found inside a guarded body: TFDEMO_ERROR_ARGUMENT.
class ArgumentError : public std::runtime_error {
public:
	using std::runtime_error::runtime_error;
};

[[noreturn]] inline void argument_error(const std::string &message) { throw ArgumentError(message); }

inline tfdemo_status status_of(ErrorKind kind) {
	switch (kind) {
	case ErrorKind::Io: return TFDEMO_ERROR_IO;
	case ErrorKind::Truncated: return TFDEMO_ERROR_TRUNCATED;
	case ErrorKind::Malformed: return TFDEMO_ERROR_MALFORMED;
	case ErrorKind::Unsupported: return TFDEMO_ERROR_UNSUPPORTED;
	case ErrorKind::State: return TFDEMO_ERROR_STATE;
	}
	return TFDEMO_ERROR_INTERNAL;
}

inline tfdemo_status failed(tfdemo_status status, const char *message) noexcept {
	try {
		g_last_error = message;
	} catch (...) {
		g_last_error.clear();
	}
	return status;
}

inline tfdemo_status failed(tfdemo_status status, const std::string &message) noexcept {
	return failed(status, message.c_str());
}

// What a function returns through an out pointer, cleared before anything
// can fail: a handle becomes NULL, a struct (with its padding) or number
// zero. A caller then never reads a value of an earlier call after a failure.
template <typename T>
void clear_out(T *out) noexcept {
	static_assert(std::is_trivially_copyable_v<T>, "an out value of the C API");
	if (!out) {
		return;
	}
	if constexpr (std::is_pointer_v<T>) {
		*out = nullptr;
	} else {
		std::memset(out, 0, sizeof(T));
	}
}

// Runs `body`, turning every exception into a status and a message. The
// last error is cleared first, so a message a helper of the body sets with
// failed() stays.
template <typename Body>
tfdemo_status guarded(Body &&body) {
	try {
		g_last_error.clear();
		body();
		return TFDEMO_OK;
	} catch (const ParseError &error) {
		return failed(status_of(error.kind()), error.what());
	} catch (const ArgumentError &error) {
		return failed(TFDEMO_ERROR_ARGUMENT, error.what());
	} catch (const std::bad_alloc &) {
		return failed(TFDEMO_ERROR_INTERNAL, "out of memory");
	} catch (const std::exception &error) {
		return failed(TFDEMO_ERROR_INTERNAL, error.what());
	} catch (...) {
		return failed(TFDEMO_ERROR_INTERNAL, "unknown error");
	}
}

// Runs `body`, which returns a status of its own (a fill helper's), guarded.
template <typename Body>
tfdemo_status guarded_status(Body &&body) {
	tfdemo_status status = TFDEMO_OK;
	const tfdemo_status guard = guarded([&] { status = body(); });
	return guard != TFDEMO_OK ? guard : status;
}

inline const Entity *entity_of(const tfdemo_entity *entity) { return reinterpret_cast<const Entity *>(entity); }
inline const TempEntity *temp_entity_of(const tfdemo_temp_entity *temp) {
	return reinterpret_cast<const TempEntity *>(temp);
}
inline const GameEvent *event_of(const tfdemo_game_event *event) { return reinterpret_cast<const GameEvent *>(event); }

inline tfdemo_status fill_value(const PropValue &value, tfdemo_prop_value *out) {
	if (!out) {
		return failed(TFDEMO_ERROR_ARGUMENT, "no value to fill");
	}
	*out = tfdemo_prop_value{};
	struct Filler {
		tfdemo_prop_value &out;
		void operator()(std::monostate) const { out.type = TFDEMO_PROP_UNSET; }
		void operator()(std::int64_t v) const {
			out.type = TFDEMO_PROP_INT;
			out.int_value = v;
		}
		void operator()(float v) const {
			out.type = TFDEMO_PROP_FLOAT;
			out.float_value = v;
		}
		void operator()(const Vector &v) const {
			out.type = TFDEMO_PROP_VECTOR;
			out.vector[0] = v.x;
			out.vector[1] = v.y;
			out.vector[2] = v.z;
		}
		void operator()(const VectorXY &v) const {
			out.type = TFDEMO_PROP_VECTOR_XY;
			out.vector[0] = v.x;
			out.vector[1] = v.y;
		}
		void operator()(const std::string &v) const {
			out.type = TFDEMO_PROP_STRING;
			out.string_value = v.c_str();
			out.string_length = v.size();
		}
		void operator()(const PropArray &v) const {
			out.type = TFDEMO_PROP_ARRAY;
			out.array_length = v.size();
		}
	};
	std::visit(Filler{*out}, value.value);
	return TFDEMO_OK;
}

// The kind of a chat line as tfdemo_chat tells it: the TF_Chat_* token of
// a player's line, "plain" or "notice".
inline const char *chat_kind_text(const ChatLine &line) noexcept {
	switch (line.kind) {
	case ChatLine::Kind::Chat: return line.token.c_str();
	case ChatLine::Kind::Plain: return "plain";
	case ChatLine::Kind::Notice: return "notice";
	}
	return "";
}

}  // namespace tfdemo::capi
