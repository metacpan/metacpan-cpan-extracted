// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
//
// A live connection to a Team Fortress 2 server, as a SourceTV spectator or
// as a player: the handshake, the signon, the level changes and what the
// server sends, kept in a tfdemo::ParserState as a demo's would be. The
// caller drives it with poll(), which receives, answers and sends, and
// returns what happened as events, for the sources the caller subscribed to.
#pragma once

#include <chrono>
#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <variant>
#include <vector>

#include "tfdemo/client_messages.hpp"
#include "tfdemo/gameevent.hpp"
#include "tfdemo/parser.hpp"
#include "tfdemo/usermessage.hpp"
#include "tfnet/error.hpp"

namespace tfnet {

enum class ConnectionKind : std::uint8_t {
	// A SourceTV spectator on SourceTV's port (tv_port).
	Spectator,
	// A player on the game port. Its connect carries a made-up Steam ticket,
	// which only a server that does not check tickets accepts (sv_lan 1). A
	// player only connects to a private address whose challenge says the
	// server is not secure (the LAN guard; see Connection).
	Player,
};

const char *to_string(ConnectionKind kind) noexcept;

// The steps of a connection.
enum class Phase : std::uint8_t {
	Signon,  // connected, receiving the server's state
	InGame,  // the signon is complete; frames arrive
	// For good: send_command() fails, and so does poll() once it returned
	// the DisconnectedEvent; the other calls still answer.
	Disconnected,
};

const char *to_string(Phase phase) noexcept;

// How a cvar query is answered when not with a value (the engine's
// EQueryCvarValueStatus), or that it is not answered at all.
enum class CvarStatus : std::uint8_t {
	NotFound,  // no cvar of that name
	NotValid,  // a console command of that name, no cvar
	Protected,  // a cvar the server may not query (FCVAR_SERVER_CAN_NOT_QUERY)
	Unanswered,  // no answer at all, as from a client that does not reply
};

// "not_found", "not_valid", "protected", "unanswered".
const char *to_string(CvarStatus status) noexcept;

// The answer to a server's query of a cvar: its value, or a status.
using CvarAnswer = std::variant<std::string, CvarStatus>;

// The longest timeout and statistics interval a connection takes.
inline constexpr std::chrono::milliseconds kMaxDuration = std::chrono::hours(24);
// How long the server may stay silent during a signon at least
// (SIGNON_TIME_OUT): the signon data and a level change take their time.
inline constexpr std::chrono::milliseconds kSignonTimeout = std::chrono::seconds(300);

struct ConnectOptions {
	ConnectionKind kind = ConnectionKind::Spectator;
	// The server, as "host:port" ("[v6 address]:port" for IPv6). A host
	// name's IPv4 addresses are tried first, since servers listen on IPv4
	// only. A server ignores packets from 127.0.0.1: use the machine's own
	// address.
	std::string address;
	std::string name = "tfnet";
	// The server's password (sv_password; tv_password for SourceTV), sent in
	// the connect; "" for none.
	std::string password;
	// The game version to connect with; asked of the server (A2S_INFO) when
	// not given. The server refuses another version.
	std::optional<std::string> version;
	// The server's send tables, from a demo of the same server build
	// (read_send_tables); required. A client sends their CRC, and a server
	// whose tables differ disconnects it: neither SourceTV nor a game server
	// sends tables a client can use (a game server's sv_sendtables tables are
	// cut short: _ST_m_ConditionData outgrows the engine's buffer).
	std::shared_ptr<const tfdemo::SendTableRegistry> send_tables;
	// Player only: the SteamID the server sees.
	std::uint64_t steam_id = 76561197960265729ull;
	// The client cvars (FCVAR_USERINFO) the connection sends at every signon;
	// cl_cmdrate also sets how often packets go out. Defaults: rate 1048576,
	// cl_updaterate 66, cl_cmdrate 66, cl_interp_ratio 2, cl_interp 0.
	std::map<std::string, std::string> user_info;
	// The answers to the server's cvar queries, by cvar name. A cvar without
	// an answer here is answered with its user_info value, and one that is
	// neither with CvarStatus::NotFound. Connection::set_cvar_answer changes
	// them while connected.
	std::map<std::string, CvarAnswer> cvar_answers;
	// What the state decodes (tfdemo::ParseOptions).
	tfdemo::ParseOptions parse_options;
	// How long the handshake may take, and how long the server may stay
	// silent before the connection counts as timed out; during a signon (also
	// after a level change) at least kSignonTimeout, as the engine's client
	// waits. Both above 0 and at most kMaxDuration.
	std::chrono::milliseconds connect_timeout{10000};
	std::chrono::milliseconds timeout{30000};
};

// The send tables of a demo: those of its DataTables frame, for a
// connection to the server that recorded it (ConnectOptions::send_tables).
// A tfdemo::ParseError for a demo without them.
std::shared_ptr<const tfdemo::SendTableRegistry> read_send_tables(const std::string &demo_path);

// ------------------------------------------------------------ subscriptions

// The selector of a player's own entity (EntitySelector::self).
struct OwnEntity {
	bool operator==(const OwnEntity &) const { return true; }
	bool operator<(const OwnEntity &) const { return false; }
};

// An entity to report in every frame: by index, every entity of a class, or
// a player's own entity.
struct EntitySelector {
	std::variant<int, std::string, OwnEntity> entity;

