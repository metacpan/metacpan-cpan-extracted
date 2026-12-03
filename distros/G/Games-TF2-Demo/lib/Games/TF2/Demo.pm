package Games::TF2::Demo;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;
use XSLoader;

XSLoader::load( __PACKAGE__, $VERSION );

class Games::TF2::Demo :does(Games::TF2::Demo::StateReader) {
	use Readonly;
	use Scalar::Util qw(blessed weaken);

	use Games::TF2::Demo::Chat;
	use Games::TF2::Demo::StateReader;
	use Games::TF2::Demo::Diagnostics;
	use Games::TF2::Demo::Error;
	use Games::TF2::Demo::Handler;
	use Games::TF2::Demo::Header;
	use Games::TF2::Demo::Item::ConsoleCommand;
	use Games::TF2::Demo::Item::EntityChange;
	use Games::TF2::Demo::Item::GameEvent;
	use Games::TF2::Demo::Item::Message;
	use Games::TF2::Demo::Item::Sound;
	use Games::TF2::Demo::Item::StringTableChange;
	use Games::TF2::Demo::Item::TempEntity;
	use Games::TF2::Demo::Item::Tick;
	use Games::TF2::Demo::Item::UserMessage;
	use Games::TF2::Demo::Iterator;
	use Games::TF2::Demo::Summary;
	use Games::TF2::Demo::Vector;

	# The decoding options of tfdemo_options, in the order the XS takes them.
	Readonly my @OPTIONS   => qw(entities temp_entities sounds summary);
	Readonly my %IS_OPTION => map { $_ => 1 } @OPTIONS;

	# The handler methods by their bit in the XS's wiring mask, and the kinds
	# of items (the names of their classes) by the method that gets them.
	Readonly my @CALLBACK_METHODS => Games::TF2::Demo::_Parser->callback_methods;
	Readonly my %BIT_OF_METHOD    => map { $CALLBACK_METHODS[$_] => 1 << $_ } 0 .. $#CALLBACK_METHODS;
	Readonly my $ALL_CALLBACKS    => ( 1 << @CALLBACK_METHODS ) - 1;
	Readonly my %METHOD_OF_KIND => (
		Tick              => 'on_tick',
		GameEvent         => 'on_game_event',
		UserMessage       => 'on_user_message',
		EntityChange      => 'on_entity',
		TempEntity        => 'on_temp_entity',
		StringTableChange => 'on_string_table_changed',
		ConsoleCommand    => 'on_console_command',
		Sound             => 'on_sound',
		Message           => 'on_message',
	);

	# A Games::TF2::Demo::_Parser: the C API's parser, freed with it.
	field $parser;
	field $header :reader;
	field $has_summary;

	# The iterator of items, weak: it is active until it is exhausted or gone.
	field $iterator;

