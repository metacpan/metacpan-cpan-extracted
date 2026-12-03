// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
//
// The client side of a connection as the engine's client keeps it
// (engine/baseclientstate.cpp, client.cpp, hltvclientstate.cpp): the
// handshake with its resends, the signon states echoed back, the client
// info with the send table CRC, NET_Tick with the delta tick, baseline
// acknowledgements, cvar query answers, game event listening and user
// commands, all on the Channel of engine/net_chan.cpp.
#include "tfnet/connection.hpp"

#include <algorithm>
#include <random>
#include <string_view>

#include "socket.hpp"
#include "tfdemo/connectionless.hpp"
#include "tfdemo/netchan.hpp"
#include "tfnet/channel.hpp"

namespace tfnet {

namespace {

using Clock = std::chrono::steady_clock;

// How long the handshake waits for an answer before it asks again.
constexpr std::chrono::milliseconds kHandshakeResend{500};
// The made-up Steam ticket of a player (sv_lan 1 servers only read the SteamID).
constexpr std::size_t kTicketBytes = 32;
// The hashed CD key of a spectator, which SourceTV does not check.
constexpr const char *kCdKeyHash = "0123456789abcdef0123456789abcdef";
// SteamID64 of account 0 in the public universe.
constexpr std::uint64_t kSteamIdBase = 76561197960265728ull;
// The backup commands of every clc_Move (cl_cmdbackup's default).
constexpr std::size_t kBackupCommands = 2;
// The movement speed of the movement buttons (cl_forwardspeed, cl_sidespeed).
constexpr float kMoveSpeed = 450.0f;
// GetNetworkBase: the window of the tick-count encoded properties.
constexpr std::int64_t kTimestampNetworkingBase = 100;
constexpr std::int64_t kTimestampRandomizeWindow = 32;
constexpr std::size_t kMaxSetConVars = 255;
// The datagrams one poll takes before it looks at its deadline again.
constexpr std::size_t kMaxDatagramsPerPoll = 256;
// The longest text the parts of one menu (ShowMenu) join into; a longer menu
// is dropped, so that a server cannot make it grow without end.
constexpr std::size_t kMaxMenuText = 4096;

std::map<std::string, std::string> user_info_of(const ConnectOptions &options) {
	std::map<std::string, std::string> info = {
		{"rate", "1048576"},
		{"cl_updaterate", "66"},
		{"cl_cmdrate", "66"},
		{"cl_interp_ratio", "2"},
		{"cl_interp", "0"},
	};
	for (const auto &[name, value] : options.user_info) {
		info[name] = value;
	}
	info["name"] = options.name;
	return info;
}

std::chrono::microseconds packet_interval_of(const std::map<std::string, std::string> &info) {
	const std::string &rate = info.at("cl_cmdrate");
	char *end = nullptr;
	const double per_second = std::strtod(rate.c_str(), &end);
	if (end == rate.c_str() || *end != '\0' || !(per_second >= 1.0 && per_second <= 1000.0)) {
		fail(ErrorKind::Argument, "cl_cmdrate \"" + rate + "\" is no rate between 1 and 1000");
	}
	return std::chrono::microseconds(static_cast<std::int64_t>(1e6 / per_second));
}

void require_text(const std::string &text, const std::string &what) {
	if (text.find('\0') != std::string::npos) {
		fail(ErrorKind::Argument, what + " holds a NUL");
	}
}

// A timeout or interval the connection takes: above 0, at most kMaxDuration.
void require_duration(std::chrono::milliseconds duration, const std::string &what) {
	if (duration.count() <= 0 || duration > kMaxDuration) {
		fail(ErrorKind::Argument,
			what + " of " + std::to_string(duration.count()) + " ms is not above 0 and at most 24 hours");
	}
}

std::uint32_t random_challenge() {
	std::random_device device;
	// CBaseClientState::Connect: 12 random bits above 16.
	return ((device() & 0x0FFFu) << 16) | (device() & 0xFFFFu);
}

// The items of a menu's text: the lines that start with "->N. " or "N. ",
// as SourceMod's radio menus write them (CRadioDisplay::DrawItem).
std::vector<MenuItem> menu_items_of(const std::string &text, std::uint16_t keys) {
	std::vector<MenuItem> items;
	std::size_t start = 0;
	while (start < text.size()) {
		const std::size_t end = std::min(text.find('\n', start), text.size());
		std::string_view line = std::string_view(text).substr(start, end - start);
		start = end + 1;
		if (line.substr(0, 2) == "->") {
			line.remove_prefix(2);
		}
		const bool numbered = line.size() >= 3 && line[0] >= '0' && line[0] <= '9' && line.substr(1, 2) == ". ";
		if (!numbered) {
			continue;  // the title, or a line of text
		}
		const int key = line[0] - '0';
		const int bit = key == 0 ? 9 : key - 1;
		items.push_back(MenuItem{key, std::string(line.substr(3)), (keys & (1u << bit)) != 0});
	}
	return items;
}

// The ShowMenu user message: valid keys, display time, more parts to come, text.
struct MenuPart {
	std::uint16_t keys = 0;
	int display_seconds = 0;
	bool more = false;
	std::string text;
};

// A ParseError when the message is too short for its fields.
MenuPart read_menu_part(const tfdemo::UserMessage &message) {
	tfdemo::BitStream data = message.data;
	data.seek(0);
	MenuPart part;
	part.keys = data.read_u16();
	const std::uint8_t display = data.read_u8();  // a signed char: -1 shows until chosen
	part.display_seconds = display >= 128 ? int(display) - 256 : int(display);
	part.more = data.read_u8() != 0;
	part.text = data.read_string();
	return part;
}

// The parts of ShowMenu messages joined into menus. A menu whose text grows
// beyond kMaxMenuText is dropped with every part of it still to come.
class MenuAssembler {
public:
	// The menu this part completes, if it completes one.
	std::optional<MenuEvent> add(const MenuPart &part, tfdemo::ServerTick tick) {
		if (overflowed_) {
			overflowed_ = part.more;  // the dropped menu's last part ends the drop
			return std::nullopt;
		}
		if (text_.size() + part.text.size() > kMaxMenuText) {
			text_.clear();
			overflowed_ = part.more;
			return std::nullopt;
		}
		text_ += part.text;
		if (part.more) {
			return std::nullopt;
		}
		std::string text = std::exchange(text_, {});
		std::vector<MenuItem> items = menu_items_of(text, part.keys);
		return MenuEvent{tick, std::move(text), part.keys, part.display_seconds, std::move(items)};
	}

