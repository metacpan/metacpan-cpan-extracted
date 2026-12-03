// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
//
// The C API of libtfnet, built into the C library libtfdemo: a connection
// hands out its state as a tfdemo_parser view, so that tfdemo.h's state
// functions read it.
#include "tfnet.h"

#include <algorithm>
#include <string>
#include <type_traits>
#include <utility>
#include <variant>
#include <vector>

#include "../c_api_internal.hpp"
#include "tfnet/connection.hpp"

using namespace tfdemo::capi;

static_assert(std::variant_size_v<tfnet::Event> == TFNET_EVENT_CVAR_QUERY + 1 &&
		std::is_same_v<std::variant_alternative_t<TFNET_EVENT_ENTITY_FRAME, tfnet::Event>, tfnet::EntityFrameEvent> &&
		std::is_same_v<std::variant_alternative_t<TFNET_EVENT_STATS, tfnet::Event>, tfnet::StatsEvent> &&
		std::is_same_v<std::variant_alternative_t<TFNET_EVENT_CVAR_QUERY, tfnet::Event>, tfnet::CvarQueryEvent>,
	"tfnet_event_type numbers the alternatives of tfnet::Event");

struct tfnet_options {
	tfnet::ConnectOptions options;
};

struct tfnet_connection {
	explicit tfnet_connection(tfnet::ConnectOptions options) : connection(std::move(options)) {
		view.view = &connection.state();
	}

	tfnet::Connection connection;
	tfdemo_parser view;
	std::vector<tfnet::Event> events;
	// Per event, the user message view tfdemo.h's functions read.
	std::vector<tfdemo_user_message> user_messages;
};

namespace {

tfdemo_status status_of_net(tfnet::ErrorKind kind) {
	switch (kind) {
	case tfnet::ErrorKind::Network: return TFDEMO_ERROR_NETWORK;
	case tfnet::ErrorKind::Timeout: return TFDEMO_ERROR_TIMEOUT;
	case tfnet::ErrorKind::Rejected: return TFDEMO_ERROR_REJECTED;
	case tfnet::ErrorKind::State: return TFDEMO_ERROR_STATE;
	case tfnet::ErrorKind::Argument: return TFDEMO_ERROR_ARGUMENT;
	}
	return TFDEMO_ERROR_INTERNAL;
}

// guarded() of the C API, which also turns a tfnet::Error into its status.
template <typename Body>
tfdemo_status net_guarded(Body &&body) {
	std::optional<std::pair<tfdemo_status, std::string>> net_failure;
	const tfdemo_status status = guarded([&] {
		try {
			body();
		} catch (const tfnet::Error &error) {
			net_failure.emplace(status_of_net(error.kind()), error.what());
		}
	});
	return net_failure ? failed(net_failure->first, net_failure->second) : status;
}

// The event at an index; nullptr when out of range.
const tfnet::Event *event_at(const tfnet_connection *connection, size_t event) {
	return event < connection->events.size() ? &connection->events[event] : nullptr;
}

// The event at an index as one type; nullptr when out of range or of another type.
template <typename T>
const T *event_as(const tfnet_connection *connection, size_t event) {
	const tfnet::Event *found = event_at(connection, event);
	return found ? std::get_if<T>(found) : nullptr;
}

// The status for an event that is not of the type asked for.
template <typename T>
tfdemo_status require_event(const tfnet_connection *connection, size_t event, const T *&out) {
	if (!event_at(connection, event)) {
		return failed(TFDEMO_ERROR_ARGUMENT, "event index " + std::to_string(event) + " out of range");
	}
	out = event_as<T>(connection, event);
	return out ? TFDEMO_OK : failed(TFDEMO_ERROR_STATE, "event " + std::to_string(event) + " is of another type");
}

tfnet_stats stats_of(const tfnet::Stats &s) {
	return tfnet_stats{s.packets_received, s.bytes_received, s.packets_sent, s.bytes_sent, s.packets_lost,
		s.packets_dropped, s.reliable_transfers, s.entity_frames, s.level_changes,
		static_cast<int64_t>(s.connected_for.count())};
}

tfdemo_status require_text(const char *text, const char *what) {
	return text ? TFDEMO_OK : failed(TFDEMO_ERROR_ARGUMENT, std::string(what) + " is required");
}

// A cvar answer of the C API's status (c_enum_value of a tfnet_cvar_status)
// and value; Argument when they do not make one.
tfnet::CvarAnswer cvar_answer_of(int status, const char *value) {
	switch (status) {
	case TFNET_CVAR_VALUE:
		if (!value) {
			tfnet::fail(tfnet::ErrorKind::Argument, "a cvar answer of TFNET_CVAR_VALUE needs a value");
		}
		return std::string(value);
	case TFNET_CVAR_NOT_FOUND: return tfnet::CvarStatus::NotFound;
	case TFNET_CVAR_NOT_VALID: return tfnet::CvarStatus::NotValid;
	case TFNET_CVAR_PROTECTED: return tfnet::CvarStatus::Protected;
	case TFNET_CVAR_UNANSWERED: return tfnet::CvarStatus::Unanswered;
	default: tfnet::fail(tfnet::ErrorKind::Argument, "unknown cvar status " + std::to_string(status));
	}
}

tfnet_cvar_status cvar_status_of(const tfnet::CvarAnswer &answer) {
	if (std::holds_alternative<std::string>(answer)) {
		return TFNET_CVAR_VALUE;
	}
	switch (std::get<tfnet::CvarStatus>(answer)) {
	case tfnet::CvarStatus::NotFound: return TFNET_CVAR_NOT_FOUND;
	case tfnet::CvarStatus::NotValid: return TFNET_CVAR_NOT_VALID;
	case tfnet::CvarStatus::Protected: return TFNET_CVAR_PROTECTED;
	case tfnet::CvarStatus::Unanswered: return TFNET_CVAR_UNANSWERED;
	}
	return TFNET_CVAR_UNANSWERED;
}

// Adds or removes a subscription of a set.
template <typename Set, typename Value>
void subscribe_in(Set &set, Value value, int on) {
	if (on) {
		set.insert(std::move(value));
	} else {
		set.erase(value);
	}
}

}  // namespace

