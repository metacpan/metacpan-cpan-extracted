package Game::Oware::Terminal;

use strict;
use warnings;

use Object::Proto::Sugar -types;

use Game::Oware;
use Game::Oware::Board;
use Game::Oware::Bot;
use Game::Oware::Error;
use Game::Oware::Notation;
use Game::Oware::Rules;
use Game::Oware::Scoring;
use Game::Oware::Variant ();
use Game::Terminal::Kit::History;
use Game::Terminal::Kit::Keys;
use Game::Terminal::Kit::Log;
use Game::Terminal::Kit::Picker;
use Game::Terminal::Kit::Replay;
use Game::Terminal::Kit::Run;
use Game::Terminal::Kit::Save;
use Game::Terminal::Kit::Screen;
use Getopt::Long ();

our $VERSION = '0.05';

# The glyph tables. NOTE: this file is NOT under `use utf8`, so the wide
# glyphs are byte strings and `length` on anything built from them is a byte
# count rather than a column count. Every cell below is therefore padded from
# a COUNT the caller already has, never from length(), and nothing here is
# ever passed to sprintf's %Ns. Get that wrong and the board shears by two
# columns per seed on a UTF-8 terminal and by none on a C-locale one.
my %GLYPH = (
	wide => {
		h    => '─', v  => '│',
		tl   => '╭', tr => '╮', bl => '╰', br => '╯',
		td   => '┬', tu => '┴', lt => '├', rt => '┤', tx => '┼',
		seed => '•', more => '…',
	},
	ascii => {
		h    => '-', v  => '|',
		tl   => '+', tr => '+', bl => '+', br => '+',
		td   => '+', tu => '+', lt => '+', rt => '+', tx => '+',
		seed => '.', more => '>',
	},
);

my $STORE_W  = 4;
my $HOUSE_W  = 6;
my $SEED_CAP = 4;

my %SGR = (
	frame     => '2',
	letter    => '36',
	mine      => '1;36',
	store     => '36',
	storemine => '1;36',
	empty     => '2',
	seed      => '33',
	risk      => '31',
	loaded    => '1;33',
	emptied   => '2',
	gained    => '32',
	landed    => '1;32',
	captured  => '7;31',
	forfeited => '1;33',
	prompt    => '1',
	cursor    => '1;7',
);

my @TIMES = ('', 'once', 'twice', 'for the third time', 'for the fourth time');

my %KEY = (
	(map { $_ => $_ } 'A' .. 'F', 'a' .. 'f'),
	'v' => 'live',
	'?' => 'help',
	't' => 'type',
	':' => 'command',
	'u' => 'undo',
	'r' => 'redo',
	'S' => 'save',
);

has in => (
	is      => 'rw',
	isa     => Any,
	default => sub { \*STDIN }
);

has out => (
	is      => 'rw',
	isa     => Any,
	default => sub { \*STDOUT }
);

has level => (
	is      => 'ro',
	isa     => Int,
	default => 3
);

has variant => (
	is      => 'ro',
	isa     => Str,
	default => 'abapa'
);

has seat => (
	is      => 'ro',
	isa     => Str,
	default => 'p1'
);

has seed => (
	is      => 'ro',
	isa     => Str,
	default => ''
);

has quiet => (
	is      => 'ro',
	isa     => Int,
	default => 0
);

has ascii => (
	is      => 'ro',
	isa     => Int,
	default => 0
);

has game => (
	is  => 'rw',
	isa => Object
);

has bot => (
	is  => 'rw',
	isa => Object
);

has keysource => (is => 'rw');

has keyboard => (is => 'rw');

has screen => (is => 'rw');

has log => (is => 'rw');

has last_move => (is => 'rw');

has history => (is => 'rw');

has save_file => (is => 'rw');

has pending => (
	is      => 'rw',
	isa     => ArrayRef,
	default => []
);

has _wants_ansi => (
	is       => 'ro',
	init_arg => 'ansi',
	private  => 1
);

has _wants_progress => (
	is       => 'ro',
	init_arg => 'progress',
	private  => 1
);

has _wants_interactive => (
	is       => 'ro',
	init_arg => 'interactive',
	private  => 1
);

has _wants_picking => (
	is       => 'rw',
	init_arg => 'picking',
	private  => 1
);

sub BUILD {
	my ($self) = @_;

	Game::Oware::Variant::check_variant($self->variant);

	die 'Game::Oware::Terminal: seat must be p1 or p2, not ' . $self->seat
		unless $self->seat eq 'p1' || $self->seat eq 'p2';

	Game::Oware::Bot->setting_for($self->level);

	$self->game(Game::Oware->new(
		variant => $self->variant,
		seed    => $self->seed,
	)) unless $self->game;

	$self->bot(Game::Oware::Bot->new(
		level => $self->level,
		seed  => $self->seed . ':bot',
	)) unless $self->bot;

	$self->keyboard(Game::Terminal::Kit::Keys->new(
		in      => $self->in,
		pending => $self->pending,
		($self->keysource ? (keysource => $self->keysource) : ()),
	)) unless $self->keyboard;

	$self->screen(Game::Terminal::Kit::Screen->new(
		out         => $self->out,
		interactive => $self->interactive,
		colour      => $self->ansi,
		ascii       => $self->ascii,
	)) unless $self->screen;

	$self->log(Game::Terminal::Kit::Log->new(keep => 2)) unless $self->log;

	$self->history(_new_history()) unless $self->history;
	$self->history->name('oware') unless defined $self->history->name;
	$self->history->version($VERSION);
	$self->history->file($self->save_file) if defined $self->save_file;
	$self->history->start($self->game);

	return $self;
}

sub _new_history {
	return Game::Terminal::Kit::History->new(
		name    => 'oware',
		version => $VERSION,
		save    => sub { $_[0]->to_text },
		load    => sub { Game::Oware->from_text($_[0]) },
	);
}

sub ansi {
	my ($self) = @_;
	return 0 if Game::Terminal::Kit::Screen::no_colour();
	return $self->_wants_ansi ? 1 : 0 if defined $self->_wants_ansi;
	return -t $self->out ? 1 : 0;
}

sub interactive {
	my ($self) = @_;
	return $self->_wants_interactive ? 1 : 0
		if defined $self->_wants_interactive;
	return -t $self->out ? 1 : 0;
}

sub progress {
	my ($self) = @_;
	return 0 if $self->quiet;
	return $self->_wants_progress ? 1 : 0 if defined $self->_wants_progress;
	return $self->interactive;
}

# Read AND write: the `type` key turns picking off for the rest of the game,
# and `pick` turns it back on. Not a plain property because the default has to
# be computed from `in`, which the suite sets after construction.
sub picking {
	my ($self, @set) = @_;
	$self->_wants_picking($set[0] ? 1 : 0) if @set;
	return 0 if $self->quiet;
	return $self->_wants_picking ? 1 : 0 if defined $self->_wants_picking;
	return $self->keys_available;
}

sub raw {
	my ($self) = @_;
	return $self->keyboard->raw ? 1 : 0;
}

sub keys_available {
	my ($self) = @_;
	return $self->_synced_keyboard->keys_available;
}

sub enter_raw {
	my ($self) = @_;
	return $self->_synced_keyboard->enter_raw ? $self : undef;
}

sub leave_raw {
	my ($self) = @_;
	$self->keyboard->leave_raw;
	return $self;
}

sub read_key {
	my ($self) = @_;
	return $self->_synced_keyboard->read_key;
}

