package Games::TF2::Server;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

# Loads the XS, which has Games::TF2::Server::_Connection too.
use Games::TF2::Demo;

# A connection's handle reads the state as a demo's parser does.
@Games::TF2::Server::_Connection::ISA = ('Games::TF2::Demo::_Parser');

class Games::TF2::Server :abstract :does(Games::TF2::Demo::StateReader) {
	use Readonly;
	use Scalar::Util qw(blessed);

	use Games::TF2::Demo::Error;
	use Games::TF2::Demo::StateReader;
	use Games::TF2::Server::Event::Chat;
	use Games::TF2::Server::Event::Convars;
	use Games::TF2::Server::Event::CvarQuery;
	use Games::TF2::Server::Event::Disconnected;
	use Games::TF2::Server::Event::EntityFrame;
	use Games::TF2::Server::Event::GameEvent;
	use Games::TF2::Server::Event::InGame;
	use Games::TF2::Server::Event::LevelChange;
	use Games::TF2::Server::Event::Menu;
	use Games::TF2::Server::Event::Print;
	use Games::TF2::Server::Event::ServerInfo;
	use Games::TF2::Server::Event::Stats;
	use Games::TF2::Server::Event::UserMessage;
	use Games::TF2::Server::Handler;
	use Games::TF2::Server::Stats;

	# The longest duration tfnet.h takes, 24 hours in milliseconds.
	Readonly my $MAX_MILLISECONDS => 86_400_000;

	# tfnet.h's defaults of the two timeouts, which tfnet_options_set_timeouts
	# sets only together.
	Readonly my $DEFAULT_CONNECT_TIMEOUT => 10_000;
	Readonly my $DEFAULT_SILENCE_TIMEOUT => 30_000;

	# How long run waits in one poll; a poll returns early once events are ready.
	Readonly my $RUN_POLL_MILLISECONDS => 1000;

	# The handler method of each event type (the name of its class).
	Readonly my %METHOD_OF_TYPE => map { $_ => 'on_' . lc(s/(?<=[a-z])(?=[A-Z])/_/gr) } Games::TF2::Server::_Connection->names('event_type');

	Readonly my %IS_SOURCE      => map { $_ => 1 } Games::TF2::Server::_Connection->names('source');
	Readonly my %IS_CVAR_STATUS => map { $_ => 1 } Games::TF2::Server::_Connection->names('cvar_status');

	# The subscriptions that take a value, with the XS method and the check of the value.
	Readonly my %SUBSCRIPTION_WITH_VALUE => (
		entity       => [ subscribe_entity_index => \&_is_count ],
		entity_class => [ subscribe_entity_class => \&_is_text ],
		prop         => [ subscribe_prop         => \&_is_text ],
		event        => [ subscribe_event        => \&_is_text ],
	);

	Readonly my @COMMON_PARAMS => qw(address tables name version password user_info cvar_answers connect_timeout silence_timeout entities temp_entities sounds);

	# A Games::TF2::Server::_Connection: the C API's connection, freed with it.
	field $connection;
	field $address :param :reader = undef;

	# The options of new, until the connect.
	field %options;