	static EntitySelector index(int entity_index) { return EntitySelector{entity_index}; }
	static EntitySelector of_class(std::string class_name) { return EntitySelector{std::move(class_name)}; }
	// The player's own entity: its player slot + 1, as the server info of
	// every signon tells it, so that it follows the slot across level
	// changes. Reported like an entity selected by index. Players only:
	// poll() refuses it for a spectator with an Error of kind State.
	static EntitySelector self() { return EntitySelector{OwnEntity{}}; }
	bool operator==(const EntitySelector &other) const { return entity == other.entity; }
	bool operator<(const EntitySelector &other) const { return entity < other.entity; }
};

// The properties reported of each selected entity when none are named.
std::vector<std::string> default_entity_props();

// What poll() reports. Nothing is reported unless subscribed to; the state
// (Connection::state) is kept either way.
struct Subscriptions {
	// EntityFrameEvent: these entities in every frame.
	std::set<EntitySelector> entities;
	// Their properties, by name ("m_vecOrigin") or table and name
	// ("DT_BaseEntity.m_vecOrigin"); default_entity_props() when empty.
	std::vector<std::string> props;
	// GameEventReport: the events of these names; all of them when the set
	// is empty. No events without subscribing. subscribe_event() and
	// subscribe_all_events() change it.
	std::optional<std::set<std::string>> events;
	bool user_messages = false;  // UserMessageEvent: every user message, decoded where known
	bool chat = false;  // ChatEvent: the chat lines (SayText2, TextMsg to the chat)
	bool menus = false;  // MenuEvent: menus (ShowMenu) once complete
	bool convars = false;  // ConVarsEvent: cvars the server sets (net_SetConVar)
	bool prints = false;  // PrintEvent: console text of the server (svc_Print)
	bool cvar_queries = false;  // CvarQueryEvent: the server's cvar queries and their answers
	// StatsEvent: the statistics this often, above 0 and at most
	// kMaxDuration (poll() refuses another interval).
	std::optional<std::chrono::milliseconds> stats_interval;