	// Drops the menu being joined.
	void clear() {
		text_.clear();
		overflowed_ = false;
	}

private:
	std::string text_;
	bool overflowed_ = false;
};

}  // namespace

const char *to_string(ConnectionKind kind) noexcept {
	return kind == ConnectionKind::Spectator ? "spectator" : "player";
}

const char *to_string(Phase phase) noexcept {
	switch (phase) {
	case Phase::Signon: return "signon";
	case Phase::InGame: return "in-game";
	case Phase::Disconnected: return "disconnected";
	}
	return "unknown";
}

const char *to_string(DisconnectCause cause) noexcept {
	switch (cause) {
	case DisconnectCause::Server: return "server";
	case DisconnectCause::Timeout: return "timeout";
	case DisconnectCause::Error: return "error";
	case DisconnectCause::Local: return "local";
	}
	return "unknown";
}

const char *to_string(CvarStatus status) noexcept {
	switch (status) {
	case CvarStatus::NotFound: return "not_found";
	case CvarStatus::NotValid: return "not_valid";
	case CvarStatus::Protected: return "protected";
	case CvarStatus::Unanswered: return "unanswered";
	}
	return "unknown";
}

std::vector<std::string> default_entity_props() { return {"m_vecOrigin", "m_angRotation", "m_flSimulationTime"}; }

void Subscriptions::subscribe_all_events(bool on) {
	events = on ? std::optional<std::set<std::string>>(std::set<std::string>{}) : std::nullopt;
}

void Subscriptions::subscribe_event(const std::string &name, bool on) {
	const bool all_events = events && events->empty();
	if (all_events && !on) {
		fail(ErrorKind::Argument,
			"cannot unsubscribe one event while subscribed to all events; unsubscribe all and subscribe the wanted "
			"ones");
	}
	if (all_events) {
		return;  // one more name changes nothing
	}
	if (on) {
		events = events.value_or(std::set<std::string>{});
		events->insert(name);
		return;
	}
	if (!events) {
		return;
	}
	events->erase(name);
	if (events->empty()) {
		events.reset();  // an empty set would subscribe to all
	}
}

void Subscriptions::subscribe_stats(std::optional<std::chrono::milliseconds> interval) {
	if (interval) {
		require_duration(*interval, "a statistics interval");
	}
	stats_interval = interval;
}

tfdemo::ServerTick simulation_tick(std::int64_t value, tfdemo::ServerTick tick, int entity_index) noexcept {
	const std::int64_t now = tick;
	const std::int64_t base =
		kTimestampNetworkingBase * ((now - entity_index % kTimestampRandomizeWindow) / kTimestampNetworkingBase);
	std::int64_t at = base + value;
	while (at < now - 127) {
		at += 256;
	}
	while (at > now + 127) {
		at -= 256;
	}
	return static_cast<tfdemo::ServerTick>(at);
}

std::shared_ptr<const tfdemo::SendTableRegistry> read_send_tables(const std::string &demo_path) {
	struct TablesReached : tfdemo::DemoHandler {
		bool reached = false;
		void on_data_tables(const tfdemo::ParserState &) override { reached = true; }
	};
	tfdemo::ParseOptions options;
	options.entities = false;
	options.temp_entities = false;
	options.sounds = false;
	tfdemo::DemoParser parser(tfdemo::DemoFile::open(demo_path), options);
	TablesReached handler;
	while (!handler.reached && parser.step(handler)) {
	}
	if (!handler.reached) {
		tfdemo::fail(tfdemo::ErrorKind::State, demo_path + " has no send tables (no DataTables frame)");
	}
	return parser.state().shared_send_tables();
}

// ------------------------------------------------------------------- Impl

struct Connection::Impl : tfdemo::DemoHandler {
	explicit Impl(ConnectOptions connect_options);

	std::vector<Event> poll(std::chrono::milliseconds timeout);
	void poll_until(Clock::time_point deadline);
	void send_command(const std::string &command);
	void set_controls(const Controls &new_controls);
	void set_cvar_answer(const std::string &name, CvarAnswer answer);
	void silence(std::chrono::milliseconds duration);
	void disconnect(const std::string &reason, DisconnectCause cause);

	// The handshake.
	tfdemo::ConnectionlessPacket exchange(const tfdemo::ConnectionlessPacket &request, Clock::time_point deadline,
		bool (*answers)(const tfdemo::ConnectionlessPacket &, std::uint32_t));
	std::string query_version(Clock::time_point deadline);
	std::uint32_t get_challenge(Clock::time_point deadline);
	Channel connect(std::uint32_t server_challenge, Clock::time_point deadline);

	// Receiving.
	void receive(std::vector<std::uint8_t> datagram);
	void process_messages(tfdemo::BitStream messages);
	void before_message(const tfdemo::Message &message);
	void after_message(const tfdemo::Message &message);
	void set_signon_state(tfdemo::SignonState state, std::int32_t count);
	void enter_game();
	void answer_cvar_query(const tfdemo::GetCvarValueMessage &query, tfdemo::ServerTick tick);
	void report_entity_frame();

	// Sending.
	void queue(const tfdemo::ClientMessage &message);
	void send_packet();
	void send_listen_events();
	tfdemo::UserCommand next_user_command();