extern "C" {

tfnet_options *tfnet_options_new(tfnet_kind kind, const char *address) {
	if (!address || (kind != TFNET_SPECTATOR && kind != TFNET_PLAYER)) {
		failed(TFDEMO_ERROR_ARGUMENT, "a kind and an address are required");
		return nullptr;
	}
	tfnet_options *options = nullptr;
	guarded([&] {
		options = new tfnet_options{};
		options->options.kind = kind == TFNET_PLAYER ? tfnet::ConnectionKind::Player : tfnet::ConnectionKind::Spectator;
		options->options.address = address;
	});
	return options;
}

void tfnet_options_free(tfnet_options *options) { delete options; }

tfdemo_status tfnet_options_set_tables(tfnet_options *options, const char *demo_path) {
	if (const tfdemo_status status = require_text(demo_path, "a demo path"); status != TFDEMO_OK) {
		return status;
	}
	return net_guarded([&] { options->options.send_tables = tfnet::read_send_tables(demo_path); });
}

tfdemo_status tfnet_options_set_name(tfnet_options *options, const char *name) {
	if (const tfdemo_status status = require_text(name, "a name"); status != TFDEMO_OK) {
		return status;
	}
	return guarded([&] { options->options.name = name; });
}

tfdemo_status tfnet_options_set_version(tfnet_options *options, const char *version) {
	if (const tfdemo_status status = require_text(version, "a version"); status != TFDEMO_OK) {
		return status;
	}
	return guarded([&] { options->options.version = std::string(version); });
}

tfdemo_status tfnet_options_set_password(tfnet_options *options, const char *password) {
	if (const tfdemo_status status = require_text(password, "a password"); status != TFDEMO_OK) {
		return status;
	}
	return guarded([&] { options->options.password = password; });
}

tfdemo_status tfnet_options_set_steam_id(tfnet_options *options, uint64_t steam_id) {
	options->options.steam_id = steam_id;
	return TFDEMO_OK;
}

tfdemo_status tfnet_options_set_user_info(tfnet_options *options, const char *name, const char *value) {
	if (!name || !value || !*name) {
		return failed(TFDEMO_ERROR_ARGUMENT, "a name and a value are required");
	}
	return guarded([&] { options->options.user_info[name] = value; });
}

tfdemo_status tfnet_options_set_cvar_answer(
	tfnet_options *options, const char *name, tfnet_cvar_status status, const char *value) {
	if (!name || !*name) {
		return failed(TFDEMO_ERROR_ARGUMENT, "a cvar name is required");
	}
	return net_guarded([&] { options->options.cvar_answers[name] = cvar_answer_of(c_enum_value(status), value); });
}

tfdemo_status tfnet_options_set_timeouts(
	tfnet_options *options, int32_t connect_milliseconds, int32_t silence_milliseconds) {
	const auto longest = static_cast<int32_t>(tfnet::kMaxDuration.count());
	if (connect_milliseconds <= 0 || silence_milliseconds <= 0 || connect_milliseconds > longest ||
		silence_milliseconds > longest) {
		return failed(TFDEMO_ERROR_ARGUMENT, "timeouts must be above 0 and at most 24 hours");
	}
	options->options.connect_timeout = std::chrono::milliseconds(connect_milliseconds);
	options->options.timeout = std::chrono::milliseconds(silence_milliseconds);
	return TFDEMO_OK;
}

tfdemo_status tfnet_options_set_parse(tfnet_options *options, const tfdemo_options *parse) {
	if (!parse) {
		return failed(TFDEMO_ERROR_ARGUMENT, "no parse options");
	}
	options->options.parse_options.entities = parse->entities != 0;
	options->options.parse_options.temp_entities = parse->temp_entities != 0;
	options->options.parse_options.sounds = parse->sounds != 0;
	return TFDEMO_OK;
}

tfdemo_status tfnet_connect(const tfnet_options *options, tfnet_connection **out) {
	clear_out(out);
	if (!options || !out) {
		return failed(TFDEMO_ERROR_ARGUMENT, "options and out are required");
	}
	return net_guarded([&] { *out = new tfnet_connection(options->options); });
}

void tfnet_free(tfnet_connection *connection) {
	if (!connection) {
		return;
	}
	if (connection->connection.phase() != tfnet::Phase::Disconnected) {
		net_guarded([&] { connection->connection.disconnect(); });
	}
	delete connection;
}

tfdemo_status tfnet_poll(tfnet_connection *connection, int32_t timeout_milliseconds, size_t *event_count) {
	clear_out(event_count);
	if (!event_count) {
		return failed(TFDEMO_ERROR_ARGUMENT, "no event count");
	}
	return net_guarded([&] {
		connection->user_messages.clear();
		connection->events.clear();
		connection->events = connection->connection.poll(std::chrono::milliseconds(std::max(0, timeout_milliseconds)));
		connection->user_messages.resize(connection->events.size(), tfdemo_user_message{nullptr, {}, {}});
		for (std::size_t i = 0; i < connection->events.size(); ++i) {
			if (const auto *message = std::get_if<tfnet::UserMessageEvent>(&connection->events[i])) {
				connection->user_messages[i].message = &message->message;
			}
		}
		*event_count = connection->events.size();
	});
}

tfnet_phase tfnet_get_phase(const tfnet_connection *connection) {
	switch (connection->connection.phase()) {
	case tfnet::Phase::Signon: return TFNET_SIGNON;
	case tfnet::Phase::InGame: return TFNET_IN_GAME;
	case tfnet::Phase::Disconnected: return TFNET_DISCONNECTED;
	}
	return TFNET_DISCONNECTED;
}

const char *tfnet_get_version(const tfnet_connection *connection) { return connection->connection.version().c_str(); }

const tfdemo_parser *tfnet_state(const tfnet_connection *connection) { return &connection->view; }

tfdemo_status tfnet_send_command(tfnet_connection *connection, const char *command) {
	if (const tfdemo_status status = require_text(command, "a command"); status != TFDEMO_OK) {
		return status;
	}
	return net_guarded([&] { connection->connection.send_command(command); });
}

tfdemo_status tfnet_set_controls(tfnet_connection *connection, const tfnet_controls *controls) {
	if (!controls) {
		return failed(TFDEMO_ERROR_ARGUMENT, "no controls");
	}
	return net_guarded([&] {
		tfnet::Controls set;
		set.buttons = controls->buttons;
		set.view_angles = tfdemo::Vector{controls->view_angles[0], controls->view_angles[1], controls->view_angles[2]};
		if (controls->has_movement) {
			set.movement = tfdemo::Vector{controls->movement[0], controls->movement[1], controls->movement[2]};
		}
		set.impulse = controls->impulse;
		set.weapon_select = controls->weapon_select;
		connection->connection.set_controls(set);
	});
}

tfdemo_status tfnet_set_cvar_answer(
	tfnet_connection *connection, const char *name, tfnet_cvar_status status, const char *value) {
	if (!name || !*name) {
		return failed(TFDEMO_ERROR_ARGUMENT, "a cvar name is required");
	}
	return net_guarded(
		[&] { connection->connection.set_cvar_answer(name, cvar_answer_of(c_enum_value(status), value)); });
}

tfdemo_status tfnet_silence(tfnet_connection *connection, int32_t milliseconds) {
	return net_guarded([&] { connection->connection.silence(std::chrono::milliseconds(milliseconds)); });
}

tfdemo_status tfnet_disconnect(tfnet_connection *connection, const char *reason) {
	return net_guarded([&] { connection->connection.disconnect(reason ? reason : "Disconnect by user."); });
}

tfdemo_status tfnet_subscribe_entity_index(tfnet_connection *connection, int32_t index, int on) {
	if (index < 0 || index >= TFDEMO_MAX_ENTITIES) {
		return failed(TFDEMO_ERROR_ARGUMENT, "entity index " + std::to_string(index) + " out of range");
	}
	return guarded([&] {
		subscribe_in(connection->connection.subscriptions().entities, tfnet::EntitySelector::index(index), on);
	});
}

tfdemo_status tfnet_subscribe_entity_class(tfnet_connection *connection, const char *class_name, int on) {
	if (const tfdemo_status status = require_text(class_name, "a class name"); status != TFDEMO_OK) {
		return status;
	}
	return guarded([&] {
		subscribe_in(connection->connection.subscriptions().entities, tfnet::EntitySelector::of_class(class_name), on);
	});
}

tfdemo_status tfnet_subscribe_entity_self(tfnet_connection *connection, int on) {
	if (connection->connection.kind() != tfnet::ConnectionKind::Player) {
		return failed(TFDEMO_ERROR_STATE, "a spectator has no entity of its own");
	}
	return guarded(
		[&] { subscribe_in(connection->connection.subscriptions().entities, tfnet::EntitySelector::self(), on); });
}

tfdemo_status tfnet_subscribe_prop(tfnet_connection *connection, const char *name, int on) {
	if (const tfdemo_status status = require_text(name, "a property name"); status != TFDEMO_OK) {
		return status;
	}
	return guarded([&] {
		auto &props = connection->connection.subscriptions().props;
		props.erase(std::remove(props.begin(), props.end(), std::string(name)), props.end());
		if (on) {
			props.emplace_back(name);
		}
	});
}

tfdemo_status tfnet_subscribe_events(tfnet_connection *connection, int on) {
	return guarded([&] { connection->connection.subscriptions().subscribe_all_events(on != 0); });
}

tfdemo_status tfnet_subscribe_event(tfnet_connection *connection, const char *name, int on) {
	if (const tfdemo_status status = require_text(name, "an event name"); status != TFDEMO_OK) {
		return status;
	}
	return net_guarded([&] { connection->connection.subscriptions().subscribe_event(name, on != 0); });
}

tfdemo_status tfnet_subscribe(tfnet_connection *connection, tfnet_source source, int on) {
	tfnet::Subscriptions &subscriptions = connection->connection.subscriptions();
	switch (source) {
	case TFNET_SOURCE_USER_MESSAGES: subscriptions.user_messages = on != 0; return TFDEMO_OK;
	case TFNET_SOURCE_CHAT: subscriptions.chat = on != 0; return TFDEMO_OK;
	case TFNET_SOURCE_MENUS: subscriptions.menus = on != 0; return TFDEMO_OK;
	case TFNET_SOURCE_CONVARS: subscriptions.convars = on != 0; return TFDEMO_OK;
	case TFNET_SOURCE_PRINTS: subscriptions.prints = on != 0; return TFDEMO_OK;
	case TFNET_SOURCE_CVAR_QUERIES: subscriptions.cvar_queries = on != 0; return TFDEMO_OK;
	}
	return failed(TFDEMO_ERROR_ARGUMENT, "unknown source " + std::to_string(static_cast<int>(source)));
}

tfdemo_status tfnet_subscribe_stats(tfnet_connection *connection, int32_t interval_milliseconds) {
	if (interval_milliseconds < 0) {
		return failed(TFDEMO_ERROR_ARGUMENT, "a negative interval");
	}
	return net_guarded([&] {
		connection->connection.subscriptions().subscribe_stats(interval_milliseconds > 0
				? std::optional<std::chrono::milliseconds>(std::chrono::milliseconds(interval_milliseconds))
				: std::nullopt);
	});
}

int32_t tfnet_event_type_of(const tfnet_connection *connection, size_t event) {
	const tfnet::Event *found = event_at(connection, event);
	return found ? static_cast<int32_t>(found->index()) : -1;
}

int32_t tfnet_event_tick(const tfnet_connection *connection, size_t event) {
	const tfnet::Event *found = event_at(connection, event);
	if (!found) {
		return 0;
	}
	return std::visit(
		[](const auto &e) -> int32_t {
			if constexpr (std::is_same_v<std::decay_t<decltype(e)>, tfnet::ServerInfoEvent> ||
				std::is_same_v<std::decay_t<decltype(e)>, tfnet::LevelChangeEvent> ||
				std::is_same_v<std::decay_t<decltype(e)>, tfnet::DisconnectedEvent> ||
				std::is_same_v<std::decay_t<decltype(e)>, tfnet::StatsEvent>) {
				return 0;
			} else {
				return e.tick;
			}
		},
		*found);
}

tfdemo_status tfnet_event_disconnected(
	const tfnet_connection *connection, size_t event, tfnet_disconnect_cause *cause, const char **reason) {
	clear_out(cause);
	clear_out(reason);
	const tfnet::DisconnectedEvent *disconnected = nullptr;
	if (const tfdemo_status status = require_event(connection, event, disconnected); status != TFDEMO_OK) {
		return status;
	}
	if (cause) {
		*cause = static_cast<tfnet_disconnect_cause>(disconnected->cause);
	}
	if (reason) {
		*reason = disconnected->reason.c_str();
	}
	return TFDEMO_OK;
}

size_t tfnet_frame_entity_count(const tfnet_connection *connection, size_t event) {
	const auto *frame = event_as<tfnet::EntityFrameEvent>(connection, event);
	return frame ? frame->entities.size() : 0;
}

tfdemo_status tfnet_frame_entity_at(
	const tfnet_connection *connection, size_t event, size_t entity, tfnet_frame_entity *out) {
	clear_out(out);
	const tfnet::EntityFrameEvent *frame = nullptr;
	if (const tfdemo_status status = require_event(connection, event, frame); status != TFDEMO_OK) {
		return status;
	}
	if (!out || entity >= frame->entities.size()) {
		return failed(TFDEMO_ERROR_ARGUMENT, "no out, or entity " + std::to_string(entity) + " out of range");
	}
	const tfnet::EntityReport &report = frame->entities[entity];
	*out = tfnet_frame_entity{report.index, report.present ? 1 : 0, report.class_name.c_str(), report.serial,
		report.props.size(), report.simulation_tick ? 1 : 0, report.simulation_tick.value_or(0)};
	return TFDEMO_OK;
}

tfdemo_status tfnet_frame_entity_prop(const tfnet_connection *connection, size_t event, size_t entity, size_t prop,
	const char **name, tfdemo_prop_value *out) {
	clear_out(name);
	clear_out(out);
	const tfnet::EntityFrameEvent *frame = nullptr;
	if (const tfdemo_status status = require_event(connection, event, frame); status != TFDEMO_OK) {
		return status;
	}
	if (entity >= frame->entities.size() || prop >= frame->entities[entity].props.size()) {
		return failed(TFDEMO_ERROR_ARGUMENT, "entity or property out of range");
	}
	const tfnet::PropReport &report = frame->entities[entity].props[prop];
	if (name) {
		*name = report.name.c_str();
	}
	return fill_value(report.value, out);
}

const char *tfnet_game_event_name(const tfnet_connection *connection, size_t event) {
	const auto *game_event = event_as<tfnet::GameEventReport>(connection, event);
	return game_event ? game_event->name.c_str() : nullptr;
}

size_t tfnet_game_event_key_count(const tfnet_connection *connection, size_t event) {
	const auto *game_event = event_as<tfnet::GameEventReport>(connection, event);
	return game_event ? game_event->values.size() : 0;
}

tfdemo_status tfnet_game_event_key(
	const tfnet_connection *connection, size_t event, size_t key, const char **name, tfnet_value *out) {
	clear_out(name);
	clear_out(out);
	const tfnet::GameEventReport *game_event = nullptr;
	if (const tfdemo_status status = require_event(connection, event, game_event); status != TFDEMO_OK) {
		return status;
	}
	if (key >= game_event->values.size()) {
		return failed(TFDEMO_ERROR_ARGUMENT, "key " + std::to_string(key) + " out of range");
	}
	const auto &[key_name, value] = game_event->values[key];
	if (name) {
		*name = key_name.c_str();
	}
	if (out) {
		if (const auto *text = std::get_if<std::string>(&value)) {
			out->type = TFNET_VALUE_STRING;
			out->string_value = text->c_str();
		} else if (const auto *real = std::get_if<float>(&value)) {
			out->type = TFNET_VALUE_FLOAT;
			out->float_value = *real;
		} else if (const auto *number = std::get_if<std::int32_t>(&value)) {
			out->type = TFNET_VALUE_INT;
			out->int_value = *number;
		} else {
			out->type = TFNET_VALUE_BOOL;
			out->int_value = std::get<bool>(value) ? 1 : 0;
		}
	}
	return TFDEMO_OK;
}

const tfdemo_user_message *tfnet_user_message(const tfnet_connection *connection, size_t event) {
	if (!event_as<tfnet::UserMessageEvent>(connection, event)) {
		return nullptr;
	}
	return &connection->user_messages[event];
}

tfdemo_status tfnet_chat(const tfnet_connection *connection, size_t event, tfdemo_chat *out) {
	clear_out(out);
	const tfnet::ChatEvent *chat = nullptr;
	if (const tfdemo_status status = require_event(connection, event, chat); status != TFDEMO_OK) {
		return status;
	}
	if (!out) {
		return failed(TFDEMO_ERROR_ARGUMENT, "no chat to fill");
	}
	const tfdemo::ChatLine &line = chat->line;
	*out = tfdemo_chat{line.client, chat_kind_text(line), line.sender.c_str(), line.text.c_str()};
	return TFDEMO_OK;
}

tfdemo_status tfnet_menu_of(const tfnet_connection *connection, size_t event, tfnet_menu *out) {
	clear_out(out);
	const tfnet::MenuEvent *menu = nullptr;
	if (const tfdemo_status status = require_event(connection, event, menu); status != TFDEMO_OK) {
		return status;
	}
	if (!out) {
		return failed(TFDEMO_ERROR_ARGUMENT, "no menu to fill");
	}
	*out = tfnet_menu{menu->text.c_str(), menu->keys, menu->display_seconds};
	return TFDEMO_OK;
}

size_t tfnet_menu_item_count(const tfnet_connection *connection, size_t event) {
	const auto *menu = event_as<tfnet::MenuEvent>(connection, event);
	return menu ? menu->items.size() : 0;
}

tfdemo_status tfnet_menu_item_at(const tfnet_connection *connection, size_t event, size_t item, tfnet_menu_item *out) {
	clear_out(out);
	const tfnet::MenuEvent *menu = nullptr;
	if (const tfdemo_status status = require_event(connection, event, menu); status != TFDEMO_OK) {
		return status;
	}
	if (!out || item >= menu->items.size()) {
		return failed(TFDEMO_ERROR_ARGUMENT, "no out, or item " + std::to_string(item) + " out of range");
	}
	const tfnet::MenuItem &found = menu->items[item];
	*out = tfnet_menu_item{found.key, found.text.c_str(), found.selectable ? 1 : 0};
	return TFDEMO_OK;
}

size_t tfnet_convar_count(const tfnet_connection *connection, size_t event) {
	const auto *convars = event_as<tfnet::ConVarsEvent>(connection, event);
	return convars ? convars->convars.size() : 0;
}

tfdemo_status tfnet_convar(
	const tfnet_connection *connection, size_t event, size_t convar, const char **name, const char **value) {
	clear_out(name);
	clear_out(value);
	const tfnet::ConVarsEvent *convars = nullptr;
	if (const tfdemo_status status = require_event(connection, event, convars); status != TFDEMO_OK) {
		return status;
	}
	if (convar >= convars->convars.size()) {
		return failed(TFDEMO_ERROR_ARGUMENT, "cvar " + std::to_string(convar) + " out of range");
	}
	if (name) {
		*name = convars->convars[convar].name.c_str();
	}
	if (value) {
		*value = convars->convars[convar].value.c_str();
	}
	return TFDEMO_OK;
}

const char *tfnet_print_text(const tfnet_connection *connection, size_t event) {
	const auto *print = event_as<tfnet::PrintEvent>(connection, event);
	return print ? print->text.c_str() : nullptr;
}

tfdemo_status tfnet_cvar_query_of(const tfnet_connection *connection, size_t event, tfnet_cvar_query *out) {
	clear_out(out);
	const tfnet::CvarQueryEvent *query = nullptr;
	if (const tfdemo_status status = require_event(connection, event, query); status != TFDEMO_OK) {
		return status;
	}
	if (!out) {
		return failed(TFDEMO_ERROR_ARGUMENT, "no cvar query to fill");
	}
	const auto *value = std::get_if<std::string>(&query->answer);
	*out = tfnet_cvar_query{
		query->name.c_str(), query->cookie, cvar_status_of(query->answer), value ? value->c_str() : ""};
	return TFDEMO_OK;
}

tfdemo_status tfnet_event_stats(const tfnet_connection *connection, size_t event, tfnet_stats *out) {
	clear_out(out);
	const tfnet::StatsEvent *stats = nullptr;
	if (const tfdemo_status status = require_event(connection, event, stats); status != TFDEMO_OK) {
		return status;
	}
	if (!out) {
		return failed(TFDEMO_ERROR_ARGUMENT, "no stats to fill");
	}
	*out = stats_of(stats->stats);
	return TFDEMO_OK;
}

tfnet_stats tfnet_get_stats(const tfnet_connection *connection) { return stats_of(connection->connection.stats()); }

int32_t tfnet_simulation_tick(int64_t value, int32_t tick, int32_t entity_index) {
	return tfnet::simulation_tick(value, tick, entity_index);
}

}  // extern "C"