	// Every game event, or none.
	void subscribe_all_events(bool on);
	// The game events of a name, besides those subscribed to. Subscribing
	// one while subscribed to all changes nothing; unsubscribing one then is
	// an Error of kind Argument, since "all but these" cannot be told: end
	// all of them and subscribe the wanted ones.
	void subscribe_event(const std::string &name, bool on);
	// StatsEvent every `interval`; std::nullopt ends them. An Error of kind
	// Argument for an interval of 0 or less or above kMaxDuration.
	void subscribe_stats(std::optional<std::chrono::milliseconds> interval);
};

// ------------------------------------------------------------------- events

// The server's info at the start of every signon, with the map.
struct ServerInfoEvent {
	tfdemo::ServerInfoMessage info;
};

// The signon is complete: frames of the game arrive from now on.
struct InGameEvent {
	tfdemo::ServerTick tick = 0;
};

// The server changes the level; the signon runs again on the same
// connection and the state starts over with the new map.
struct LevelChangeEvent {};

enum class DisconnectCause : std::uint8_t {
	Server,  // the server disconnected the client (with its reason)
	Timeout,  // the server stayed silent longer than ConnectOptions::timeout (kSignonTimeout at least during a signon)
	Error,  // the server sent what cannot be read
	Local,  // Connection::disconnect
};

const char *to_string(DisconnectCause cause) noexcept;

struct DisconnectedEvent {
	DisconnectCause cause = DisconnectCause::Server;
	std::string reason;
};

// A property of a reported entity.
struct PropReport {
	std::string name;  // as subscribed
	tfdemo::PropValue value;
};

// One selected entity in a frame.
struct EntityReport {
	int index = 0;
	// False for an entity selected by index that does not exist or is out
	// of the PVS (culled); its class and properties are then empty.
	bool present = false;
	std::string class_name;
	int serial = 0;
	std::vector<PropReport> props;  // the subscribed ones the class has, in subscription order
	// The server tick of its simulation time, when the class has
	// m_flSimulationTime (RecvProxy_SimulationTime).
	std::optional<tfdemo::ServerTick> simulation_tick;
};

// The selected entities after a frame (an SVC_PacketEntities) was applied.
struct EntityFrameEvent {
	tfdemo::ServerTick tick = 0;
	std::vector<EntityReport> entities;  // by index
};

// A game event, its values by key in the order the event list declares them.
struct GameEventReport {
	tfdemo::ServerTick tick = 0;
	std::string name;
	std::vector<std::pair<std::string, tfdemo::GameEventValue>> values;
};

struct UserMessageEvent {
	tfdemo::ServerTick tick = 0;
	tfdemo::UserMessage message;
};

struct ChatEvent {
	tfdemo::ServerTick tick = 0;
	tfdemo::ChatLine line;
};

// An item of a menu: a line of its text that starts with a key, as
// SourceMod's radio menus write them ("->1. text" for an item that can be
// chosen, "1. text" for one that cannot).
struct MenuItem {
	int key = 0;  // 1 to 9, 0 for the tenth
	std::string text;  // after the key's "N. "
	bool selectable = false;  // its key is in the menu's keys
};

// A menu (ShowMenu): its text joined from its parts, the keys that choose
// an item (bit 0 for key 1 up to bit 9 for key 0), how long it shows, and
// the items read from its text in the order of their lines.
struct MenuEvent {
	tfdemo::ServerTick tick = 0;
	std::string text;
	std::uint16_t keys = 0;
	int display_seconds = 0;  // -1 until it is chosen or replaced
	std::vector<MenuItem> items;
};

struct ConVarsEvent {
	tfdemo::ServerTick tick = 0;
	std::vector<tfdemo::SetConVarMessage::ConVar> convars;
};

struct PrintEvent {
	tfdemo::ServerTick tick = 0;
	std::string text;
};

// Counts since the connection was opened.
struct Stats {
	std::uint64_t packets_received = 0;
	std::uint64_t bytes_received = 0;
	std::uint64_t packets_sent = 0;
	std::uint64_t bytes_sent = 0;
	std::uint64_t packets_lost = 0;  // never arrived (gaps in the server's sequence)
	std::uint64_t packets_dropped = 0;  // arrived and refused (stale, corrupted, not of this connection)
	std::uint64_t reliable_transfers = 0;  // reliable message blocks received
	std::uint64_t entity_frames = 0;
	std::uint64_t level_changes = 0;
	std::chrono::milliseconds connected_for{0};
};

struct StatsEvent {
	Stats stats;
};

// The server queried a cvar (SVC_GetCvarValue), and how the connection
// answered it (CvarStatus::Unanswered: it did not).
struct CvarQueryEvent {
	tfdemo::ServerTick tick = 0;
	std::string name;
	std::int32_t cookie = 0;  // the query's, sent back with the answer
	CvarAnswer answer;
};

using Event = std::variant<ServerInfoEvent, InGameEvent, LevelChangeEvent, DisconnectedEvent, EntityFrameEvent,
	GameEventReport, UserMessageEvent, ChatEvent, MenuEvent, ConVarsEvent, PrintEvent, StatsEvent, CvarQueryEvent>;

// What a player does: the buttons it holds, where it looks and how it
// moves. Movement follows the movement buttons unless set.
struct Controls {
	std::uint32_t buttons = 0;  // tfdemo::Button bits
	tfdemo::Vector view_angles;
	// Forward, side and up movement; derived from Forward, Back, MoveLeft
	// and MoveRight (450 units) when not set.
	std::optional<tfdemo::Vector> movement;
	// An impulse, sent once: it stays pending until a user command carried
	// it, and a later set_controls() with 0 keeps it (another value replaces
	// it). 0 for none.
	std::uint8_t impulse = 0;
	// The entity index of a weapon to switch to, sent once and kept pending
	// as the impulse is. 0 for none.
	int weapon_select = 0;
};

// ------------------------------------------------------------- connection

class Connection {
public:
	// Connects: asks the version when not given, gets a challenge and sends
	// the connect, each sent again until it is answered, for at most
	// connect_timeout. An Error of kind Rejected with the server's reason,
	// Timeout without an answer, Network when the address does not resolve,
	// Argument for options that cannot work (no send tables, user info that
	// does not fit net_SetConVar, a timeout of 0 or less or above
	// kMaxDuration, a spectator on a game port or a player on SourceTV's).
	//
	// The LAN guard, always on: a player connects only to a private address
	// (IPv4 loopback, 10/8, 172.16/12, 192.168/16, 169.254/16 and
	// 100.64/10; IPv6 ::1, fc00::/7 and fe80::/10), chosen among the
	// addresses the name resolves to before anything is sent, and only when
	// the server's challenge says it is not secure (not VAC secured),
	// checked before the connect is sent; a challenge that does not tell
	// counts as secure. A server on sv_lan 1 always says it is not secure;
	// one on sv_lan 0 says so with -insecure or before its Steam logon, and
	// then gets the connect and refuses the made-up ticket. Otherwise an
	// Error of kind Rejected that names the failed condition.
	explicit Connection(ConnectOptions options);
	~Connection();
	Connection(Connection &&) noexcept;
	Connection &operator=(Connection &&) noexcept;
	Connection(const Connection &) = delete;
	Connection &operator=(const Connection &) = delete;