	// DemoHandler: what the state tells after applying a message.
	void on_game_event(const tfdemo::ParserState &state, const tfdemo::GameEvent &event) override;
	void on_user_message(const tfdemo::ParserState &state, const tfdemo::UserMessage &message) override;
	void report_menu_part(const tfdemo::UserMessage &message, tfdemo::ServerTick tick);

	ConnectOptions options;
	std::map<std::string, std::string> user_info;
	std::map<std::string, CvarAnswer> cvar_answers;
	std::chrono::microseconds packet_interval;
	// Checked before anything goes to the server.
	std::uint32_t send_table_crc;
	detail::UdpSocket socket;
	std::uint32_t client_challenge = random_challenge();
	// The handshake: the version, then the challenge and the connect.
	Clock::time_point handshake_deadline;
	std::string version;
	Channel channel;
	tfdemo::MessageProcessor processor;
	tfdemo::SplitReassembler splits;

	Phase phase = Phase::Signon;
	tfdemo::SignonState signon = tfdemo::SignonState::Connected;
	std::int32_t server_count = -1;
	// m_nDeltaTick: the tick of the last frame received, -1 for a full update.
	tfdemo::ServerTick delta_tick = -1;
	bool listening = false;
	bool disconnect_queued = false;
	// The player's own entity (player slot + 1) from the last server info.
	std::optional<int> own_entity;

	Clock::time_point opened = Clock::now();
	Clock::time_point last_received = opened;
	Clock::time_point next_packet = opened;
	Clock::time_point next_stats = opened;
	// Nothing is sent before this (Connection::silence).
	Clock::time_point silent_until = opened;

	Controls controls;
	std::vector<tfdemo::UserCommand> sent_commands;
	std::int32_t next_command_number = 1;

	Subscriptions subscriptions;
	std::vector<Event> events;
	Stats stats;
	MenuAssembler menus;