sub rows_for {
	my ($self, $seat) = @_;
	return $seat eq 'p1'
		? ([ reverse 6 .. 11 ], [ 0 .. 5 ])
		: ([ reverse 0 .. 5 ],  [ 6 .. 11 ]);
}

sub marks_for {
	my ($self, $move) = @_;
	return {} unless $move;

	my %mark;
	my $house = $move->house;
	$mark{$house} = '-';

	# The sowing walk, so the mark on a house of twelve or more shows the
	# origin staying empty while the hand goes past it.
	my $i    = $house;
	my $hand = $move->sown;
	while ($hand) {
		$i = ($i + 1) % Game::Oware::Board->HOUSES;
		next if $i == $house;
		$mark{$i} = '+';
		$hand--;
	}

	$mark{ $move->last } = '*';
	$mark{$_} = '!' for @{ $move->forfeited };
	$mark{$_} = 'x' for @{ $move->captured };

	return \%mark;
}

sub board_text {
	my ($self, $from, $seat, $marks) = @_;
	$seat  ||= $self->seat;
	$marks ||= {};

	# A game or a bare board, because the picker draws a position no game has
	# been in: the one a candidate move would produce.
	my $board = ref $from eq 'ARRAY' ? $from : $from->board;
	my $captured = Game::Oware::Scoring->captured($board);

	my ($top, $bottom) = $self->rows_for($seat);
	my $them = Game::Oware::Board->other($seat);
	my $g = $self->_glyphs;

	my $v     = $self->_paint($g->{v}, 'frame');
	my $house = $g->{h} x $HOUSE_W;
	my $store = $g->{h} x $STORE_W;

	my @left  = $self->_store_cell($them, $captured->{$them}, 'store');
	my @right = $self->_store_cell($seat, $captured->{$seat}, 'storemine');

	my @out;
	push @out, $self->_letters($top, 'letter');
	push @out, $self->_paint($g->{tl} . $store . $g->{td}
		. join($g->{td}, ($house) x 6) . $g->{td} . $store . $g->{tr}, 'frame');
	push @out, $v . $left[0] . $v . $self->_seeds($board, $top, $marks)
		. $v . $right[0] . $v;
	push @out, $v . $left[1] . $v . $self->_counts($board, $top, $marks)
		. $v . $right[1] . $v;
	push @out, $v . $left[2]
		. $self->_paint($g->{lt} . join($g->{tx}, ($house) x 6) . $g->{rt}, 'frame')
		. $right[2] . $v;
	push @out, $v . $left[3] . $v . $self->_counts($board, $bottom, $marks)
		. $v . $right[3] . $v;
	push @out, $v . $left[4] . $v . $self->_seeds($board, $bottom, $marks)
		. $v . $right[4] . $v;
	push @out, $self->_paint($g->{bl} . $store . $g->{tu}
		. join($g->{tu}, ($house) x 6) . $g->{tu} . $store . $g->{br}, 'frame');
	push @out, $self->_letters($bottom, 'mine');

	return @out;
}

sub preview {
	my ($self, $house) = @_;
	return Game::Oware::Rules->resolve(
		$self->game->board, $house, $self->seat, $self->variant);
}

sub describe {
	my ($self, $house) = @_;

	my (undef, $move) = $self->preview($house);
	my $them = Game::Oware::Board->other($self->seat);

	my @note = ('sows ' . $move->sown);

	push @note, 'right round, skipping '
		. Game::Oware::Notation->letter_of($house)
		if $move->sown >= 12;

	if (@{ $move->forfeited }) {
		push @note, "would take every seed $them has, so takes none";
	}
	elsif (@{ $move->captured }) {
		push @note, 'captures ' . $move->taken . ' from ' . join ', ',
			map { Game::Oware::Notation->letter_of($_) } @{ $move->captured };
		push @note, "and the rest of the board goes to $them" if $move->slammed;
	}

	return join ', ', @note;
}

sub picker {
	my ($self, $legal, $at) = @_;

	my @items = map { +{
		label => Game::Oware::Notation->letter_of($_),
		about => $self->describe($_),
		value => $_,
	} } @$legal;

	return Game::Terminal::Kit::Picker->new(
		items     => \@items,
		window    => 0,
		game_keys => { %KEY },
		log       => $self->log,
		screen    => $self->_synced_screen,
		(defined $at ? (at => $at) : ()),
	);
}

sub choice_lines {
	my ($self, $legal, $at) = @_;
	return $self->picker($legal, $at)->rows;
}

sub legend {
	my ($self) = @_;
	return (
		'arrows to choose, enter to sow, a letter to jump to that house',
		'v for the board as it stands, u to undo, r to redo, ? for the rules,',
		'S to save, t to type, q to quit',
	);
}

sub pick {
	my ($self) = @_;

	my $game  = $self->game;
	my $seat  = $self->seat;
	my @legal = @{ $game->legal($seat) };
	return 0 unless @legal;

	# Asked for and not available: fall back to typing for good rather than
	# failing the same way on every turn of the game.
	unless ($self->enter_raw) {
		$self->picking(0);
		return $self->_typed_turn;
	}

	my $picker = $self->picker(\@legal);
	my $log = $self->log;
	my $live = 0;

	while (1) {
		$self->_show_choice($picker, $live);

		my ($event, $value) = $picker->step($self->read_key);

		if ($event eq 'quit') {
			$self->leave_raw;
			return 0;
		}

		if ($event eq 'chosen') {
			$self->leave_raw;
			my $move = $game->play($seat, $value);
			$self->_after_ply($move, $seat);
			return 1;
		}

		if ($event eq 'key' && ($value eq 'undo' || $value eq 'redo')) {
			next unless $value eq 'undo' ? $self->take_back : $self->play_again;
			$self->leave_raw;
			return 1;
		}

		if ($event eq 'back') {
			$log->note('That key does nothing here. Press ? for the ones that do.');
			next;
		}

		next unless $event eq 'key';

		if ($value eq 'save') {
			my $file = Game::Terminal::Kit::Save::ask_file($self->keyboard, $self->_synced_screen,
				default => $self->save_default,
				head => [ '', $self->board_text($game, $seat, $self->marks_for($self->last_move)), '' ]);
			$log->note($self->save($file)) if defined $file;
			next;
		}

		# Not `b`, which is a house. See `command`.
		if ($value eq 'live') {
			$live = !$live;
			next;
		}

		if ($value eq 'help') {
			$log->note(map { length $_ ? $_ : ' ' } $self->_help_lines);
			next;
		}

		if ($value eq 'type' || $value eq 'command') {
			$self->leave_raw;
			$self->picking(0) if $value eq 'type';
			return $self->_typed_turn;
		}

		# A HOUSE LETTER IS STILL THE INTERFACE. The letters are printed on the
		# board and against every option, so typing one has to land on it, and
		# typing one that is not on the list has to say why it is not.
		my $house = Game::Oware::Notation->index_of($value);
		my ($found) = grep { $legal[$_] == $house } 0 .. $#legal;
		if (defined $found) {
			$picker->jump($found);
			next;
		}
		$log->note(ucfirst($self->_why_not($house, $seat)) . '.');
	}
}

sub status_text {
	my ($self, $from) = @_;
	$from ||= $self->game;

	my $board = ref $from eq 'ARRAY' ? $from : $from->board;
	my $play = Game::Oware::Board->seeds_on_side($board, 'p1')
		+ Game::Oware::Board->seeds_on_side($board, 'p2');

	return ' ' x ($STORE_W + 4) . $self->_paint($play . ' in play, '
		. Game::Oware::Variant::target($self->variant) . ' wins', 'frame');
}