	ADJUST :params (
		:$tables          = undef,
		:$name            = undef,
		:$version         = undef,
		:$password        = undef,
		:$user_info       = undef,
		:$cvar_answers    = undef,
		:$connect_timeout = undef,
		:$silence_timeout = undef,
		:$entities        = undef,
		:$temp_entities   = undef,
		:$sounds          = undef,
		)
	{
		$self->_argument_error('new needs an address "host:port"') unless _is_text($address);
		$self->_argument_error('new needs tables, the path of a demo the server recorded') unless _is_text($tables);
		my %strings = ( name => $name, version => $version, password => $password );
		foreach my $param ( sort keys %strings ) {
			$self->_argument_error("$param must be a string") if defined $strings{$param} && ref $strings{$param};
		}
		my %durations = ( connect_timeout => $connect_timeout, silence_timeout => $silence_timeout );
		foreach my $param ( sort keys %durations ) {
			$self->_argument_error("$param must be milliseconds from 1 to $MAX_MILLISECONDS") if defined $durations{$param} && !_is_duration( $durations{$param} );
		}
		$self->_argument_error('user_info must be a hash reference of strings') if defined $user_info && !_is_hash_of_strings($user_info);
		$self->_argument_error('cvar_answers must be a hash reference') if defined $cvar_answers      && ref $cvar_answers ne 'HASH';

		%options = (
			tables => $tables,
			( defined $name         ? ( name         => $name )                                                                               : () ),
			( defined $version      ? ( version      => $version )                                                                            : () ),
			( defined $password     ? ( password     => $password )                                                                           : () ),
			( defined $user_info    ? ( user_info    => { $user_info->%* } )                                                                  : () ),
			( defined $cvar_answers ? ( cvar_answers => { map { $_ => $self->_cvar_answer( $cvar_answers->{$_} ) } keys $cvar_answers->%* } ) : () ),
			(
				defined $connect_timeout || defined $silence_timeout
				? ( connect_timeout => $connect_timeout // $DEFAULT_CONNECT_TIMEOUT, silence_timeout => $silence_timeout // $DEFAULT_SILENCE_TIMEOUT )
				: ()
			),
			( defined $entities      ? ( entities      => $entities      ? 1 : 0 ) : () ),
			( defined $temp_entities ? ( temp_entities => $temp_entities ? 1 : 0 ) : () ),
			( defined $sounds        ? ( sounds        => $sounds        ? 1 : 0 ) : () ),
		);
	}

	# Connects with the options of new and those of the kind; called by the
	# ADJUST of Games::TF2::Server::SourceTV and Games::TF2::Server::Player
	# with the parameters only they know (%unknown: those none knows).
	method _connect ( $is_player, $kind_options, $unknown ) {
		my @unknown = sort keys $unknown->%*;
		$self->_argument_error( 'new does not take ' . join( ', ', @unknown ) . ' (known: ' . join( ', ', @COMMON_PARAMS, sort keys $kind_options->%* ) . ')' ) if @unknown;
		my %defined_kind_options = map { $_ => $kind_options->{$_} } grep { defined $kind_options->{$_} } keys $kind_options->%*;
		$connection = Games::TF2::Server::_Connection->connect( $is_player ? 1 : 0, $address, { %options, %defined_kind_options } );
		%options    = ();
		return;
	}

	method poll ($timeout) {
		$self->_argument_error("poll needs a timeout in milliseconds from 0 to $MAX_MILLISECONDS") unless _is_count($timeout) && $timeout <= $MAX_MILLISECONDS;
		return map { _event_of($_) } $connection->poll($timeout);
	}

	method run ($handler) {
		$self->_argument_error('the handler must be an object that does Games::TF2::Server::Handler') unless blessed($handler) && $handler->DOES('Games::TF2::Server::Handler');
		while (1) {
			foreach my $fields ( $connection->poll($RUN_POLL_MILLISECONDS) ) {
				my $method = $METHOD_OF_TYPE{ $fields->{type} };
				$handler->$method( _event_of($fields) ) if defined $method && $handler->can($method);
				return $self if $fields->{type} eq 'Disconnected';
			}
		}
	}

	method phase () {
		return $connection->phase;
	}

	method version () {
		return $connection->version;
	}

	method stats () {
		return Games::TF2::Server::Stats->new( $connection->stats->%* );
	}

	method send_command ($command) {
		$self->_argument_error('send_command needs a command') unless _is_text($command);
		$connection->send_command($command);
		return $self;
	}

	method set_cvar_answer ( $name, $answer ) {
		$self->_argument_error('set_cvar_answer needs a cvar name') unless _is_text($name);
		$connection->set_cvar_answer( $name, $self->_cvar_answer($answer)->@* );
		return $self;
	}

	method silence ($milliseconds) {
		$self->_argument_error("silence needs milliseconds from 1 to $MAX_MILLISECONDS") unless _is_duration($milliseconds);
		$connection->silence($milliseconds);
		return $self;
	}

	method disconnect ( $reason = '' ) {
		$self->_argument_error('the reason must be a string') if !defined $reason || ref $reason;
		$connection->disconnect($reason);
		return $self;
	}

	method subscribe (@what) {
		$self->_subscriptions( 1, @what );
		return $self;
	}

	method unsubscribe (@what) {
		$self->_subscriptions( 0, @what );
		return $self;
	}

	method simulation_tick :common ( $value, $tick, $entity_index ) {
		my %numbers = ( value => $value, tick => $tick, entity_index => $entity_index );
		foreach my $name ( sort keys %numbers ) {
			my $number = $numbers{$name};
			next if defined $number && !ref $number && $number =~ /\A-?[0-9]+\z/;
			Games::TF2::Demo::Error::Argument->throw( message => "Games::TF2::Server: simulation_tick needs an integer $name" );
		}
		return Games::TF2::Server::_Connection->simulation_tick( $value, $tick, $entity_index );
	}

	# A player's own entity; a SourceTV spectator has none.
	method _subscribe_self ($on) {
		Games::TF2::Demo::Error::State->throw( message => 'Games::TF2::Server: a SourceTV spectator has no entity of its own' );
	}

	method _connection () { return $connection }

	method _state_handle () { return $connection }

	method _error_prefix () { return 'Games::TF2::Server' }

	method _argument_error ($message) {
		Games::TF2::Demo::Error::Argument->throw( message => "Games::TF2::Server: $message" );
	}

	method _subscriptions ( $on, @what ) {
		my $verb = $on ? 'subscribe' : 'unsubscribe';
		$self->_argument_error("$verb needs what to $verb to") unless @what;
		while (@what) {
			my $word = shift @what;
			$self->_argument_error("$verb takes names of subscriptions, not references or undef") unless _is_text($word);
			if ( my $subscription = $SUBSCRIPTION_WITH_VALUE{$word} ) {
				my ( $xs_method, $is_valid ) = $subscription->@*;
				my $value = shift @what;
				$self->_argument_error( "$verb( $word => ... ) needs a " . ( $word eq 'entity' ? 'non-negative integer' : 'name' ) ) unless $is_valid->($value);
				$connection->$xs_method( $value, $on );
				next;
			}
			if ( $word eq 'stats' ) {
				$on ? $self->_subscribe_stats( shift @what ) : $connection->subscribe_stats(0);
				next;
			}
			if ( $word eq 'events' ) {
				$connection->subscribe_events($on);
				next;
			}
			if ( $word eq 'self' ) {
				$self->_subscribe_self($on);
				next;
			}
			$self->_argument_error("no subscription $word") unless $IS_SOURCE{$word};
			$connection->subscribe_source( $word, $on );
		}
		return;
	}

	method _subscribe_stats ($milliseconds) {
		$self->_argument_error("subscribe( stats => ... ) needs milliseconds from 1 to $MAX_MILLISECONDS") unless _is_duration($milliseconds);
		$connection->subscribe_stats($milliseconds);
		return;
	}

	# A cvar answer as [ status, value ]: a string is a value, an array
	# reference a status and, for the status 'value', the value.
	method _cvar_answer ($answer) {
		return [ value => $answer ] if defined $answer && !ref $answer;
		$self->_argument_error('a cvar answer is a value or [ status, value ]') unless ref $answer eq 'ARRAY' && $answer->@* >= 1 && $answer->@* <= 2;
		my ( $status, $value ) = $answer->@*;
		$self->_argument_error( 'no cvar status ' . ( $status // 'undef' ) . ' (known: ' . join( ', ', sort keys %IS_CVAR_STATUS ) . ')' )
			unless defined $status && !ref $status && $IS_CVAR_STATUS{$status};
		$self->_argument_error('a cvar answer [ value => ... ] needs the value') if $status eq 'value' && ( !defined $value || ref $value );
		return [ $status, $status eq 'value' ? $value : undef ];
	}

	# A connection belongs to the thread that made it.
	sub CLONE_SKIP { return 1 }

	sub _event_of ($fields) {
		my %fields = $fields->%*;
		my $type   = delete $fields{type};
		Games::TF2::Demo::Error::Internal->throw( message => "Games::TF2::Server: an event of an unknown type $type" ) unless $METHOD_OF_TYPE{$type};
		return "Games::TF2::Server::Event::$type"->new(%fields);
	}

	sub _is_text ($value) {
		return defined $value && !ref $value && length $value;
	}

	sub _is_count ($value) {
		return defined $value && !ref $value && $value =~ /\A[0-9]+\z/;
	}

	sub _is_duration ($value) {
		return _is_count($value) && $value >= 1 && $value <= $MAX_MILLISECONDS;
	}

	sub _is_hash_of_strings ($hash) {
		return ref $hash eq 'HASH' && !grep { !defined || ref } values $hash->%*;
	}
}

1;

__END__

=head1 NAME

Games::TF2::Server - Follow a Team Fortress 2 server live

=head1 SYNOPSIS

	use v5.26;
	use Object::Pad;
	use Games::TF2::Server::SourceTV;

	class My::Health :does(Games::TF2::Server::Handler) {
		method on_entity_frame ($frame) {
			say $frame->tick, ': ', join ' ', map { $_->index . '=' . $_->props->{m_iHealth} } grep { $_->present } $frame->entities;
		}
		method on_chat ($chat) {
			say $chat->from, ': ', $chat->text;
		}
	}

	my $server = Games::TF2::Server::SourceTV->new(
		address => '192.168.1.10:27020',    # tv_port
		tables  => 'server.dem',            # a demo the server recorded
	);
	$server->subscribe( entity_class => 'CTFPlayer', prop => 'm_iHealth', 'chat' );
	$server->run( My::Health->new );      # until disconnected

	# Or poll yourself:
	while ( $server->phase ne 'disconnected' ) {
		foreach my $event ( $server->poll(100) ) {
			say ref $event, ' at tick ', $event->tick;
		}
	}

=head1 DESCRIPTION

Games::TF2::Server connects to a running Team Fortress 2 server and
follows the game as it happens, with libtfnet, the live connections of
libtfdemo (its C API C<tfnet.h>). It builds the same state a demo does,
so the state readers of L<Games::TF2::Demo> work on it too, and stays
connected through level changes.

It is the base of the two kinds of connection, which are made with their
own classes:

=over

=item L<Games::TF2::Server::SourceTV>

A spectator on the server's SourceTV port (C<tv_port>). Any server with
SourceTV, also one on the internet.

=item L<Games::TF2::Server::Player>

A player on the game port of a server on C<sv_lan 1>: it takes a slot,
can move, look, shoot and answer the server's cvar queries. Only private
addresses are allowed (the LAN guard).

=back

A connection reports nothing unless subscribed to
(L</subscribe>); the state is kept either way. Nothing happens between
calls: the connection receives, answers the server and sends only while
L</poll> or L</run> runs, so poll often (the server drops a client that
stays silent).

=head1 CONSTRUCTOR

Both classes take these named arguments and connect at once, waiting for
the handshake. A failure throws L<Games::TF2::Demo::Error>:
C<Rejected> with the server's reason, C<Timeout> without an answer,
C<Network> when the address does not resolve, C<Argument> for options
that cannot work.

=over

=item address

Required: C<host:port>. A host name's IPv4 addresses are tried first. A
server ignores packets from 127.0.0.1: use the machine's own address.

=item tables

Required: the path of a demo of the same server build (one it recorded
with C<tv_record>), for the server's send tables.

=item name

The client's name.

=item version

The game version to connect with; asked of the server when not given.

=item password

The server's password: C<sv_password> for a player, C<tv_password> for
SourceTV.

=item user_info

A hash reference of client cvars sent to the server at every signon
(C<cl_updaterate>, C<cl_interp>, ...); C<cl_cmdrate> sets how often
packets go out. A cvar query without an answer of its own is answered
with its value.

=item cvar_answers

A hash reference of how the server's cvar queries are answered, see
L</CVAR ANSWERS>.

=item connect_timeout, silence_timeout

How long the handshake may take and how long the server may stay silent,
in milliseconds (defaults 10000 and 30000), each from 1 to 86400000.
During a signon the server may stay silent for 300 seconds at least.

=item entities, temp_entities, sounds

What the state decodes, true or false; the defaults of the C API.

=back

=head1 METHODS

=head2 poll

	my @events = $server->poll($milliseconds);

Waits up to C<$milliseconds> (0 to 86400000) for the server, handles
what it sends, sends what is due and returns the events since the last
poll, as objects of the classes of L</EVENTS>. It returns early once
events are ready. After the C<Disconnected> event, a poll throws
C<State>.

=head2 run

	$server->run($handler);

Polls until the connection ends and hands every event to the method of
the handler, an object that does L<Games::TF2::Server::Handler>, that
gets it; returns the server after the C<Disconnected> event. A handler
ends it with L</disconnect>. When a handler's method throws, the rest of
that poll's events are dropped and C<run> throws the exception as it
was.

=head2 address

The address the connection was made to.

=head2 phase

C<signon> (connected, receiving the server's state), C<in_game> (the
signon is complete, frames arrive) or C<disconnected> (for good).

=head2 version

The game version connected with.

=head2 stats

The statistics now, a L<Games::TF2::Server::Stats>.

=head2 send_command

	$server->send_command('say hi');

Runs a console command on the server as this client's, sent reliably
with the next packet. Returns the server.

=head2 set_cvar_answer

	$server->set_cvar_answer( sv_cheats => '0' );

How the server's queries of a cvar are answered from now on, as in
L</CVAR ANSWERS>. Returns the server.

=head2 silence

	$server->silence(5000);

Sends nothing at all for that many milliseconds (1 to 86400000): no
packet, neither ticks nor user commands nor a disconnect's last packet;
then carries on with what was queued. Polling goes on receiving, and
the server's silence counts only from the end of it. Another call starts
the silence again. Returns the server.

=head2 disconnect

	$server->disconnect('done');

Ends the connection with a reason the server gets; the next poll
reports it (C<Disconnected> with the cause C<local>). Returns the
server.

=head2 subscribe, unsubscribe

	$server->subscribe( entity_class => 'CTFPlayer', prop => 'm_iHealth', prop => 'm_vecOrigin' );
	$server->subscribe( 'chat', 'menus', event => 'player_death', stats => 5000 );
	$server->unsubscribe( 'chat', 'stats' );

What the connection reports. Each takes a list of subscriptions; those
with a value are followed by it. Both return the server.

	Subscription           Reports
	---------------------  -------------------------------------------------
	entity => $index       the entity at the index in every EntityFrame
	entity_class => $name  every entity of the class in every EntityFrame
	self                   a player's own entity in every EntityFrame
	prop => $name          the property ("name" or "table.name") of those
	                       entities; m_vecOrigin, m_angRotation and
	                       m_flSimulationTime while none is subscribed
	events                 every GameEvent
	event => $name         the GameEvents of the name
	user_messages          UserMessage
	chat                   Chat
	menus                  Menu
	convars                Convars
	prints                 Print
	cvar_queries           CvarQuery
	stats => $ms           Stats every $ms milliseconds (unsubscribe: stats)

A name subscribed while all events are changes nothing; unsubscribing
one name then throws C<Argument>: unsubscribe C<events> and subscribe
the wanted names. C<self> throws C<State> on a SourceTV connection.

=head2 simulation_tick

	my $tick = Games::TF2::Server->simulation_tick( $value, $server_tick, $entity_index );

The server tick of a property encoded against the tick count
(C<m_flSimulationTime>, C<m_flAnimTime>) at a server tick for an entity,
as the client decodes it. A class method.

=head2 entity, game_state, players, player_by_entity, player_by_user_id, string_tables, string_table, server_info

The state the server's messages built, as it is after the last poll:
see L<Games::TF2::Demo::StateReader>.

=head1 EVENTS

Each event is an object of a class that does
L<Games::TF2::Server::Event> (its C<tick>) and is a copy:

	Class                                     Handler method    Subscription
	----------------------------------------  ----------------  --------------
	Games::TF2::Server::Event::ServerInfo     on_server_info    always
	Games::TF2::Server::Event::InGame         on_in_game        always
	Games::TF2::Server::Event::LevelChange    on_level_change   always
	Games::TF2::Server::Event::Disconnected   on_disconnected   always
	Games::TF2::Server::Event::EntityFrame    on_entity_frame   entities
	Games::TF2::Server::Event::GameEvent      on_game_event     events, event
	Games::TF2::Server::Event::UserMessage    on_user_message   user_messages
	Games::TF2::Server::Event::Chat           on_chat           chat
	Games::TF2::Server::Event::Menu           on_menu           menus
	Games::TF2::Server::Event::Convars        on_convars        convars
	Games::TF2::Server::Event::Print          on_print          prints
	Games::TF2::Server::Event::Stats          on_stats          stats
	Games::TF2::Server::Event::CvarQuery      on_cvar_query     cvar_queries

=head1 CVAR ANSWERS

The server asks a client for the values of cvars. An answer is either a
value, or an array reference of a status and, for the status C<value>,
the value:

	cvar_answers => {
		sv_cheats       => '0',                  # the value 0
		mat_dxlevel     => [ value => '95' ],    # the same, long
		cl_fake         => ['not_found'],        # no cvar of that name
		some_command    => ['not_valid'],        # a command, no cvar
		rcon_password   => ['protected'],        # may not be queried
		slow_answer     => ['unanswered'],       # no answer at all
	}

A cvar with neither an answer nor C<user_info> is answered C<not_found>.

=head1 NUMBERS AND STRINGS

Values are as in L<Games::TF2::Demo>: strings the server sends are
character strings decoded from UTF-8, properties as in
L<Games::TF2::Demo/PROPERTIES>. Strings sent to the server (names,
commands, passwords) are encoded as UTF-8.

=head1 THREADS

A connection belongs to the thread that made it; a new thread does not
get a copy.

=head1 SEE ALSO

L<Games::TF2::Demo>, L<Games::TF2::Server::SourceTV>,
L<Games::TF2::Server::Player>, and libtfnet's C API in
L<tf-demo-parser-cpp|https://github.com/davenonymous/tf-demo-parser-cpp/blob/main/docs/c-api/network.md>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