	// The flat indices of the subscribed properties per class, for one
	// registry and one list of names.
	struct ClassProps {
		std::vector<std::pair<std::string, int>> props;
		std::optional<int> simulation_time;
	};
	const tfdemo::SendTableRegistry *props_registry = nullptr;
	std::vector<std::string> props_names;
	std::map<int, ClassProps> props_by_class;
	const ClassProps &props_of(const tfdemo::ServerClass &server_class);
};

// A cvar answer that fits clc_RespondCvarValue.
void require_cvar_answer(const std::string &name, const CvarAnswer &answer) {
	require_text(name, "a cvar answer's name");
	if (const auto *value = std::get_if<std::string>(&answer)) {
		require_text(*value, "the cvar answer of " + name);
	}
}

// The socket to the server. The LAN guard's first half: a player talks only
// to a private address, chosen among the resolved ones before anything is
// sent (an Error of kind Rejected when there is none).
detail::UdpSocket socket_to(const ConnectOptions &options) {
	return detail::UdpSocket(
		options.address, options.kind == ConnectionKind::Player ? detail::Peers::PrivateOnly : detail::Peers::Any);
}

// The checks of the options that need no server; the CRC of their send tables.
std::uint32_t checked_options_crc(const ConnectOptions &options, const std::map<std::string, std::string> &user_info) {
	if (!options.send_tables || !options.send_tables->loaded()) {
		fail(ErrorKind::Argument, "a connection needs the send tables of a demo of the same server build");
	}
	require_duration(options.connect_timeout, "a connect timeout");
	require_duration(options.timeout, "a timeout");
	if (user_info.size() > kMaxSetConVars) {
		fail(ErrorKind::Argument, std::to_string(user_info.size()) + " user info cvars, at most 255 fit");
	}
	for (const auto &[name, value] : user_info) {
		require_text(name, "a user info name");
		require_text(value, "user info " + name);
	}
	require_text(options.name, "the name");
	require_text(options.password, "the password");
	for (const auto &[name, answer] : options.cvar_answers) {
		require_cvar_answer(name, answer);
	}
	return tfdemo::send_table_crc(*options.send_tables);
}

tfdemo::DemoHeader live_header() {
	tfdemo::DemoHeader header;
	header.network_protocol = tfdemo::kNetworkProtocol;
	return header;
}

Connection::Impl::Impl(ConnectOptions connect_options)
	: options(std::move(connect_options)), user_info(user_info_of(options)), cvar_answers(options.cvar_answers),
	  packet_interval(packet_interval_of(user_info)), send_table_crc(checked_options_crc(options, user_info)),
	  socket(socket_to(options)), handshake_deadline(Clock::now() + options.connect_timeout),
	  version(options.version.has_value() ? *options.version : query_version(handshake_deadline)),
	  channel(connect(get_challenge(handshake_deadline), handshake_deadline)),
	  processor(live_header(), options.parse_options, tfdemo::ClassSource::Messages) {
	processor.use_send_tables(*this, options.send_tables);
	// CClientState::SetSignonState(Connected): the user info, then the state.
	opened = Clock::now();
	last_received = opened;
	next_packet = opened;
	next_stats = opened;
	silent_until = opened;
	set_signon_state(tfdemo::SignonState::Connected, -1);
}

tfdemo::ConnectionlessPacket Connection::Impl::exchange(const tfdemo::ConnectionlessPacket &request,
	Clock::time_point deadline, bool (*answers)(const tfdemo::ConnectionlessPacket &, std::uint32_t)) {
	const std::vector<std::uint8_t> bytes = tfdemo::write_connectionless(request);
	while (Clock::now() < deadline) {
		socket.send(bytes);
		const Clock::time_point resend = std::min(deadline, Clock::now() + kHandshakeResend);
		while (Clock::now() < resend) {
			const auto datagram =
				socket.receive(std::chrono::duration_cast<std::chrono::milliseconds>(resend - Clock::now()) +
					std::chrono::milliseconds(1));
			// The header and the kind byte of a connectionless packet, at least.
			if (!datagram || datagram->size() < 5 ||
				tfdemo::datagram_kind(datagram->data(), datagram->size()) != tfdemo::DatagramKind::Connectionless) {
				continue;
			}
			try {
				tfdemo::ConnectionlessPacket answer = tfdemo::read_connectionless(datagram->data(), datagram->size());
				if (const auto *rejected = std::get_if<tfdemo::ConnectionRejected>(&answer)) {
					if (rejected->client_challenge == client_challenge) {
						fail(ErrorKind::Rejected, socket.peer() + " refused the connection: " + rejected->reason);
					}
					continue;
				}
				if (answers(answer, client_challenge)) {
					return answer;
				}
			} catch (const tfdemo::ParseError &) {
				// Not an answer of this server's kind; the next one may be.
				continue;
			}
		}
	}
	fail(ErrorKind::Timeout,
		"no answer from " + socket.peer() +
			" (a server ignores packets from 127.0.0.1: use the machine's own address; SourceTV answers on tv_port)");
}

std::string Connection::Impl::query_version(Clock::time_point deadline) {
	tfdemo::InfoRequest request;
	for (int attempt = 0; attempt < 2; ++attempt) {
		const tfdemo::ConnectionlessPacket answer = exchange(request, deadline, [](const auto &packet, std::uint32_t) {
			return std::holds_alternative<tfdemo::InfoReply>(packet) ||
				std::holds_alternative<tfdemo::InfoChallenge>(packet);
		});
		if (const auto *info = std::get_if<tfdemo::InfoReply>(&answer)) {
			return info->version;
		}
		// The server wants its challenge in the query.
		request.challenge = std::get<tfdemo::InfoChallenge>(answer).challenge;
	}
	fail(ErrorKind::Timeout, socket.peer() + " does not answer its server query (A2S_INFO)");
}

std::uint32_t Connection::Impl::get_challenge(Clock::time_point deadline) {
	const tfdemo::ConnectionlessPacket answer =
		exchange(tfdemo::GetChallenge{client_challenge}, deadline, [](const auto &packet, std::uint32_t mine) {
			const auto *challenge = std::get_if<tfdemo::ConnectChallenge>(&packet);
			return challenge && challenge->client_challenge == mine;
		});
	const auto &challenge = std::get<tfdemo::ConnectChallenge>(answer);
	const tfdemo::AuthProtocol wanted =
		options.kind == ConnectionKind::Spectator ? tfdemo::AuthProtocol::HashedCdKey : tfdemo::AuthProtocol::Steam;
	if (challenge.auth_protocol != wanted) {
		fail(ErrorKind::Argument,
			options.kind == ConnectionKind::Spectator
				? socket.peer() + " is a game port, which players connect to; spectators connect to SourceTV's port"
				: socket.peer() + " is SourceTV's port, which spectators connect to; players connect to the game port");
	}
	// The LAN guard's second half: the challenge must say the server is not
	// secure (not VAC secured). The SteamID and the secure byte come
	// together, so a challenge without the SteamID does not tell: refused.
	if (options.kind == ConnectionKind::Player && !challenge.server_steam_id) {
		fail(ErrorKind::Rejected,
			socket.peer() +
				"'s challenge does not tell whether the server is secure (it has no server SteamID): tfnet players "
				"only join servers on sv_lan 1");
	}
	if (options.kind == ConnectionKind::Player && challenge.secure) {
		fail(ErrorKind::Rejected,
			socket.peer() +
				" is a secure server (its challenge says secure, as on sv_lan 0): tfnet players only join servers on "
				"sv_lan 1");
	}
	return challenge.server_challenge;
}

Channel Connection::Impl::connect(std::uint32_t server_challenge, Clock::time_point deadline) {
	tfdemo::ConnectRequest request;
	request.server_challenge = server_challenge;
	request.client_challenge = client_challenge;
	request.name = options.name;
	request.password = options.password;
	request.version = version;
	if (options.kind == ConnectionKind::Spectator) {
		request.auth = std::string(kCdKeyHash);
	} else {
		request.auth = tfdemo::SteamAuth{options.steam_id, std::vector<std::uint8_t>(kTicketBytes, 0)};
	}
	exchange(request, deadline, [](const auto &packet, std::uint32_t mine) {
		const auto *accepted = std::get_if<tfdemo::ConnectionAccepted>(&packet);
		return accepted && accepted->client_challenge == mine;
	});
	return Channel(server_challenge);
}

// --------------------------------------------------------------- receiving

std::vector<Event> Connection::Impl::poll(std::chrono::milliseconds timeout) {
	if (phase == Phase::Disconnected) {
		if (events.empty()) {
			fail(ErrorKind::State, "the connection is closed");
		}
		return std::exchange(events, {});
	}
	if (subscriptions.stats_interval) {
		require_duration(*subscriptions.stats_interval, "a statistics interval");
	}
	if (options.kind == ConnectionKind::Spectator && subscriptions.entities.count(EntitySelector::self()) > 0) {
		fail(ErrorKind::State, "a spectator has no entity of its own (EntitySelector::self)");
	}
	if (!subscriptions.menus) {
		menus.clear();  // a menu joined while unsubscribed would be cut
	}
	const Clock::time_point deadline = Clock::now() + timeout;
	try {
		poll_until(deadline);
	} catch (const Error &error) {
		disconnect(error.what(), DisconnectCause::Error);
	} catch (const tfdemo::ParseError &error) {
		disconnect(std::string("the server sent what cannot be read: ") + error.what(), DisconnectCause::Error);
	} catch (const std::exception &error) {
		disconnect(error.what(), DisconnectCause::Error);
	}
	stats.connected_for = std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - opened);
	return std::exchange(events, {});
}