sub start {
	my ($self) = @_;

	$self->_intro unless $self->quiet;

	$self->history->start($self->game);
	$self->_show unless $self->picking;

	while ($self->game->status eq 'active') {
		my ($turn) = $self->game->waiting_on;
		last unless defined $turn;

		if ($turn eq $self->seat) {
			$self->person_turn;
			last unless $self->_human_turn;
		}
		else {
			last unless $self->_bot_turn($turn);
		}
	}

	$self->person_turn if $self->game->status ne 'active';
	$self->_finish;

	return $self->game->result;
}

sub person_turn {
	my ($self) = @_;
	$self->history->turn($self->game);
	return $self;
}

sub take_back {
	my ($self) = @_;
	my $game = $self->history->undo;
	unless ($game) {
		$self->notify('There is nothing to take back.');
		return 0;
	}
	$self->swap($game);
	$self->notify('Taken back.');
	return 1;
}

sub play_again {
	my ($self) = @_;
	my $game = $self->history->redo;
	unless ($game) {
		$self->notify('There is nothing to play again.');
		return 0;
	}
	$self->swap($game);
	$self->notify('Played again.');
	return 1;
}

sub swap {
	my ($self, $game) = @_;
	$self->game($game);
	$self->last_move(undef);
	$self->log->forget;
	return $self;
}

sub notify {
	my ($self, $line) = @_;
	if ($self->raw) {
		$self->log->note($line);
	}
	else {
		$self->_say('', $line);
	}
	return $self;
}

sub command {
	my ($self, $line) = @_;

	return 'quit' unless defined $line;
	$line =~ s/\A\s+|\s+\z//g;

	return 'again' unless length $line;
	return 'quit' if $line =~ /\A(?:q|quit|exit)\z/i;
	return 'help' if $line =~ /\A(?:\?|h|help)\z/i;
	return 'board' if $line =~ /\Aboard\z/i;
	return 'pick' if $line =~ /\Apick\z/i;
	return 'type' if $line =~ /\Atype\z/i;
	return 'undo' if $line =~ /\Aundo\z/i;
	return 'redo' if $line =~ /\Aredo\z/i;

	return $line;
}

sub _glyphs { return $GLYPH{ $_[0]->ascii ? 'ascii' : 'wide' } }

sub _synced_keyboard {
	my ($self) = @_;
	my $keyboard = $self->keyboard;
	$keyboard->in($self->in);
	$keyboard->keysource($self->keysource);
	$keyboard->pending($self->pending);
	return $keyboard;
}

sub _synced_screen {
	my ($self) = @_;
	my $screen = $self->screen;
	$screen->out($self->out);
	$screen->interactive($self->interactive);
	$screen->colour($self->ansi);
	return $screen;
}

sub _say {
	my ($self, @lines) = @_;
	$self->_synced_screen->say(@lines) if @lines;
	return;
}

# A partial line, so the handle has to be flushed or a prompt sits in the
# buffer while the bot thinks and the player stares at nothing.
sub _print {
	my ($self, $text) = @_;
	my $out = $self->out;
	print {$out} $text;
	$self->_synced_screen->flush_on;
	return;
}

# An undef key is "leave it alone", which is what an ordinary house count
# wants: paint every cell and the marked ones stop standing out. Only a call
# with no key at all takes the default.
sub _paint {
	my ($self, $text, $key) = @_;
	$key = 'prompt' if @_ < 3;
	return $text unless defined $key;
	my $screen = $self->screen;
	$screen->colour($self->ansi);
	return $screen->paint($text, $SGR{$key});
}

sub _letters {
	my ($self, $houses, $key) = @_;
	my $row = ' ' x ($STORE_W + 4);
	$row .= $self->_paint(Game::Oware::Notation->letter_of($_), $key) . ' ' x 6
		for @$houses;
	$row =~ s/\s+\z//;
	return $row;
}

sub _store_cell {
	my ($self, $who, $count, $key) = @_;
	my $blank = ' ' x $STORE_W;
	return (
		$blank,
		$self->_paint(sprintf(' %-2s ', $who), $key),
		$self->_paint(sprintf(' %2d ', $count), $key),
		$blank,
		$blank,
	);
}

sub _seeds {
	my ($self, $board, $houses, $marks) = @_;
	my $g = $self->_glyphs;
	return join $self->_paint($g->{v}, 'frame'),
		map { $self->_paint($self->_seed_text($board->[$_]),
			$self->_seed_key($board->[$_], $marks->{$_})) } @$houses;
}

sub _counts {
	my ($self, $board, $houses, $marks) = @_;
	my $g = $self->_glyphs;
	return join $self->_paint($g->{v}, 'frame'),
		map { $self->_paint(
			sprintf(' %s %2d ', defined $marks->{$_} ? $marks->{$_} : ' ', $board->[$_]),
			$self->_count_key($board->[$_], $marks->{$_})) } @$houses;
}

sub _seed_text {
	my ($self, $count) = @_;
	return ' ' x $HOUSE_W unless $count;

	# The overflow glyph is NOT a `+`: that is the mark for a house that gained
	# a seed, and the two sat one row apart meaning different things.
	my $g = $self->_glyphs;
	return ' ' . ($g->{seed} x $SEED_CAP) . $g->{more} if $count > $SEED_CAP;

	my $pad = int(($HOUSE_W - $count) / 2);
	return (' ' x $pad) . ($g->{seed} x $count)
		. (' ' x ($HOUSE_W - $pad - $count));
}

sub _seed_key {
	my ($self, $count, $mark) = @_;
	return 'captured'  if defined $mark && $mark eq 'x';
	return 'forfeited' if defined $mark && $mark eq '!';
	return 'empty'     unless $count;
	return 'risk'      if $count <= 2;
	return 'loaded'    if $count >= 12;
	return 'seed';
}

sub _count_key {
	my ($self, $count, $mark) = @_;

	if (defined $mark) {
		return 'captured'  if $mark eq 'x';
		return 'forfeited' if $mark eq '!';
		return 'landed'    if $mark eq '*';
		return 'gained'    if $mark eq '+';
		return 'emptied'   if $mark eq '-';
	}

	return 'empty'  unless $count;
	return 'risk'   if $count <= 2;
	return 'loaded' if $count >= 12;
	return undef;
}

sub _show {
	my ($self, $move) = @_;
	return if $self->quiet;

	my $game = $self->game;
	my $result = $game->result;

	# A sweep rewrote the board after the move, so the move's marks would be
	# pointing at counts that are no longer the ones it produced.
	my $swept = $result
		&& ($result->reason eq 'cycle' || $result->reason eq 'no_feed');

	$self->_say('',
		$self->board_text($game, $self->seat, $swept ? {} : $self->marks_for($move)),
		$self->status_text($game));

	return;
}

sub _legend {
	my ($self) = @_;
	return (
		'  ' . $self->_paint('-', 'emptied') . ' emptied   '
			. $self->_paint('+', 'gained') . ' gained a seed   '
			. $self->_paint('*', 'landed') . ' the last seed landed',
		'  ' . $self->_paint('x', 'captured') . ' captured   '
			. $self->_paint('!', 'forfeited') . ' capture forfeited',
	);
}

sub _intro {
	my ($self) = @_;
	$self->_say(
		'Oware, ' . $self->variant . ' rules. You are ' . $self->seat . '.',
		'Your six houses are the bottom row and your store is on the right.',
		'Sow from one of them by typing its letter.',
		'',
		'The marks say what the last move did:',
		$self->_legend,
		'',
		'Type help for the rules that surprise people, or quit to stop.',
	);
	return;
}