	// Waits up to `timeout` for the server, handles every datagram waiting
	// (also with a timeout of 0), answers the server, sends the packets that
	// are due (cl_cmdrate) and returns the events of the subscribed sources
	// and of the connection's phases. Returns early when events are ready.
	// While connected it does not throw: a failure ends the connection with a
	// DisconnectedEvent. Once that was returned, an Error of kind State. An
	// Error of kind Argument, before anything is done, for a stats_interval
	// set outside what subscribe_stats() takes; State for
	// EntitySelector::self() subscribed on a spectator.
	std::vector<Event> poll(std::chrono::milliseconds timeout);

	Phase phase() const noexcept;
	ConnectionKind kind() const noexcept;
	// The state the server's messages built, as a demo parser keeps it:
	// valid until the next poll().
	const tfdemo::ParserState &state() const noexcept;
	const Stats &stats() const noexcept;
	// The game version the connection connected with.
	const std::string &version() const noexcept;

	Subscriptions &subscriptions() noexcept;
	const Subscriptions &subscriptions() const noexcept;

	// A console command run on the server as this client's (net_StringCmd),
	// such as "say hello" or "status"; sent reliably with the next packet.
	// An Error of kind Argument for a command with a NUL.
	void send_command(const std::string &command);
	// Player only (an Error of kind State for a spectator): what the player
	// does from the next user command on. An impulse or a weapon select
	// still pending is kept when `controls` has none (Controls::impulse,
	// Controls::weapon_select). An Error of
	// kind Argument for a weapon select that is no entity index.
	void set_controls(const Controls &controls);
	// The answer to the server's queries of a cvar from now on, in place of
	// the one ConnectOptions::cvar_answers gave. An Error of kind Argument
	// for a name or value with a NUL.
	void set_cvar_answer(const std::string &name, CvarAnswer answer);
	// Sends nothing at all for `duration` from now (no packet, so neither
	// NET_Tick nor user commands nor the last packet of a disconnect), then
	// carries on as before with what was queued meanwhile. poll() goes on
	// receiving, and the server's silence counts only from the end of it.
	// Another call starts the silence again for its own duration. An Error
	// of kind Argument for a duration of 0 or less or above kMaxDuration,
	// State once disconnected.
	void silence(std::chrono::milliseconds duration);
	// Ends the connection, telling the server; a DisconnectedEvent of cause
	// Local comes with the next poll().
	void disconnect(const std::string &reason = "Disconnect by user.");

private:
	struct Impl;
	std::unique_ptr<Impl> impl_;
};

// The server tick of a property encoded against the tick count
// (m_flSimulationTime, m_flAnimTime) at server tick `tick`, for the entity
// at `entity_index`, as RecvProxy_SimulationTime decodes it.
tfdemo::ServerTick simulation_tick(std::int64_t value, tfdemo::ServerTick tick, int entity_index) noexcept;

}  // namespace tfnet