void Connection::Impl::poll_until(Clock::time_point deadline) {
	std::size_t handled = 0;
	for (;;) {
		const Clock::time_point now = Clock::now();
		// Every datagram waiting is taken before the deadline counts, up to a
		// bound, so that polling without waiting keeps up with the server.
		const Clock::time_point wake = handled > 0 ? now : std::min(deadline, next_packet);
		std::optional<std::vector<std::uint8_t>> datagram =
			socket.receive(std::chrono::duration_cast<std::chrono::milliseconds>(
				wake > now ? wake - now + std::chrono::microseconds(999) : Clock::duration::zero()));
		if (datagram) {
			last_received = Clock::now();
			receive(std::move(*datagram));
			++handled;
		}
		if (phase == Phase::Disconnected) {
			return;
		}
		// CL_CheckForTimeout: a signon gets SIGNON_TIME_OUT at least.
		// The server's silence counts from the end of the client's own.
		const std::chrono::milliseconds silence_limit =
			phase == Phase::Signon ? std::max(options.timeout, kSignonTimeout) : options.timeout;
		if (Clock::now() - std::max(last_received, silent_until) > silence_limit) {
			disconnect("no packet from the server for " + std::to_string(silence_limit.count()) + " ms",
				DisconnectCause::Timeout);
			return;
		}
		if (Clock::now() >= next_packet) {
			send_packet();
			next_packet = std::max(next_packet + packet_interval, Clock::now());
		}
		if (subscriptions.stats_interval && Clock::now() >= next_stats) {
			stats.connected_for = std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - opened);
			events.emplace_back(StatsEvent{stats});
			next_stats = Clock::now() + *subscriptions.stats_interval;
		}
		if (datagram && handled < kMaxDatagramsPerPoll) {
			continue;
		}
		handled = 0;
		// Back with what happened once nothing more is waiting, or in time.
		if (!events.empty() || Clock::now() >= deadline) {
			return;
		}
	}
}

namespace {

// A datagram as NET_ReceiveDatagram unwraps it, once: a split datagram
// joined, then a compressed one decompressed. What the engine drops (a
// broken split part or compression, a packet too short for its header) is
// dropped; only what the server sends inside a valid packet can end the
// connection.
std::optional<std::vector<std::uint8_t>> unwrapped(
	tfdemo::SplitReassembler &splits, std::vector<std::uint8_t> datagram) {
	if (tfdemo::datagram_kind(datagram.data(), datagram.size()) == tfdemo::DatagramKind::SplitPart) {
		auto whole = splits.add(tfdemo::read_split_part(datagram.data(), datagram.size()));
		if (!whole || whole->size() < 4) {
			return std::nullopt;
		}
		datagram = std::move(*whole);
	}
	if (tfdemo::datagram_kind(datagram.data(), datagram.size()) == tfdemo::DatagramKind::Compressed) {
		datagram = tfdemo::decompress_datagram(datagram.data(), datagram.size());
	}
	if (datagram.size() < tfdemo::kNetchanHeaderBytes ||
		tfdemo::datagram_kind(datagram.data(), datagram.size()) != tfdemo::DatagramKind::Netchan) {
		return std::nullopt;  // a late answer of the handshake, or nested wrapping
	}
	return datagram;
}

}  // namespace

void Connection::Impl::receive(std::vector<std::uint8_t> datagram) {
	++stats.packets_received;
	stats.bytes_received += datagram.size();
	if (datagram.size() < 4) {
		++stats.packets_dropped;
		return;
	}
	std::variant<tfdemo::ReceivedPacket, tfdemo::DroppedPacket> result = tfdemo::DroppedPacket{};
	try {
		auto netchan = unwrapped(splits, std::move(datagram));
		if (!netchan) {
			return;
		}
		result = channel.receive(tfdemo::Bytes::take(std::move(*netchan)));
	} catch (const tfdemo::ParseError &) {
		++stats.packets_dropped;  // the engine drops a datagram it cannot unwrap
		return;
	}
	if (std::holds_alternative<tfdemo::DroppedPacket>(result)) {
		++stats.packets_dropped;
		return;
	}
	const auto &packet = std::get<tfdemo::ReceivedPacket>(result);
	stats.packets_lost += static_cast<std::uint64_t>(std::max(0, packet.lost_before));
	for (const tfdemo::ReliableTransfer &transfer : packet.transfers) {
		if (transfer.file) {
			continue;  // files are never asked for
		}
		++stats.reliable_transfers;
		process_messages(tfdemo::BitStream(transfer.data));
		if (phase == Phase::Disconnected) {
			return;
		}
	}
	process_messages(packet.messages);
}

void Connection::Impl::process_messages(tfdemo::BitStream messages) {
	while (messages.bits_left() >= tfdemo::kMessageTypeBits && phase != Phase::Disconnected) {
		const tfdemo::MessageType type = tfdemo::read_message_type(messages);
		const tfdemo::Message message = tfdemo::read_message(type, messages, tfdemo::kNetworkProtocol);
		before_message(message);
		if (phase == Phase::Disconnected) {
			return;
		}
		processor.process_message(*this, message);
		after_message(message);
	}
}