sub _help {
	my ($self) = @_;
	$self->_say($self->_help_lines);
	return;
}

sub _help_lines {
	my ($self) = @_;
	return (
		'Take every seed from one of your houses and drop one in each house',
		'counter-clockwise, skipping the house you took them from.',
		'',
		'If your last seed brings one of your opponent houses to exactly two or',
		'three, you capture it, and the walk continues backwards while that',
		'holds. Twenty-five seeds wins. Twenty-four each is a draw.',
		'',
		'Three rules surprise people:',
		'  - a move that would take EVERY seed your opponent has takes none;',
		'  - if your opponent has no seeds you must play a house that reaches',
		'    them, and if you cannot, you take your own seeds and the game ends;',
		'  - a game that will not end is stopped by a house rule, not a rule of',
		'    Oware. See the note when it happens.',
		'',
		'The marks on the board:',
		$self->_legend,
		'',
		'A house of one or two seeds is drawn in red, because that is what an',
		'opponent captures by bringing it to two or three. A house of twelve or',
		'more is drawn bright, because it laps the board.',
	);
}

sub _prompt_for {
	my ($self, $seat) = @_;

	my $game = $self->game;
	my @legal = @{ $game->legal($seat) };
	my @sowable = Game::Oware::Rules->sowable($game->board, $seat);

	if (@sowable > @legal) {
		my $them = Game::Oware::Board->other($seat);
		$self->_say('', $them . ' has no seeds, so you must play a house that'
			. ' reaches them: '
			. join(' ', map { Game::Oware::Notation->letter_of($_) } @legal));
	}

	return join ' ', map { Game::Oware::Notation->letter_of($_) } @legal;
}

sub _human_turn {
	my ($self) = @_;
	return $self->picking ? $self->pick : $self->_typed_turn;
}

sub _show_choice {
	my ($self, $picker, $live) = @_;

	my $game = $self->game;
	my $seat = $self->seat;
	my $log  = $self->log;

	# THE ROUND SO FAR, every frame. The picker redraws the screen on every
	# keystroke, so the narration printed when a move was played has already
	# gone by the time there is anything to choose. Both plies, not just the
	# opponent's: a player who cannot see their own capture, or what it was
	# answered with, is choosing in the dark.
	my @lines = map { @$_ } @{ $log->recent };
	push @lines, '' if @lines;

	# THE BOARD DRAWN HERE IS THE ONE THE MOVE WOULD PRODUCE, not the one on
	# the table with a path drawn over it. The first version did the latter,
	# the way Game::Checkers highlights a jump, and it was wrong for this
	# game: the marks said where the seeds went while every count was still
	# the count from before they moved, so the cursor house read `- 1` for a
	# house it had just emptied. Here a capture shows the store going up.
	#
	# `v` swaps it for the position as it stands, carrying the opponent's own
	# marks, because a preview is not a substitute for the board you are
	# actually playing from.
	my ($board, $marks, $title);
	if ($live) {
		$board = $game->board;
		$marks = $self->marks_for($self->last_move);
		$title = '    as it stands:';
	}
	else {
		my $house = $picker->current;
		my $move;
		($board, $move) = $self->preview($house);
		$marks = $self->marks_for($move);
		$title = '    if you sow '
			. Game::Oware::Notation->letter_of($house) . ':';
	}

	push @lines,
		$title,
		$self->board_text($board, $seat, $marks),
		$self->status_text($board),
		'';

	# The list holds only legal moves, so a player looking for a house the
	# feeding rule took away has nothing to read. Say it where the list is.
	my @sowable = Game::Oware::Rules->sowable($game->board, $seat);
	push @lines, Game::Oware::Board->other($seat) . ' has no seeds, so only a'
		. ' house that reaches them can be played:', ''
		if @sowable > @{ $picker->items };

	push @lines, $picker->rows;

	my @notes = @{ $log->notes };
	push @lines, '', @notes if @notes;
	push @lines, '', map { $self->_paint($_, 'frame') } $self->legend;

	$self->_synced_screen->flush_on->show(\@lines);
	$log->shown;

	return;
}

sub _why_not {
	my ($self, $house, $seat) = @_;
	my $flag = Game::Oware::Board->owner_of($house) ne $seat ? 'not_your_house'
		: !$self->game->board->[$house]                      ? 'empty_house'
		:                                                      'must_feed';
	return Game::Oware::Error->throw($flag)->message;
}

sub _typed_turn {
	my ($self) = @_;

	my $game = $self->game;
	my $seat = $self->seat;

	my $legal = $self->_prompt_for($seat);

	while (1) {
		# The newline belongs to the PROMPT, not to whatever answers it. On a
		# terminal the echoed Return supplies one; on a pipe it does not, and
		# the first version of this loop printed every refusal, every help
		# screen and every redrawn board onto the prompt's own line.
		my $line = $self->_synced_keyboard->read_line(
			"\n" . $self->_paint('your move', 'prompt') . " [$legal] > ",
			$self->out);
		if (my (undef, $file) = Game::Terminal::Kit::Save::command($line)) {
			$self->_say('', $self->save($file));
			next;
		}
		my $command = $self->command($line);

		return 0 if $command eq 'quit';

		if ($command eq 'help')  { $self->_say(''); $self->_help; next }
		if ($command eq 'again') { next }
		if ($command eq 'board') { $self->_show; next }
		if ($command eq 'type')  { $self->picking(0); next }

		if ($command eq 'undo' || $command eq 'redo') {
			next unless $command eq 'undo' ? $self->take_back : $self->play_again;
			$self->_show unless $self->picking;
			return 1;
		}

		if ($command eq 'pick') {
			$self->picking(1);
			return $self->pick if $self->keys_available;
			$self->picking(0);
			$self->_say('', 'The keys are not available here, so this game is'
				. ' typed. Term::ReadKey and a terminal are what it takes.');
			next;
		}

		my $house = eval { Game::Oware::Notation->index_of($command) };
		if (!defined $house) {
			$self->_say('', 'That is not a house. Type one of: ' . $legal);
			next;
		}

		my $out_of = $game->play($seat, $house);
		if (ref $out_of && $out_of->isa('Game::Oware::Error')) {
			$self->_say('', ucfirst($out_of->message) . '.');
			next;
		}

		$self->_after_ply($out_of, $seat);
		return 1;
	}
}

sub _bot_turn {
	my ($self, $seat) = @_;

	my $game = $self->game;

	$self->_thinking($seat);
	my $house = $self->bot->choose($game, $seat);
	$self->_thought;

	# Unreachable while the engine ends a game the moment a seat has no legal
	# move. A `return` here instead would hand control back to a loop whose
	# condition has not changed, so the program would spin in silence.
	unless (defined $house) {
		$self->_say('', "$seat has no move, so the game cannot go on.")
			unless $self->quiet;
		return 0;
	}

	my $move = $game->play($seat, $house);
	$self->_after_ply($move, $seat);

	return 1;
}

sub _thinking {
	my ($self, $seat) = @_;
	return unless $self->progress;
	$self->_print($self->_paint("$seat is thinking", 'frame'));
	return;
}

sub _thought {
	my ($self) = @_;
	return unless $self->progress;
	$self->_print("\r" . (' ' x 20) . "\r");
	return;
}