	ADJUST :params ( :$file = undef, :$data = undef, %options ) {
		my @unknown = grep { !$IS_OPTION{$_} } sort keys %options;
		_argument_error( 'new does not take ' . join( ', ', @unknown ) . ' (known: file, data, ' . join( ', ', @OPTIONS ) . ')' ) if @unknown;
		_argument_error('new needs file or data, not both') if defined $file && defined $data;
		_argument_error('new needs file or data') if !defined $file          && !defined $data;

		my $defaults = Games::TF2::Demo::_Parser->default_options;
		my %switches = map { $_ => ( ( $options{$_} // $defaults->{$_} ) ? 1 : 0 ) } @OPTIONS;
		$has_summary = $switches{summary};
		$parser
			= defined $file
			? Games::TF2::Demo::_Parser->open_file( _path($file), @switches{@OPTIONS} )
			: Games::TF2::Demo::_Parser->open_memory( _bytes($data), @switches{@OPTIONS} );
		$header = Games::TF2::Demo::Header->new( $parser->header->%* );
	}

	method step ($handler) {
		$self->_no_active_iterator('step');
		return $parser->step( _handler($handler), $ALL_CALLBACKS ) ? 1 : 0;
	}

	method run ($handler) {
		$self->_no_active_iterator('run');
		$parser->run( _handler($handler), $ALL_CALLBACKS );
		return $self;
	}

	method items (%options) {
		$self->_no_active_iterator('items');
		my $items = Games::TF2::Demo::Iterator->new( demo => $self, mask => _mask_of_kinds(%options) );
		$iterator = $items;
		weaken($iterator);
		return $items;
	}

	method each_item ( $code, %options ) {
		_argument_error('each_item needs a code reference') unless ref $code eq 'CODE';
		my $items = $self->items(%options);
		while ( defined( my $item = $items->next ) ) {
			$code->($item);
		}
		return $self;
	}

	# One step for the active iterator.
	method _step_for_iterator ( $collector, $mask ) {
		return $parser->step( $collector, $mask );
	}

	method game_state_at ($tick) {
		_check_number( game_state_at => $tick );
		$self->_no_active_iterator('game_state_at');
		while ( $parser->step( undef, 0 ) ) {
			return $self->game_state if $self->last_frame_type eq 'Packet' && $self->last_frame_tick >= $tick;
		}
		return undef;
	}

	method summary () {
		Games::TF2::Demo::Error::State->throw( message => 'Games::TF2::Demo: summary needs the summary option' ) unless $has_summary;
		return Games::TF2::Demo::Summary->from_fields( $parser->summary );
	}

	method diagnostics () {
		return Games::TF2::Demo::Diagnostics->new( $parser->diagnostics->%* );
	}

	method last_frame_type () {
		return $parser->last_frame_type;
	}

	method last_frame_tick () {
		return $parser->last_frame_tick;
	}

	method _state_handle () { return $parser }

	method _error_prefix () { return 'Games::TF2::Demo' }

	method _no_active_iterator ($what) {
		return unless defined $iterator && !$iterator->exhausted;
		Games::TF2::Demo::Error::State->throw( message => "Games::TF2::Demo: $what while an iterator of items is active" );
	}

	# A parser belongs to the thread that opened it.
	sub CLONE_SKIP { return 1 }

	sub _argument_error ($message) {
		Games::TF2::Demo::Error::Argument->throw( message => "Games::TF2::Demo: $message" );
	}

	sub _check_number ( $method, $number ) {
		return if defined $number && !ref $number && $number =~ /\A[0-9]+\z/;
		_argument_error("$method needs a non-negative integer");
	}

	sub _path ($file) {
		_argument_error('file must be a path') if ref $file || $file eq '';
		return $file;
	}

	sub _bytes ($data) {
		_argument_error('data must be a byte string') if ref $data;
		my $bytes = $data;
		utf8::downgrade( $bytes, 1 ) or _argument_error('data must be a byte string, it has characters above 255');
		return $bytes;
	}

	sub _handler ($handler) {
		_argument_error('the handler must be an object that does Games::TF2::Demo::Handler') unless blessed($handler) && $handler->DOES('Games::TF2::Demo::Handler');
		return $handler;
	}

	# The wiring mask of the kinds of items asked for; all kinds by default.
	sub _mask_of_kinds (%options) {
		my $kinds = delete $options{kinds};
		_argument_error( 'items does not take ' . join( ', ', sort keys %options ) . ' (known: kinds)' ) if %options;
		return $ALL_CALLBACKS unless defined $kinds;
		_argument_error('kinds must be an array reference of kinds') unless ref $kinds eq 'ARRAY' && $kinds->@*;
		my $mask = 0;
		foreach my $kind ( $kinds->@* ) {
			my $method = defined $kind ? $METHOD_OF_KIND{$kind} : undef;
			_argument_error( 'no kind of item ' . ( $kind // 'undef' ) . ' (known: ' . join( ', ', sort keys %METHOD_OF_KIND ) . ')' ) unless defined $method;
			$mask |= $BIT_OF_METHOD{$method};
		}
		return $mask;
	}
}

1;

__END__

=head1 NAME

Games::TF2::Demo - Read Team Fortress 2 demos

=head1 SYNOPSIS

	use v5.26;
	use Object::Pad;
	use Games::TF2::Demo;

	class My::Kills :does(Games::TF2::Demo::Handler) {
		method on_game_event ($event) {
			return unless $event->name eq 'player_death';
			my $values = $event->values;
			say $event->demo_tick, ": user $values->{attacker} killed user $values->{userid} with $values->{weapon}";
		}
	}

	my $demo = Games::TF2::Demo->new( file => 'match.dem', entities => 0 );
	say 'map ', $demo->header->map_name;
	$demo->run( My::Kills->new );

	# The same with an iterator of items:
	my $items = Games::TF2::Demo->new( file => 'match.dem', entities => 0 )->items( kinds => ['GameEvent'] );
	while ( defined( my $event = $items->next ) ) {
		say $event->demo_tick, ': ', $event->values->{weapon} if $event->name eq 'player_death';
	}

	# The match summary and the game state:
	my $match = Games::TF2::Demo->new( file => 'match.dem', summary => 1 );
	my $state = $match->game_state_at(20000);
	say $_->name, ' ', $_->player_class_name, ' ', $_->health foreach grep { $_->team >= 2 } $state->players;
	$match->run( My::Kills->new );
	say scalar $match->summary->deaths, ' deaths';

=head1 DESCRIPTION

Games::TF2::Demo reads the demos (C<.dem>) Team Fortress 2 records: the
header, game events, user messages and chat, entities and their changes,
temp entities, sounds, string tables, net messages, console commands,
the players, the game state at any moment and the match summary. It is a
binding of the C API of libtfdemo, the C++17 library of
L<tf-demo-parser-cpp|https://github.com/davenonymous/tf-demo-parser-cpp>,
which it compiles in: no libtfdemo needs to be installed.

A demo is read frame by frame. For everything a frame tells,
Games::TF2::Demo calls a method of a handler, an object of your class
that composes L<Games::TF2::Demo::Handler>, with an item: a
L<Games::TF2::Demo::Item::GameEvent> for a game event, a
L<Games::TF2::Demo::Item::EntityChange> for what an update did to an
entity, and so on. Only the methods your class implements are wired, so
what you do not ask for costs nothing. L</items> gives the same items one
at a time instead.

Items are copies, as is everything the methods below return. They stay
valid after the method returns, after further steps and after the demo is
gone.

A demo that changes the map starts over for the new map, as the game
does: the string tables, game events and entities of the previous map
are dropped, the send tables are kept.

To follow a server live instead of a recorded demo, see
L<Games::TF2::Server>.

=head1 CONSTRUCTOR

=head2 new

	my $demo = Games::TF2::Demo->new( file => $path );
	my $demo = Games::TF2::Demo->new( data => $bytes, entities => 0 );

Opens a demo from a file, or from a byte string in memory (copied), and
reads its header. Exactly one of C<file> and C<data> is required. The
decoding options are those of libtfdemo, each true or false:

	Option         Default  Effect
	-------------  -------  -----------------------------------------------
	entities       1        decode entities; off, a parse is several times
	                        faster, on_entity is never called and there is
	                        no game state
	temp_entities  1        decode temp entities
	sounds         1        decode sounds
	summary        0        collect the match summary while reading, see
	                        summary

Throws a L<Games::TF2::Demo::Error>: C<IO> for a file that cannot be
read, C<Truncated> or C<Malformed> for a header that cannot be, and
C<Argument> for an unknown option, neither or both of C<file> and
C<data>, or C<data> with characters above 255.

=head1 READING THE DEMO

=head2 step

	my $more = $demo->step($handler);

Handles the next frame, calling the methods of C<$handler> for what it
tells. Returns 1 while frames follow, 0 once the demo has ended.

=head2 run

	$demo->run($handler);

Handles every frame up to the end. Returns the demo.

C<step> and C<run> throw a L<Games::TF2::Demo::Error> when the demo
cannot be read on (C<Truncated> for a demo cut short, C<Malformed>, ...);
after that every further step throws C<State>. When a handler's method
throws, the rest of the frame is handled without calling the handler,
and C<step> or C<run> then throws the method's exception as it was
(also when the frame failed as well). The handler must be an object
that does L<Games::TF2::Demo::Handler>, else C<Argument> is thrown.
While an iterator of L</items> is active, both throw C<State>.

=head2 items

	my $items = $demo->items;                                         # every kind
	my $items = $demo->items( kinds => [qw(GameEvent EntityChange)] );
	while ( defined( my $item = $items->next ) ) { ... }

A L<Games::TF2::Demo::Iterator> of the items of the kinds asked for, in
the order of the demo. The kinds are the last part of the item class
names: C<Tick>, C<GameEvent>, C<UserMessage>, C<EntityChange>,
C<TempEntity>, C<StringTableChange>, C<ConsoleCommand>, C<Sound> and
C<Message>. Only the callbacks of those kinds are wired. The iterator
steps the demo as it needs items, so it goes on from where L</step> or
an earlier iterator stopped, and L</step> after it goes on from where it
stopped.

Only one iterator is active at a time: until C<next> has returned undef
or the iterator is gone. While it is active, C<step>, C<run>,
C<game_state_at> and C<items> throw C<State>. An unknown kind, an empty
list or another option throws C<Argument>.

=head2 each_item

	$demo->each_item( sub ($item) { say ref $item }, kinds => ['Sound'] );

Calls the code with each item of L</items> up to the end of the demo.
Returns the demo. An exception of the code ends the iteration and is
thrown on.

=head1 BETWEEN STEPS

These methods read the demo as it is after the last step (or, from a
handler's method, during the frame being handled).

=head2 header

The demo's L<Games::TF2::Demo::Header>.

=head2 entity, game_state, players, player_by_entity, player_by_user_id, string_tables, string_table, server_info

The readers of the state, which Games::TF2::Demo shares with
L<Games::TF2::Server>: see L<Games::TF2::Demo::StateReader>.

=head2 game_state_at

	my $state = $demo->game_state_at($demo_tick);

Steps (without a handler) to the first C<Packet> frame whose tick is at
or after C<$demo_tick>, as C<tfdemo gamestate> does, and returns the
L</game_state> there; undef when the demo ends first. A frame already
handled counts not: from a demo past the tick, it steps to the next
C<Packet> frame.

=head2 summary

	my $summary = $demo->summary;

The match summary so far, a L<Games::TF2::Demo::Summary>: the users with
their scores, chat lines, deaths, rounds, pauses and direct hits. Needs
the C<summary> option, else it throws C<State>; the scores and the
direct hits need the C<entities> option too.

=head2 diagnostics

The counters of what the demo had that the engine tolerates, so far, as
a L<Games::TF2::Demo::Diagnostics>.

=head2 last_frame_type, last_frame_tick

	say $demo->last_frame_type, ' frame at tick ', $demo->last_frame_tick;

The type of the frame the last step handled, by its name (C<Signon>,
C<Packet>, C<SyncTick>, C<ConsoleCmd>, C<UserCmd>, C<DataTables>,
C<Stop> or C<StringTables>), and its tick as the demo has it; undef and
0 before the first step. Unlike the demo tick of the items, the tick of
the signon frames is the server's at the start of the recording. A step
that finds no further frame leaves both at the last frame.

The methods that take a number (C<entity>, C<game_state_at>,
C<player_by_entity>, C<player_by_user_id>) throw C<Argument> for one
that is no non-negative integer.

=head1 PROPERTIES

The properties of entities and temp entities are those of their server
class, flattened as the engine does. Each has a key C<table.prop>: the
name of its send table, a dot and its name, such as
C<DT_BasePlayer.m_iHealth> or C<DT_TFNonLocalPlayerExclusive.m_vecOrigin[2]>
(the brackets are part of the engine's name). Some keys repeat within a
class, such as the fifteen animation layers of C<DT_Animationlayer> or
the match and round values of C<DT_TFPlayerScoringDataExclusive>: the
first property keeps the key, the later ones get C<#2>, C<#3> and so on
in the order of the class's properties
(C<DT_TFPlayerScoringDataExclusive.m_iCaptures#2>).

	Type of the property   Perl value
	---------------------  ------------------------------------------------
	integer                a number
	float                  a number (the float the demo sent)
	string                 a character string
	vector                 a Games::TF2::Demo::Vector
	vector of x and y      a Games::TF2::Demo::Vector with z 0
	array                  an array reference of its elements' values

A property the server never sent is left out.

=head1 NUMBERS AND NAMES

Teams, player classes, building kinds and projectile kinds are the
numbers of the C API; a C<*_name> method next to each gives the name the
C<tfdemo> tool prints (C<team> and C<team_name>, C<player_class> and
C<player_class_name>, C<kind> and C<kind_name>). See
L<Games::TF2::Demo::Names>. Flags of the C API (C<is_bot>, C<alive>,
C<critical>, ...) are 1 or 0.

=head1 STRINGS

Every string from a demo (names, event values, string properties,
string table texts, chat, console commands, the header) is decoded from
UTF-8 to a Perl character string. A byte that starts no well-formed
UTF-8 sequence becomes U+FFFD, one per byte, as in the JSON of the
C<tfdemo> tool. The data of user messages and the user data of string
tables stay bytes.

=head1 THREADS

A demo belongs to the thread that opened it: a new ithread does not get
a copy (C<CLONE_SKIP>). Demos in separate threads share nothing.

=head1 SEE ALSO

L<Games::TF2::Demo::Handler>, L<Games::TF2::Demo::Iterator>,
L<Games::TF2::Demo::Error>, L<Games::TF2::Server> for live connections,
the guide F<docs/guide.md> of
L<perl-tfdemo|https://github.com/davenonymous/perl-tfdemo>, and
L<tf-demo-parser-cpp|https://github.com/davenonymous/tf-demo-parser-cpp>
with its C API documentation.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

libtfdemo, which this distribution contains in F<libtfdemo/>, is
Copyright 2026 davenonymous under the MIT license, see
F<libtfdemo/LICENSE.txt>; it is a port of tf-demo-parser, whose license
is F<libtfdemo/licenses/tf-demo-parser.txt>.

=cut