void Connection::Impl::before_message(const tfdemo::Message &message) {
	const tfdemo::ServerTick tick = processor.state().server_tick();
	if (const auto *signon_state = std::get_if<tfdemo::SignonStateMessage>(&message)) {
		set_signon_state(signon_state->state, signon_state->spawn_count);
	} else if (const auto *info = std::get_if<tfdemo::ServerInfoMessage>(&message)) {
		if (info->protocol != tfdemo::kNetworkProtocol) {
			tfdemo::fail(tfdemo::ErrorKind::Unsupported,
				"the server speaks network protocol " + std::to_string(info->protocol) + ", not 24");
		}
		server_count = info->server_count;
		own_entity = info->player_slot + 1;
		events.emplace_back(ServerInfoEvent{*info});
	} else if (const auto *entities = std::get_if<tfdemo::PacketEntitiesMessage>(&message)) {
		// CBaseClientState::ProcessPacketEntities.
		if (signon < tfdemo::SignonState::Spawn) {
			tfdemo::fail(tfdemo::ErrorKind::State, "entities before the signon reached Spawn");
		}
		if (signon == tfdemo::SignonState::Spawn) {
			if (entities->delta_from) {
				tfdemo::fail(tfdemo::ErrorKind::State, "a delta of entities while spawning");
			}
			enter_game();
		}
	} else if (const auto *disconnect_message = std::get_if<tfdemo::DisconnectMessage>(&message)) {
		phase = Phase::Disconnected;
		events.emplace_back(DisconnectedEvent{DisconnectCause::Server, disconnect_message->reason});
	} else if (const auto *query = std::get_if<tfdemo::GetCvarValueMessage>(&message)) {
		answer_cvar_query(*query, tick);
	} else if (const auto *file = std::get_if<tfdemo::FileMessage>(&message)) {
		// The server asks for a file (a spray): the client denies it.
		queue(tfdemo::FileMessage{file->transfer_id, file->file_name, false});
	} else if (const auto *convars = std::get_if<tfdemo::SetConVarMessage>(&message)) {
		if (subscriptions.convars) {
			events.emplace_back(ConVarsEvent{tick, convars->convars});
		}
	} else if (const auto *print = std::get_if<tfdemo::PrintMessage>(&message)) {
		if (subscriptions.prints) {
			events.emplace_back(PrintEvent{tick, print->text});
		}
	}
}

void Connection::Impl::after_message(const tfdemo::Message &message) {
	const auto *entities = std::get_if<tfdemo::PacketEntitiesMessage>(&message);
	if (!entities) {
		return;
	}
	const tfdemo::ServerTick tick = processor.state().server_tick();
	if (entities->update_baseline) {
		// The server uses the new baselines once this arrives.
		queue(tfdemo::BaselineAckMessage{tick, entities->baseline});
	}
	if (delta_tick >= 0 || !entities->delta_from) {
		delta_tick = tick;
	}
	++stats.entity_frames;
	if (!subscriptions.entities.empty()) {
		report_entity_frame();
	}
}

// CBaseClientState::SetSignonState with the steps of CClientState's, and
// the state sent back as the engine's client sends it.
void Connection::Impl::set_signon_state(tfdemo::SignonState state, std::int32_t count) {
	if (state > tfdemo::SignonState::ChangeLevel) {
		tfdemo::fail(tfdemo::ErrorKind::Malformed, "signon state " + std::to_string(int(state)));
	}
	if (state > tfdemo::SignonState::Connected && state <= signon && state != tfdemo::SignonState::ChangeLevel) {
		tfdemo::fail(tfdemo::ErrorKind::State,
			"signon state " + std::to_string(int(state)) + " at " + std::to_string(int(signon)));
	}
	if (count != server_count && count != -1 && server_count != -1) {
		tfdemo::fail(tfdemo::ErrorKind::State,
			"spawn count " + std::to_string(count) + " of server count " + std::to_string(server_count));
	}
	signon = state;
	switch (state) {
	case tfdemo::SignonState::Connected: {
		// The start of a signon: the first one, or again after a level change.
		channel.clear();
		phase = Phase::Signon;
		delta_tick = -1;
		listening = false;
		menus.clear();
		tfdemo::SetConVarMessage convars;
		for (const auto &[name, value] : user_info) {
			convars.convars.push_back({name, value});
		}
		queue(convars);
		break;
	}
	case tfdemo::SignonState::New: {
		tfdemo::ClientInfoMessage info;
		info.server_count = server_count;
		info.send_table_crc = send_table_crc;
		info.friends_id =
			options.kind == ConnectionKind::Player ? static_cast<std::uint32_t>(options.steam_id - kSteamIdBase) : 0;
		info.friends_name = options.name;
		queue(info);
		count = server_count;
		break;
	}
	case tfdemo::SignonState::Full:
		// Reached with the first full frame, or told by the server itself.
		if (phase != Phase::InGame) {
			phase = Phase::InGame;
			events.emplace_back(InGameEvent{processor.state().server_tick()});
		}
		break;
	case tfdemo::SignonState::ChangeLevel:
		phase = Phase::Signon;
		delta_tick = -1;
		menus.clear();
		++stats.level_changes;
		events.emplace_back(LevelChangeEvent{});
		break;
	default: break;
	}
	queue(tfdemo::SignonStateMessage{state, count});
}

void Connection::Impl::enter_game() { set_signon_state(tfdemo::SignonState::Full, server_count); }

namespace {

// The status clc_RespondCvarValue sends for an answer; none when unanswered.
std::optional<tfdemo::CvarQueryStatus> response_status_of(const CvarAnswer &answer) {
	if (std::holds_alternative<std::string>(answer)) {
		return tfdemo::CvarQueryStatus::ValueIntact;
	}
	switch (std::get<CvarStatus>(answer)) {
	case CvarStatus::NotFound: return tfdemo::CvarQueryStatus::CvarNotFound;
	case CvarStatus::NotValid: return tfdemo::CvarQueryStatus::NotACvar;
	case CvarStatus::Protected: return tfdemo::CvarQueryStatus::CvarProtected;
	case CvarStatus::Unanswered: return std::nullopt;
	}
	return std::nullopt;
}

}  // namespace

// The answer of cvar_answers, else the user info value, else NotFound.
void Connection::Impl::answer_cvar_query(const tfdemo::GetCvarValueMessage &query, tfdemo::ServerTick tick) {
	CvarAnswer answer = CvarStatus::NotFound;
	if (const auto set = cvar_answers.find(query.cvar_name); set != cvar_answers.end()) {
		answer = set->second;
	} else if (const auto info = user_info.find(query.cvar_name); info != user_info.end()) {
		answer = info->second;
	}
	if (subscriptions.cvar_queries) {
		events.emplace_back(CvarQueryEvent{tick, query.cvar_name, query.cookie, answer});
	}
	const std::optional<tfdemo::CvarQueryStatus> status = response_status_of(answer);
	if (!status) {
		return;
	}
	tfdemo::RespondCvarValueMessage response;
	response.cookie = query.cookie;
	response.name = query.cvar_name;
	response.status = *status;
	if (const auto *value = std::get_if<std::string>(&answer)) {
		response.value = *value;
	}
	queue(response);
}