# Everything one ply owes the screen, in one place, because the two front ends
# want opposite things from it. The typed game scrolls, so it narrates and
# redraws; the picker owns the screen and reprints both plies in its own header
# on every keystroke, so anything drawn here would be a flash and nothing more.
sub _after_ply {
	my ($self, $move, $seat) = @_;

	# Recorded whether or not it is printed. The picker redraws the screen on
	# every keystroke, so this is the only surviving copy of the round, and a
	# player who cannot see their own capture or the reply to it is choosing
	# in the dark.
	$self->last_move($move);
	$self->log->record($self->_narrate_lines($move, $seat, 1));

	return if $self->quiet;
	return if $self->picking && $self->game->status eq 'active';

	$self->_say('', $self->_narrate_lines($move, $seat));
	$self->_show($move);

	return;
}

sub _narrate_lines {
	my ($self, $move, $seat, $past) = @_;

	my $name = Game::Oware::Notation->letter_of($move->house);
	my $them = Game::Oware::Board->other($seat);
	my $sows = $past ? 'sowed' : 'sows';

	my @lines = ($self->_paint("$seat $sows $name.", 'prompt'));

	push @lines, '  The sow went right round, so it skipped '
		. "$name on the way past."
		if $move->sown >= 12;

	if (@{ $move->forfeited }) {
		my $houses = join ', ',
			map { Game::Oware::Notation->letter_of($_) } @{ $move->forfeited };
		push @lines, "  That would have taken every seed $them has, from "
			. "$houses, so it takes none and they stay on the board.";
	}
	elsif (@{ $move->captured }) {
		my $houses = join ', ',
			map { Game::Oware::Notation->letter_of($_) } @{ $move->captured };
		push @lines, '  It captures ' . $move->taken . " seeds, from $houses.";
		push @lines, '  Every seed left on the board goes to ' . $them . '.'
			if $move->slammed;
	}

	return @lines;
}

sub _finish {
	my ($self) = @_;

	my $game = $self->game;
	my $result = $game->result;

	unless ($result) {
		$self->_say('', 'Stopped. Nobody won.') unless $self->quiet;
		return;
	}

	my $reason = $result->reason;

	if ($reason eq 'no_feed' && !$self->quiet) {
		my ($swept) = map { $_->{payload}{p} }
			grep { $_->{kind} eq 'sweep' } @{ $game->events };
		$self->_say('', "$swept had no move that could give the other side seeds,"
			. ' so it took every seed in its own territory and the game ended.');
	}
	elsif ($reason eq 'cycle') {
		# NOT narration, so quiet does not silence it. A game ended by a rule
		# that no book contains has to say so however terse the output is.
		my ($cycle) = grep { $_->{kind} eq 'cycle' } @{ $game->events };
		my $times = $cycle->{payload}{times}
			|| Game::Oware::Variant::repetition_limit($self->variant);
		my $why = $cycle->{payload}{why} eq 'repetition'
			? 'the same position came round ' . _times($times)
			: $cycle->{payload}{plies} . ' moves passed with nothing captured';
		$self->_say('', "This game was going nowhere: $why.",
			'So each side took the seeds on its own half.',
			'THAT IS A HOUSE RULE AND NOT A RULE OF OWARE. The published rule',
			'ends a cycle when both players agree, which is not something this',
			'program can ask you.');
	}

	$self->_say('', $self->_paint($result->stringify . '.', 'prompt'));

	return;
}

sub _times {
	my ($count) = @_;
	return $TIMES[$count] if $count && $count <= $#TIMES;
	return "for the ${count}th time";
}

sub settings {
	my ($self) = @_;
	return { level => $self->level, variant => $self->variant, seat => $self->seat, seed => $self->seed };
}

sub save_default {
	my ($self) = @_;
	my $file = $self->history->file;
	return defined $file ? $file : Game::Terminal::Kit::Save::default_file('oware');
}

sub save {
	my ($self, $file) = @_;
	$file = $self->save_default unless defined $file && length $file;
	my $history = $self->history;
	$history->settings($self->settings);
	$history->version($VERSION);
	my $path = eval { $history->saved($self->game)->write_file($file) };
	return 'The game was not saved: ' . Game::Terminal::Kit::Save::why($@) . '.' unless $path;
	$history->file($path);
	return "The game is saved to $path.";
}

sub read_save {
	my ($class, $file) = @_;
	return Game::Terminal::Kit::Save->read_game($file, 'oware');
}

sub replay_lines {
	my ($self, $game) = @_;
	my @events = grep { $_->{kind} eq 'sow' } @{ $game->log };
	my $last = @events ? $events[-1] : undef;
	my $result = $game->result;
	return ($self->board_text($game, $self->seat), $self->status_text($game),
		($last ? ('', '    ' . $last->{actor} . ' sowed ' . Game::Oware::Notation->letter_of($last->{payload}{house}) . '.') : ()),
		($result ? ('    The game is over' . (defined $result->winner ? ': ' . $result->winner . ' won.' : ': a draw.')) : ()));
}

sub _defaults {
	return (
		level   => 3,
		variant => 'abapa',
		seat    => 'p1',
		seed    => '',
		quiet   => 0,
		ascii   => 0,
	);
}

sub _usage {
	my %opt = _defaults();

	my @levels   = Game::Oware::Bot->levels;
	my @variants = Game::Oware::Variant::variants();

	my $levels   = $levels[0] . ' to ' . $levels[-1];
	my $variants = join ' or ', @variants;

	return <<"USAGE";
oware - play Oware against a bot

Usage: oware [options]

  -l, --level N      bot level, $levels (default $opt{level})
  -s, --seat SEAT    the seat you play, p1 or p2 (default $opt{seat})
  -V, --variant V    $variants (default $opt{variant})
      --seed STRING  the seed, so a game can be replayed
  -q, --quiet        only the result: no banner, narration or board
  -a, --ascii        plain box drawing, for a terminal without the glyphs
      --ansi         force colour on, --no-ansi forces it off
      --no-pick      type the moves out instead of choosing them with the keys
      --save FILE    where S, or "save", writes the game: FILE, else the file
                     it was resumed from, else oware.save
      --resume FILE  carry on a saved game, with its undo and redo
      --replay FILE  watch a saved game a turn at a time; enter plays on
  -v, --version      print the version
  -h, --help         this

On a terminal the legal moves are listed under the board and chosen with the
arrow keys: the board above the list is the one the move under the cursor
would produce, so a capture is seen before it is played. Enter sows it, a
house letter jumps to that house, u takes back your last move and the reply,
r plays them again, S saves the game, t goes back to typing and ? prints the
rules. Needs
Term::ReadKey; without it, or off a terminal, the moves are typed out as a
letter at a time, and undo, redo and save are typed too.

The board marks what the last move did: - emptied, + gained a seed, * where
the last seed landed, x captured, ! capture forfeited. Those are characters
rather than colours, so they survive --no-ansi and a redirected handle.

Levels $levels[-2] and $levels[-1] search a great deal deeper and take noticeably
longer a move. The budget is in nodes rather than seconds, so a loaded
machine plays the same game as an idle one.

Exit status is 0 if you won or drew, 1 if you lost, 2 for a bad option.
USAGE
}

sub options {
	return [
		{ name => 'level', type => 'int', min => 1, max => 5, help => 'bot level' },
		{ name => 'seat', type => 'enum', choices => [qw(p1 p2)], help => 'the seat you play' },
		{ name => 'variant', type => 'enum', choices => [qw(abapa awari)], help => 'the rules' },
		{ name => 'seed', type => 'str', help => 'so a game can be replayed' },
	];
}