const Connection::Impl::ClassProps &Connection::Impl::props_of(const tfdemo::ServerClass &server_class) {
	const tfdemo::SendTableRegistry *registry = &processor.state().send_tables();
	const std::vector<std::string> names = subscriptions.props.empty() ? default_entity_props() : subscriptions.props;
	if (registry != props_registry || names != props_names) {
		props_by_class.clear();
		props_registry = registry;
		props_names = names;
	}
	const auto found = props_by_class.find(server_class.id);
	if (found != props_by_class.end()) {
		return found->second;
	}
	ClassProps props;
	for (const std::string &name : names) {
		const std::size_t dot = name.find('.');
		const std::optional<int> index = dot == std::string::npos
			? server_class.find_prop(name)
			: server_class.find_prop(std::string_view(name).substr(0, dot), std::string_view(name).substr(dot + 1));
		if (index) {
			props.props.emplace_back(name, *index);
		}
	}
	props.simulation_time = server_class.find_prop("m_flSimulationTime");
	return props_by_class.emplace(server_class.id, std::move(props)).first->second;
}

void Connection::Impl::report_entity_frame() {
	const tfdemo::ParserState &state = processor.state();
	std::map<int, EntityReport> reports;
	const auto report = [&](const tfdemo::Entity &entity) {
		EntityReport entry;
		entry.index = entity.index;
		entry.present = true;
		entry.class_name = entity.server_class->name;
		entry.serial = entity.serial;
		const ClassProps &props = props_of(*entity.server_class);
		for (const auto &[name, index] : props.props) {
			entry.props.push_back({name, entity.prop(index)});
		}
		if (props.simulation_time && entity.prop(*props.simulation_time).is_int()) {
			entry.simulation_tick =
				simulation_tick(entity.prop(*props.simulation_time).as_int(), state.server_tick(), entity.index);
		}
		reports[entity.index] = std::move(entry);
	};
	const auto report_index = [&](int index) {
		const tfdemo::Entity *entity = state.entity(index);
		if (entity && entity->in_pvs) {
			report(*entity);
		} else {
			reports.emplace(index, EntityReport{index, false, {}, 0, {}, std::nullopt});
		}
	};
	for (const EntitySelector &selector : subscriptions.entities) {
		if (const auto *index = std::get_if<int>(&selector.entity)) {
			report_index(*index);
			continue;
		}
		if (std::holds_alternative<OwnEntity>(selector.entity)) {
			if (own_entity) {
				report_index(*own_entity);
			}
			continue;
		}
		const auto &class_name = std::get<std::string>(selector.entity);
		for (const tfdemo::Entity *entity : state.entities()) {
			if (entity->in_pvs && entity->server_class->name == class_name) {
				report(*entity);
			}
		}
	}
	EntityFrameEvent frame;
	frame.tick = state.server_tick();
	for (auto &[index, entry] : reports) {
		frame.entities.push_back(std::move(entry));
	}
	events.emplace_back(std::move(frame));
}

void Connection::Impl::on_game_event(const tfdemo::ParserState &state, const tfdemo::GameEvent &event) {
	if (!subscriptions.events || (!subscriptions.events->empty() && subscriptions.events->count(event.name()) == 0)) {
		return;
	}
	GameEventReport report;
	report.tick = state.server_tick();
	report.name = event.name();
	for (std::size_t i = 0; i < event.values.size(); ++i) {
		report.values.emplace_back(event.descriptor->keys[i].name, event.values[i]);
	}
	events.emplace_back(std::move(report));
}

void Connection::Impl::on_user_message(const tfdemo::ParserState &state, const tfdemo::UserMessage &message) {
	const tfdemo::ServerTick tick = state.server_tick();
	if (subscriptions.user_messages) {
		events.emplace_back(UserMessageEvent{tick, message});
	}
	if (subscriptions.chat) {
		if (auto line = tfdemo::chat_line(message)) {
			events.emplace_back(ChatEvent{tick, std::move(*line)});
		}
	}
	if (subscriptions.menus && message.name == "ShowMenu") {
		report_menu_part(message, tick);
	}
}

// A user message whose data does not fit its layout is passed over, as
// libtfdemo passes over undecodable user messages: the menu it belongs to
// is dropped, the connection goes on.
void Connection::Impl::report_menu_part(const tfdemo::UserMessage &message, tfdemo::ServerTick tick) {
	MenuPart part;
	try {
		part = read_menu_part(message);
	} catch (const tfdemo::ParseError &) {
		menus.clear();
		return;
	}
	if (std::optional<MenuEvent> menu = menus.add(part, tick)) {
		events.emplace_back(std::move(*menu));
	}
}

// ----------------------------------------------------------------- sending

void Connection::Impl::queue(const tfdemo::ClientMessage &message) {
	tfdemo::BitWriter writer;
	tfdemo::write_client_message(writer, message, tfdemo::kNetworkProtocol);
	channel.queue_reliable(writer);
}

// CBaseClientState::RunFrame: the events the client listens to, all of
// them, once the signon is past New and the event list is known.
void Connection::Impl::send_listen_events() {
	const tfdemo::GameEventList &list = processor.state().game_events();
	if (listening || options.kind != ConnectionKind::Player || signon <= tfdemo::SignonState::New || !list.loaded()) {
		return;
	}
	tfdemo::ListenEventsMessage listen;
	for (const tfdemo::GameEventDescriptor &descriptor : list.descriptors()) {
		const auto id = static_cast<std::size_t>(descriptor.id);
		if (id < listen.event_bits.size() * 32) {
			listen.event_bits[id / 32] |= 1u << (id % 32);
		}
	}
	queue(listen);
	listening = true;
}

tfdemo::UserCommand Connection::Impl::next_user_command() {
	tfdemo::UserCommand command;
	command.command_number = next_command_number++;
	command.tick_count = processor.state().server_tick();
	command.view_angles = controls.view_angles;
	command.buttons = controls.buttons;
	command.impulse = controls.impulse;
	command.weapon_select = controls.weapon_select;
	if (controls.movement) {
		command.forward_move = controls.movement->x;
		command.side_move = controls.movement->y;
		command.up_move = controls.movement->z;
	} else {
		const auto axis = [&](std::uint32_t positive, std::uint32_t negative) {
			return ((controls.buttons & positive) ? kMoveSpeed : 0.0f) -
				((controls.buttons & negative) ? kMoveSpeed : 0.0f);
		};
		command.forward_move = axis(tfdemo::Button::Forward, tfdemo::Button::Back);
		command.side_move = axis(tfdemo::Button::MoveRight, tfdemo::Button::MoveLeft);
	}
	// An impulse and a weapon select happen once.
	controls.impulse = 0;
	controls.weapon_select = 0;
	return command;
}

void Connection::Impl::send_packet() {
	send_listen_events();
	tfdemo::BitWriter unreliable;
	if (phase == Phase::InGame) {
		const float frame_time = std::chrono::duration<float>(packet_interval).count();
		tfdemo::write_client_message(
			unreliable, tfdemo::NetTickMessage{delta_tick, frame_time, 0.0f}, tfdemo::kNetworkProtocol);
		if (options.kind == ConnectionKind::Player) {
			sent_commands.push_back(next_user_command());
			if (sent_commands.size() > kBackupCommands + 1) {
				sent_commands.erase(sent_commands.begin());
			}
			tfdemo::write_client_message(
				unreliable, tfdemo::make_move_message(sent_commands, 1), tfdemo::kNetworkProtocol);
		}
	}
	const std::vector<std::uint8_t> datagram = channel.transmit(unreliable.stream());
	socket.send(datagram);
	++stats.packets_sent;
	stats.bytes_sent += datagram.size();
}

void Connection::Impl::send_command(const std::string &command) {
	if (phase == Phase::Disconnected) {
		fail(ErrorKind::State, "the connection is closed");
	}
	require_text(command, "a command");
	queue(tfdemo::StringCmdMessage{command});
}

void Connection::Impl::set_controls(const Controls &new_controls) {
	if (options.kind != ConnectionKind::Player) {
		fail(ErrorKind::State, "a spectator has no controls");
	}
	if (new_controls.weapon_select < 0 || new_controls.weapon_select >= tfdemo::kMaxEdicts) {
		fail(
			ErrorKind::Argument, "weapon select " + std::to_string(new_controls.weapon_select) + " is no entity index");
	}
	// An impulse and a weapon select wait for the user command that carries
	// them: 0 keeps the pending one, another value replaces it.
	const std::uint8_t pending_impulse = controls.impulse;
	const int pending_weapon_select = controls.weapon_select;
	controls = new_controls;
	if (controls.impulse == 0) {
		controls.impulse = pending_impulse;
	}
	if (controls.weapon_select == 0) {
		controls.weapon_select = pending_weapon_select;
	}
}

void Connection::Impl::set_cvar_answer(const std::string &name, CvarAnswer answer) {
	require_cvar_answer(name, answer);
	cvar_answers[name] = std::move(answer);
}

void Connection::Impl::silence(std::chrono::milliseconds duration) {
	if (phase == Phase::Disconnected) {
		fail(ErrorKind::State, "the connection is closed");
	}
	require_duration(duration, "a silence");
	silent_until = Clock::now() + duration;
	next_packet = silent_until;
}

void Connection::Impl::disconnect(const std::string &reason, DisconnectCause cause) {
	if (phase == Phase::Disconnected) {
		return;
	}
	phase = Phase::Disconnected;
	events.emplace_back(DisconnectedEvent{cause, reason});
	// A silent client sends not even its disconnect: the server times it out.
	if (cause == DisconnectCause::Timeout || Clock::now() < silent_until) {
		return;
	}
	// CNetChan::Shutdown: the reason in one last packet.
	try {
		tfdemo::BitWriter last;
		tfdemo::write_client_message(last, tfdemo::DisconnectMessage{reason}, tfdemo::kNetworkProtocol);
		socket.send(channel.transmit(last.stream()));
	} catch (const std::exception &) {
		// The connection is gone either way; the server times it out.
		return;
	}
}

// -------------------------------------------------------------- Connection

Connection::Connection(ConnectOptions options) : impl_(std::make_unique<Impl>(std::move(options))) {}
Connection::~Connection() = default;
Connection::Connection(Connection &&) noexcept = default;
Connection &Connection::operator=(Connection &&) noexcept = default;

std::vector<Event> Connection::poll(std::chrono::milliseconds timeout) { return impl_->poll(timeout); }
Phase Connection::phase() const noexcept { return impl_->phase; }
ConnectionKind Connection::kind() const noexcept { return impl_->options.kind; }
const tfdemo::ParserState &Connection::state() const noexcept { return impl_->processor.state(); }
const Stats &Connection::stats() const noexcept { return impl_->stats; }
const std::string &Connection::version() const noexcept { return impl_->version; }
Subscriptions &Connection::subscriptions() noexcept { return impl_->subscriptions; }
const Subscriptions &Connection::subscriptions() const noexcept { return impl_->subscriptions; }
void Connection::send_command(const std::string &command) { impl_->send_command(command); }
void Connection::set_controls(const Controls &controls) { impl_->set_controls(controls); }
void Connection::set_cvar_answer(const std::string &name, CvarAnswer answer) {
	impl_->set_cvar_answer(name, std::move(answer));
}
void Connection::silence(std::chrono::milliseconds duration) { impl_->silence(duration); }
void Connection::disconnect(const std::string &reason) { impl_->disconnect(reason, DisconnectCause::Local); }

}  // namespace tfnet