sub run {
	my ($class, @argv) = @_;
	my $saved = Getopt::Long::Configure(qw(bundling no_ignore_case));
	my $status = $class->_run(\@argv);
	Getopt::Long::Configure($saved);
	return $status;
}

sub _run {
	my ($class, $argv) = @_;
	my %default = _defaults();
	my %opt;

	Getopt::Long::GetOptionsFromArray($argv, \%opt,
		'level|l=i',
		'variant|V=s',
		'seat|s=s',
		'seed=s',
		'quiet|q',
		'ascii|a',
		'ansi!',
		'pick!',
		'version|v',
		'help|h',
		Game::Terminal::Kit::Save::flags(),
	) or do { print STDERR _usage(); return 2 };

	if ($opt{help}) { print _usage(); return 0 }

	if ($opt{version}) {
		print "oware $Game::Oware::VERSION\n";
		return 0;
	}

	if (@{$argv}) {
		print STDERR "oware: there is nothing to do with '$argv->[0]': options begin with --\n", _usage();
		return 2;
	}
	if (my $why = Game::Terminal::Kit::Save::check_flags(\%opt)) {
		print STDERR "oware: $why.\n";
		return 2;
	}

	my $from = defined $opt{resume} ? $opt{resume} : $opt{replay};
	my $save;
	if (defined $from) {
		($save, my $why) = $class->read_save($from);
		unless ($save) { print STDERR "oware: $why.\n"; return 2 }
		my $settings = $save->settings;
		defined $opt{$_} or $opt{$_} = $settings->{$_} for grep { defined $settings->{$_} } qw(level variant seat seed);
	}
	defined $opt{$_} or $opt{$_} = $default{$_} for keys %default;

	my $history = _new_history();
	my $game;
	if ($save && !defined $opt{replay}) {
		$game = eval { $history->resume($save) };
		unless ($game) {
			print STDERR "oware: '" . $save->file . "' cannot be carried on: " . Game::Terminal::Kit::Save::why($@) . ".\n";
			return 2;
		}
	}

	my $terminal = eval {
		$class->new(
			level   => $opt{level},
			variant => $opt{variant},
			seat    => $opt{seat},
			seed    => $opt{seed},
			quiet   => $opt{quiet} ? 1 : 0,
			ascii   => $opt{ascii} ? 1 : 0,
			history => $history,
			($game ? (game => $game) : ()),
			(defined $opt{save} ? (save_file => $opt{save}) : ()),
			(exists $opt{ansi} ? (ansi => $opt{ansi} ? 1 : 0) : ()),
			(exists $opt{pick} ? (picking => $opt{pick} ? 1 : 0) : ()),
		);
	};

	unless ($terminal) {
		my $why = $@ || 'could not start';
		$why =~ s/ at \S+ line \d+\.?\s*\z//;
		$why =~ s/\A[\w:]+: //;
		chomp $why;
		print STDERR "oware: $why\n";
		return 2;
	}

	if (defined $opt{replay}) {
		my $replay = Game::Terminal::Kit::Replay->new(
			save   => $save,
			load   => sub { Game::Oware->from_text($_[0]) },
			draw   => sub { $terminal->replay_lines($_[0]) },
			head   => [ 'Oware, a replay of ' . $save->file
				. (defined $save->saved_at ? ', saved ' . $save->saved_at : ''), '' ],
			screen => $terminal->screen,
		);
		my ($event, $step) = Game::Terminal::Kit::Run::guard(
			sub { $replay->play($terminal->keyboard, $terminal->screen) }, $terminal->keyboard, $terminal->screen);
		return 0 unless $event eq 'chosen';
		$game = eval { $terminal->history->resume($save->from_step($step)) };
		unless ($game) {
			print STDERR "oware: '" . $save->file . "' cannot be carried on: " . Game::Terminal::Kit::Save::why($@) . ".\n";
			return 2;
		}
		$terminal->swap($game);
		$terminal->history->file($opt{save}) if defined $opt{save};
	}

	my $result = Game::Terminal::Kit::Run::guard(
		sub { $terminal->start }, $terminal->keyboard, $terminal->screen);

	return 0 unless $result;
	return 0 if !defined $result->winner;
	return 0 if $result->winner eq $opt{seat};
	return 1;
}

1;

__END__

=head1 NAME

Game::Oware::Terminal - a playable game on two filehandles

=head1 VERSION

Version 0.05

=head1 SYNOPSIS

    use Game::Oware::Terminal;

    my $terminal = Game::Oware::Terminal->new(level => 3, seat => 'p1');
    my $result = $terminal->start;

=head1 DESCRIPTION

=head2 It is separate from the engine on purpose

L<Game::Cribbage> is about a thousand lines of escape codes in its B<top level
namespace module>, so that only its C<::Board> was ever reusable by anything
else. This is a consumer of the engine exactly as a web adapter would be, and
the suite asserts that loading L<Game::Oware> does not pull this in.

=head2 in and out are properties

Defaulting to C<STDIN> and C<STDOUT>. That is what makes a terminal testable:
the suite drives a whole game in process against in-memory handles, with no
pipe, no fork, and no subprocess writing into the TAP stream.

=head2 start returns, and never exits

A module that calls C<exit> cannot be tested and cannot be embedded. The exit
status belongs to F<bin/oware>, which is the only part that knows it is a
program.

=head2 Every option is validated in the constructor

An unknown variant, an unknown level or a seat that does not exist all die from
C<BUILD>, before a game is built and before anything is printed.
C<Game::Reversi> validated its variant three calls deeper and shipped a
C<--variant draughts> that died with a raw Perl message and an exit status of
255.

=head2 The board is drawn as a board

A store at each end, flanking the two rows of six houses, which is the shape of
the thing on the table. The viewer's own store is the right-hand one, as it is
when you sit down to play.

Each house carries its seed count B<and> a cluster of seeds, because neither
alone is enough. A pile of dots is unreadable past four, so the count is what
you play from; but a bare grid of numbers gives no sense of a board at all, and
the cluster is what makes a row of ones and twos look as thin as it is. Past
C<$SEED_CAP> the cluster stops and takes a C<+>, because the number is right
there and five dots against twenty-five dots would be a lie either way.

=head2 Counts, not glyphs, is why the letters are the interface

The letters are printed above and below the board and the prompt takes one,
matching L<Game::Oware::Notation> exactly. A terminal that invented its own
numbering would give the distribution two notations.

=head2 The board is turned round for whoever is looking

Your own six houses are always the bottom row, because the whole spatial
vocabulary of this game is "your row" and "their row". B<The letters do not
move>: C<A> to C<F> is p1's side and C<a> to C<f> is p2's, in both views and in
every line of narration, so two people looking at one game can never disagree
about where a house is.

=head2 The marks are in the text, and the colour is on top of them

Five things happen to a house in a move, and each gets a character inside its
cell: C<-> for the house that was emptied, C<+> for a house that gained a seed,
C<*> for where the last seed landed, C<x> for a capture and C<!> for a capture
that was forfeited.

B<That is deliberately not done with colour.> Strip every escape from a game and
it still says what the last move did, which is the property C<NO_COLOR>,
C<--no-ansi> and a redirected handle all depend on, and the suite asserts it
byte for byte. Colour here is a second encoding of what the marks already say,
plus a reading of the position that carries no history: a house of one or two
seeds in red because that is exactly what an opponent captures by bringing it to
two or three, and a house of twelve or more drawn bright because it laps the
board.

The C<+> marks come from walking the sow rather than from diffing two boards, so
a hand of twelve or more shows the origin staying empty while the hand goes past
it. That is the one rule in Oware that a player will otherwise be certain is a
bug, and here it is visible in the cell rather than only in a sentence.

=head2 A move is chosen with the arrow keys, and the preview is the result

On a terminal with L<Term::ReadKey> installed, the legal moves are listed under
the board and the up and down keys walk them. Return sows the one under the
cursor, a house letter jumps to that house, C<v> shows the position as it
stands, C<u> takes back your last move and the reply to it, C<r> plays them
again, C<?> prints the rules, C<t> goes back to typing and C<q> stops. Off a
terminal, or without L<Term::ReadKey>, the moves are typed out as before, and
C<--no-pick> asks for that on purpose.

The keys are read by L<Game::Terminal::Kit::Keys> and the list is a
L<Game::Terminal::Kit::Picker>, the same as in this author's other terminal
games, so that two of them reading the same keyboard do not disagree about what
Home is. The rows are numbered and a digit jumps to that row.

B<The board above the list is the position the move would produce.> That is
where this parts company with the Checkers picker, which highlights the squares
a jump passes through. A checkers square holds a piece or nothing, so a
highlight is the whole story; an Oware house holds a B<number>, and the first
version of this did it the Checkers way with the result that the house under
the cursor read C<- 1> for a house the move had just emptied, and a capture drew
C<x> over seeds that were still sitting there. Previewing the result instead
means a capture shows the store going up and the status line shows the seeds
leaving the board, which is the question a player is actually asking.

The cost of a full-screen picker is that B<the opponent's move scrolls away>,
and that was a real bug in the first draft: the narration printed when the bot
moved was gone by the time there was anything to choose, so the player answered
a move they never read. The last move is recorded whether or not it was printed
and is reprinted on every frame, in the past tense, and C<v> puts its marks back
on the live board.

=head2 The board is drawn every ply, not every round

A human move and a bot reply are two changes, and drawing once after both of
them leaves the player diffing a grid of twelve numbers to work out which half
of it was their own doing. Each ply draws, so a move and its answer are two
pictures.

=head2 --ascii is a real second table

C<$GLYPH{ascii}> is C<+ - |> and a full stop for a seed, against box drawing and
a bullet for the wide form. The first version of this module shipped two
identical tables, so C<--ascii> was a flag that changed nothing; there is now a
difference to see and F<t/20-terminal.t> asserts it.

B<This file is not under C<use utf8>>, so the wide glyphs are byte strings.
Every cell is padded from a count the caller already holds rather than from
C<length>, and nothing built from a glyph reaches C<sprintf>'s C<%Ns>. A board
padded by byte count shears by two columns per seed on a UTF-8 terminal and by
none in the C locale, which is a bug that passes every test run on the machine
that wrote it.

=head2 Four moments have to be said in words as well

Oware's failure mode on a terminal is that the board changes in ways the player
cannot account for, so each of these gets a sentence rather than being left to
be inferred:

=over

=item *

B<a forfeited slam>. A capturing move captures nothing. Unexplained, that is a
bug report.

=item *

B<a sow of twelve or more>, which skipped its own house on the way past, so the
counts do not add up by eye and the player will count them again.

=item *

B<the feeding rule>, when it has pruned the move list. The refusal message
exists, but a player who never tries the illegal move never sees it.

=item *

B<the cycle ending>, named as a house rule with the count that triggered it,
because a game ending on a rule no book contains has to say so. C<quiet> does
B<not> silence that paragraph: it is not narration, and a terse run of this
program must not imply a book says what it just did.

=back

The failed-feed ending is a fifth: a seat that cannot move takes its own seeds,
which reads backwards to anybody who knows chess.

=head2 quiet never silences the result

C<quiet> drops the banner, the narration and the board. It does not drop the
line saying who won, which is the one thing a run of this program always has to
produce, and the first version of this module dropped that too.

=head1 PROPERTIES

=head2 in

The handle to read from. Defaults to C<STDIN>.

=head2 out

The handle to write to. Defaults to C<STDOUT>.

=head2 level

The bot's level, 1 to 5.

=head2 variant

C<abapa> or C<awari>.

=head2 seat

Which seat the human plays, C<p1> or C<p2>.

=head2 seed

Passed to the game and, with a suffix, to the bot.

=head2 quiet

Suppress the banner, the narration and the board. Not the result, and not the
cycle rule's disclaimer.

=head2 ascii

Plain box drawing and a full stop for a seed.

=head2 game

The L<Game::Oware> being played. Built by C<BUILD> unless one is supplied, which
is how the suite starts from a constructed position.

=head2 bot

The L<Game::Oware::Bot> playing the other seat.

=head2 keysource

A coderef called for each character and returning it, or C<undef> for none,
used in place of L<Term::ReadKey>:

    $terminal->keysource(sub { shift @character });

That is how F<t/22-pick.t> drives the whole key loop with no terminal, no pipe
and no L<Term::ReadKey> installed. A key loop with no such seam does not get
tested, it gets asserted about in POD.

=head2 pending

Characters read and given back, which is how an escape that turns out not to
open a sequence does not eat the keystroke behind it.

=head2 keyboard

The L<Game::Terminal::Kit::Keys> the keys and the typed lines are read through,
built from L</in>, L</keysource> and L</pending> unless one is given, and kept
in step with those three when they are set later.

=head2 screen

The L<Game::Terminal::Kit::Screen> the game is printed through, built from
L</out>, L</interactive>, L</ansi> and L</ascii> unless one is given, and kept
in step with the first three.

=head2 log

A L<Game::Terminal::Kit::Log> holding the last two plies, oldest first, each as
the lines that narrate it in the past tense, and whatever the picker has to say
under the list: the rules, a house that cannot be played, a key that did
nothing. A ply is recorded whether or not it was narrated: the picker redraws
the screen on every keystroke, so this is the only surviving copy of the round.

=head2 last_move

The L<Game::Oware::Move> played last, by either seat. Its marks are the ones
C<v> puts on the board as it stands. Undef after a take back or a play again.

=head2 history

The L<Game::Terminal::Kit::History> the turns are kept in, as the game's
text. A turn is kept each time the move passes to you, and when the game ends;
the bot's opening, when it moves first, is never a turn to take back.
L</start> begins it again.

=head2 Saving, carrying on, and watching again

C<S>, or the typed C<save>, writes the game to a file: the game itself, every
turn that could be taken back or played again, and the level, the variant, your seat and the seed it is played
with. On the keys it asks where, with the file already typed. The file is the one given by C<--save>, or the one the game
was carried on from or last saved to, or F<oware.save>; C<save FILE> typed
writes that file. Nothing is written unless it is asked for.

C<oware --resume FILE> carries a saved game on as it was left: a turn played
before it was saved can still be taken back, and the settings are the ones it
was saved with unless the command line gives others. C<oware --replay FILE>
shows it a turn at a time from the first: the arrow keys step, space plays
the turns on their own, and enter carries the game on from the turn shown,
with the turns after it there to play again. Off a terminal every turn is
written out in turn, and the replay returns 0. A file that cannot be read,
or is a save of another game, is refused with exit status 2.

The file is L<Game::Terminal::Kit::Save>'s.

=head1 METHODS

=head2 ansi

Whether to emit escapes. C<NO_COLOR> wins over everything; an explicit C<ansi>
option beats the tty check; otherwise it follows whether C<out> is a terminal.

=head2 progress

Whether to print the transient "thinking" line while the bot searches. An
explicit C<progress> option beats the tty check; otherwise it follows whether
C<out> is a terminal, and C<quiet> turns it off outright.

It is gated on being interactive rather than on C<ansi>, for two reasons: level
5 can spend several seconds on one move and a dead screen is the worst thing
this program does, while a line that is erased with a carriage return has no
business in a file. Gating it on C<ansi> instead would also put it in a coloured
run and not a plain one, which is exactly the difference the suite forbids.

=head2 interactive

Whether C<out> is something a player is looking at. An explicit C<interactive>
option beats the tty check. It gates drawing a frame over the last one and, by
default,
L</progress>.

=head2 picking

Whether a move is chosen with the keys rather than typed. Settable, because the
C<t> key and the C<type> command turn it off for the rest of the game and
C<pick> turns it back on. Unset, it follows L</keys_available>; C<quiet> turns
it off outright, there being no board to put a cursor on.

=head2 keys_available

Whether there is anything to read keys with: true when L</keysource> is set, or
when C<in> is a terminal and L<Term::ReadKey> can be loaded.

=head2 raw

Whether the terminal is being read a key at a time: true between L</enter_raw>
and L</leave_raw>.

=head2 enter_raw

Starts reading the terminal a key at a time and returns the object, or C<undef>
if it cannot. An interrupt stays an interrupt rather than becoming a key.

=head2 leave_raw

Puts it back. L</run> does this on every way out, a signal included, because a
program that dies while reading a key at a time leaves the shell it came from
with no echo.

=head2 read_key

One keystroke, as L<Game::Terminal::Kit::Keys/read_key> names it. A character
comes back as itself; an escape sequence comes back as C<up>, C<down>, C<home>
and so on, and a control character as C<enter>, C<tab>, C<backspace>,
C<interrupt> or C<eof>. So a name is always longer than one character and a key
never collides with one.

=head2 pick

Draws the board, the option list and the cursor, and reads keys until something
is played or the player stops. Returns 1 if a move was made and 0 if not, the
same contract as the typed turn, and hands over to the typed turn if the keys
turn out not to be available after all.

=head2 preview

    my ($board, $move) = $terminal->preview($house);

What sowing a house would do, resolved against the live position and never
played. The board is a new fourteen cells and the game is untouched.

=head2 describe

One line on what sowing a house would do: how many seeds, whether it laps the
board, what it captures, and whether the capture would be forfeited.

=head2 picker

    my $picker = $terminal->picker($legal, $at);

The L<Game::Terminal::Kit::Picker> for a list of houses: a row for each with
its letter and what sowing it would do, the cursor on the first or on the index
given. Not windowed, because six is the most there can ever be. The house
letters, C<v>, C<u>, C<r>, C<?>, C<t> and C<:> are keys it hands back to the
game.

=head2 choice_lines

    my @lines = $terminal->choice_lines($legal, $at);

The option list, one numbered line per legal move, with the one under the
cursor marked.

=head2 legend

The keys, as lines to print under the list.

=head2 rows_for

The house indices of the top and bottom rows, from a seat's point of view.

=head2 marks_for

    my $marks = $terminal->marks_for($move);

What a L<Game::Oware::Move> did, as a hashref of house index to mark character.
Built by walking the sow, so it is the move's own account of itself rather than
a diff of two positions.

=head2 board_text

    my @lines = $terminal->board_text($game, $seat, $marks);
    my @lines = $terminal->board_text($board, $seat, $marks);

The board as nine lines, from a seat's point of view. C<$marks> is optional and
comes from L</marks_for>.

A L<Game::Oware> or a bare fourteen cells, because the picker draws a position
no game has been in: the one a candidate move would produce.

=head2 status_text

One line: the seeds still in play, and what wins. Seeds in a house belong to
nobody, so the difference between the stores and the board is worth a number.
Takes a game or a board, for the same reason.

=head2 command

One line of input as an instruction: C<quit>, C<help>, C<board>, C<pick>,
C<type>, C<undo>, C<redo>, C<again> for an empty line, or the text itself.
C<undo> takes back your last move and the reply to it, and C<redo> plays them
again.

B<There is no single-letter shortcut for C<board>.> C<b> and C<B> are houses,
and the first draft of this module accepted C<b> as the command, so typing a
perfectly ordinary move redrew the board instead of playing it. C<q> and C<h>
are safe because no house is called either.

=head2 options

    my $fields = Game::Oware::Terminal->options;

The options a person would set before a game, in the order a launcher shows
them. Each is a hash reference with a C<name>, a C<type> and a C<help>, and
C<min> and C<max> or C<choices> where the type has them. A new list is
returned each time.

=over 4

=item C<level>

A whole number from 1 to 5: bot level.

=item C<seat>

One of C<p1>, C<p2>: the seat you play.

=item C<variant>

One of C<abapa>, C<awari>: the rules.

=item C<seed>

Text: so a game can be replayed.

=back

=head2 run

	exit Game::Oware::Terminal->run(@ARGV);

The whole command line program as a class method: parses the options
F<bin/oware> documents, builds the terminal, plays, and returns the exit status
rather than calling C<exit>: C<0> if you won, drew or quit, C<1> if you lost,
C<2> for a bad option, a leftover word or a refused value, with the reason on
C<STDERR>. C<--help> and C<--version> print to C<STDOUT> and return C<0>.
Options are read from the arguments passed in, never from C<@ARGV>, and the
Getopt configuration the parse needs is restored before it returns. Signal
handlers are local to the call and the terminal is given back on every way
out, so a launcher such as L<Game::Terminal> can call it in its own process
and carry on afterwards. Colour is off under C<NO_COLOR> as well as off a
terminal.

=head2 start

Plays the game and returns its L<Game::Oware::Result>, or C<undef> if the player
quit.

=head2 person_turn

Called by L</start> when the turn passes to you, and when the game ends: keeps
the game in L</history> as a turn.

=head2 take_back

The C<undo> command and the C<u> key: your last move and every reply to it.
Says so, and returns 1; with nothing to take back, says that and returns 0.

=head2 play_again

The C<redo> command and the C<r> key: the turn L</take_back> took back, played
again. Returns 1, or 0 when there is nothing to play again.

=head2 swap

    $terminal->swap($game);

Puts another game in place of this one, and forgets the last move and the
plies the picker reprints.

=head2 notify

    $terminal->notify($line);

A line under the picker's list while the keys are read one at a time, and
printed otherwise.

=head1 SEE ALSO

L<Game::Oware>, L<Game::Oware::Bot>, L<Game::Oware::Notation>

=head2 save

    my $said = $terminal->save($file);
    my $said = $terminal->save;

Writes the game, with its history and settings, to the file given or to
L</save_default>, as a L<Game::Terminal::Kit::Save>. Returns the sentence
that says where it went, or why it did not.

=head2 save_file

The file C<S> and C<save> write to before the game has been saved anywhere
else: C<--save>.

=head2 save_default

The file a save with no file goes to: the one last saved to or carried on
from, or L</save_file>, or F<oware.save>.

=head2 settings

What a save keeps of how the game is played, as a hash of the level, the variant, your seat and the seed.

=head2 read_save

    my ($save, $why) = Game::Oware::Terminal->read_save($file);

A L<Game::Terminal::Kit::Save> of oware from a file, or undef and a sentence
saying why not.

=head2 replay_lines

    my @lines = $terminal->replay_lines($game);

The board of a game, for C<--replay> to draw.


=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under the Artistic License 2.0.

=cut
