package Rocket::Touchdown::CLI;

use 5.014;
use strict;
use warnings;

use Getopt::Long ();
use Game::Terminal::Kit::Form ();
use Game::Terminal::Kit::Keys ();
use Game::Terminal::Kit::Run ();
use Game::Terminal::Kit::Screen ();
use Game::Terminal::Kit::Ticker ();
use Rocket::Touchdown::CLI::Craft ();
use Rocket::Touchdown::CLI::Panel ();
use Rocket::Touchdown::CLI::Raster ();
use Rocket::Touchdown::CLI::Scene ();
use Rocket::Touchdown::Record ();
use Rocket::Touchdown::Session ();
use Rocket::Touchdown::View ();

our $VERSION = '0.03';

use constant SIDE      => 32;           # columns for the gauges
use constant LEAST     => (64, 20);     # the least window
use constant WORDS     => 6;            # rows for what is said
use constant VTE       => 6200;         # the first of them to draw sixths itself
use constant WIND_STEP => 2;
use constant KICK      => 20;
use constant STICK     => 2;            # degrees
use constant THRUST    => 0.05;
use constant TURN      => 0.15;         # radians

my @RATES = (0.25, 0.5, 1, 2, 4, 8);

my @SETTINGS = Rocket::Touchdown::Flight->settings(dimensions => 3);
my @VEHICLES = map { $_->{name} } Rocket::Touchdown::vehicles();

# ---- the command line -------------------------------------------------------

sub run {
    my ($class, @argv) = @_;
    my $self = eval { $class->from_argv(@argv) };
    if (!$self) {
        print STDERR 'touchdown: ', Rocket::Touchdown::plainly($@), "\n";
        return 2;
    }
    my $asked = $self->{option};
    if ($asked->{help}) {
        print { $self->{out} } $class->usage;
        return 0;
    }
    if ($asked->{version}) {
        print { $self->{out} } "touchdown $VERSION\n";
        return 0;
    }
    my $status = eval { $self->_go };
    if (!defined $status) {
        print STDERR 'touchdown: ', Rocket::Touchdown::plainly($@), "\n";
        return 2;
    }
    return $status;
}

sub from_argv {
    my ($class, @argv) = @_;
    my %option = (rate => 1);
    my @wrong;
    {
        local $SIG{__WARN__} = sub { push @wrong, @_ };
        my $parser = Getopt::Long::Parser->new(config => [qw/no_ignore_case no_auto_abbrev/]);
        local @ARGV = @argv;
        $parser->getoptions(\%option,
            'seed=s', 'vehicle=s', '3d', (map { "$_->{name}=s" } @SETTINGS),
            'replay=s', 'link=s', 'verify=s', 'save=s', 'rate=s',
            'headless', 'start', 'chaos', 'ascii!', 'fine!', 'help|h', 'version|v');
        @argv = @ARGV;
    }
    push @wrong, "$argv[0] is not an option\n" if @argv;
    push @wrong, "the rate is not between 0.1 and 8\n"
        unless $option{rate} =~ m/\A[0-9]+(?:\.[0-9]+)?\z/ && $option{rate} >= 0.1 && $option{rate} <= 8;
    if (@wrong) {
        chomp $wrong[0];
        die lcfirst($wrong[0]), "\n";
    }
    return $class->new(option => \%option);
}

sub new {
    my ($class, %arg) = @_;
    my $option = $arg{option} || {};
    return bless {
        option => $option,
        out    => $arg{out} || \*STDOUT,
        keys   => $arg{keys},
        screen => $arg{screen},
        ticker => $arg{ticker},
        rate   => $option->{rate} || 1,
        paused => 0,
        note   => '',
    }, $class;
}

sub _given {
    my ($self) = @_;
    my $option = $self->{option};
    return (($option->{'3d'} ? (dimensions => 3) : ()),
        map { defined $option->{$_} ? ($_ => $option->{$_}) : () } 'seed', 'vehicle', map { $_->{name} } @SETTINGS);
}

sub _record {
    my ($self) = @_;
    my $option = $self->{option};
    return Rocket::Touchdown::Record->load($option->{replay}) if defined $option->{replay};
    return Rocket::Touchdown::Record->from_link($option->{link}) if defined $option->{link};
    return;
}

sub _go {
    my ($self) = @_;
    my $option = $self->{option};
    if (defined $option->{verify}) {
        my ($good, $says) = Rocket::Touchdown::Record->load($option->{verify})->verify;
        print { $self->{out} } $good ? "the same flight: $says\n" : "not the same flight: $says\n";
        return $good ? 0 : 1;
    }
    my $record = $self->_record;
    $self->{session} = Rocket::Touchdown::Session->new($record ? (record => $record)
                                                                 : ($self->_given, chaos => $option->{chaos}));
    return $self->headless if $option->{headless};
    $self->{keys}   = Game::Terminal::Kit::Keys->new unless $self->{keys};
    $self->{screen} = Game::Terminal::Kit::Screen->new(ascii => $self->_ascii) unless $self->{screen};
    $self->{ticker} = Game::Terminal::Kit::Ticker->new unless $self->{ticker};
    if (!$self->{keys}->keys_available || !$self->{screen}->interactive) {
        print { $self->{out} } "no terminal to watch it in, so this is how it went\n";
        return $self->headless;
    }
    my $small = $self->{screen}->too_small(LEAST);
    die "$small\n" if $small;
    $self->{screen}->utf8->flush_on;
    return Game::Terminal::Kit::Run::guard(sub { $self->watch }, $self->{keys}, $self->{screen});
}

# As asked, or as the locale says.
sub _ascii {
    my ($self) = @_;
    my $asked = $self->{option}{ascii};
    return $asked ? 1 : 0 if defined $asked;
    my ($locale) = grep { defined && length } @ENV{qw/LC_ALL LC_CTYPE LANG/};
    return ($locale // '') =~ m/utf-?8/i ? 0 : 1;
}

# Sixths of a character came late to Unicode. The terminals that draw them for
# themselves are known by what they put in the environment; in any other it is up
# to the font, which may not have them.
sub _fine {
    my ($self) = @_;
    my $asked = $self->{option}{fine};
    return $asked ? 1 : 0 if defined $asked;
    return 1 if grep { defined && length } @ENV{qw/KITTY_WINDOW_ID WEZTERM_PANE ALACRITTY_WINDOW_ID WT_SESSION GHOSTTY_RESOURCES_DIR/};
    return 1 if ($ENV{VTE_VERSION} // 0) =~ m/\A[0-9]+\z/ && ($ENV{VTE_VERSION} // 0) >= VTE;
    return ($ENV{TERM} // '') =~ m/\Afoot/ ? 1 : 0;
}

# ---- with nobody watching ---------------------------------------------------

sub headless {
    my ($self) = @_;
    my $session = $self->{session};
    my $view = Rocket::Touchdown::View->new(flight => $session->flight);
    1 while $session->advance;
    $view->update;
    my $flight = $session->flight;
    print { $self->{out} }
        sprintf("seed %s: %s\n", $flight->seed, $view->says),
        sprintf("%d frames, %.1f s, hash %s\n", $flight->frame, $flight->time, $flight->hash),
        $session->record->link, "\n";
    $self->_save($self->{option}{save}) if defined $self->{option}{save};
    return $flight->outcome eq 'landed' ? 0 : 1;
}

sub _save {
    my ($self, $file) = @_;
    $file = sprintf 'touchdown-%s.flight', $self->{session}->flight->seed unless defined $file;
    $self->{session}->record->save($file);
    $self->{note} = "saved $file";
    return;
}

# ---- watching ---------------------------------------------------------------

sub watch {
    my ($self) = @_;
    my ($keys, $screen, $ticker) = @{$self}{qw/keys screen ticker/};
    $keys->enter_raw or die "no keys here\n";
    $screen->hide_cursor;
    local $SIG{HUP} = sub { $self->{done} = 1 };        # the terminal has gone
    if ($self->{option}{start}) {
        return 0 unless $self->_form;
    }
    $self->_open;
    $ticker->start($self->_period);
    until ($self->{done}) {
        if (!$ticker->due) {
            my $key = $keys->read_key($ticker->remaining);
            $self->press($key) if defined $key;
            next;
        }
        $self->_tick;
        $ticker->tick($self->_period);
        $self->draw;
        my $key = $keys->read_key(0);
        $self->press($key) if defined $key;
    }
    $self->_save($self->{option}{save}) if defined $self->{option}{save};
    return $self->{session}->flight->outcome eq 'landed' ? 0 : 1;
}

# A picture is 1/32 s and so is a frame. Faster than life is more frames to the
# picture; slower is a longer picture.
sub _period {
    my ($self) = @_;
    return $self->{rate} < 1 ? 1 / 32 / $self->{rate} : 1 / 32;
}

sub _tick {
    my ($self) = @_;
    return if $self->{paused} && !$self->{step};
    my $frames = $self->{step} ? 1 : $self->{rate} < 1 ? 1 : $self->{rate};
    $self->{step} = 0;
    for (1 .. $frames) {
        last unless $self->{session}->advance;
        $self->{view}->update;
    }
    return;
}

# Most wanted first: those that do not fit are not shown.
my @KEYS = (
    [ 'arrows' => 'wind' ], [ 'g h' => 'gust' ], [ '1-' => 'engine out' ], [ 'm' => 'fly it' ], [ 'space' => 'pause' ], [ 'q' => 'quit' ],
    [ '+ -' => 'speed' ], [ 'r' => 'again' ], [ 'n' => 'next' ], [ 'f' => 'start' ], [ 'j' => 'gimbal' ], [ 'v' => 'throttle' ],
    [ 'x' => 'vehicle' ], [ 'd' => '2D/3D' ], [ '0' => 'mend' ], [ 'b' => 'gusty' ], [ 's' => 'save' ], [ '.' => 'step' ],
);

# Pictures to fit the window, and all of it to be drawn.
sub _open {
    my ($self) = @_;
    my $screen = $self->{screen};
    my ($columns, $rows) = $screen->size;
    my $depth = $screen->depth || 0;
    my @plain = (plain => $depth ? 0 : 1);
    $self->{size} = "$columns $rows";
    my $raster = $self->{raster} = Rocket::Touchdown::CLI::Raster->new(
        columns => $columns, rows => $rows, depth => $depth, ascii => $screen->ascii, fine => $self->_fine);
    my $panel = $self->{panel} = Rocket::Touchdown::CLI::Panel->new(raster => $raster, columns => SIDE, @plain);

    my $wide = $columns - SIDE;
    my $strip = $self->{strip} = $rows < 30 ? 3 : 4;
    my $scene = $self->{scene} = Rocket::Touchdown::CLI::Scene->new(
        raster => $raster, column => 0, row => 1, columns => $wide, rows => $rows - 2 - $strip, @plain,
        space => $self->{session}->flight->dimensions == 3);
    $scene->turn($self->{turn} - $scene->turn) if defined $self->{turn};
    my $left = $rows - 2 - WORDS;
    $self->{tall} = $left >= 30;                                # a gauge on two rows
    my $from = 1 + ($self->{tall} ? 16 : 8) + WORDS;
    my $close = $rows - 1 - $from;
    $self->{close} = $close < 7 ? undef : Rocket::Touchdown::CLI::Scene->new(
        raster => $raster, column => $wide + 2, row => $from, columns => SIDE - 3, rows => $close, @plain,
        space => $self->{session}->flight->dimensions == 3);
    $self->_turn(0);

    my $engines = $self->_constants->{engines};
    $panel->backdrop->legend(map { [ $_->[0] eq '1-' ? ($engines > 1 ? "1-$engines" : 1) : $_->[0], $_->[1] ] } @KEYS);
    $scene->backdrop;
    $raster->keep;
    $self->{view} = Rocket::Touchdown::View->new(flight => $self->{session}->flight) unless $self->{view};
    $screen->clear;
    return;
}

my %PRESS = (
    q           => sub { $_[0]{done} = 1 },
    escape      => sub { $_[0]{done} = 1 },
    interrupt   => sub { $_[0]{done} = 1 },
    eof         => sub { $_[0]{done} = 1 },
    ' '         => sub { $_[0]{paused} = !$_[0]{paused}; $_[0]{note} = $_[0]{paused} ? 'paused' : '' },
    '.'         => sub { $_[0]{paused} = $_[0]{step} = 1; $_[0]{note} = 'paused' },
    '+'         => sub { $_[0]->_faster(1) },
    '='         => sub { $_[0]->_faster(1) },
    '-'         => sub { $_[0]->_faster(-1) },
    left        => sub { $_[0]->_by_hand ? $_[0]->_stick(-1) : $_[0]->_wind(-1) },
    right       => sub { $_[0]->_by_hand ? $_[0]->_stick(1) : $_[0]->_wind(1) },
    up          => sub { $_[0]->_along(1) },
    down        => sub { $_[0]->_along(-1) },
    a           => sub { $_[0]->_by_hand && $_[0]->_thrust(1) },
    z           => sub { $_[0]->_by_hand && $_[0]->_thrust(-1) },
    '['         => sub { $_[0]->_wind(-1) },
    ']'         => sub { $_[0]->_wind(1) },
    (map { my $n = $_; ($n => sub { $_[0]->_engine($n) }) } 1 .. 9),
    0           => sub { $_[0]->_put(engine => 0, 'the engines are back') },
    j           => sub { $_[0]->_flip('gimbal', 'jammed', 'the gimbal is jammed', 'the gimbal is free') },
    v           => sub { $_[0]->_flip('valve', 'stuck', 'the throttle is stuck', 'the throttle is free') },
    m           => sub { $_[0]->_flip('manual', 'manual', 'it is in your hands: arrows', 'the guidance has it') },
    g           => sub { $_[0]->_put(kick => -(KICK), 'a gust from the right') },
    h           => sub { $_[0]->_put(kick => KICK, 'a gust from the left') },
    y           => sub { $_[0]->_space && $_[0]->_put(crosskick => KICK, 'a gust from the front') },
    u           => sub { $_[0]->_space && $_[0]->_put(crosskick => -(KICK), 'a gust from behind') },
    '<'         => sub { $_[0]->_turn(-1) },
    '>'         => sub { $_[0]->_turn(1) },
    x           => sub { $_[0]->_vehicle },
    d           => sub { $_[0]->_dimensions },
    b           => sub { $_[0]->_gusty },
    r           => sub { $_[0]{session}->again; $_[0]->_again('again') },
    n           => sub { $_[0]->_next_seed },
    f           => sub { $_[0]->_form and $_[0]{view}->reset($_[0]{session}->flight); $_[0]->_open },
    s           => sub { eval { $_[0]->_save($_[0]{option}{save}); 1 } or $_[0]{note} = Rocket::Touchdown::plainly($@) },
    t           => sub { $_[0]->_take_over },
);

sub press {
    my ($self, $key) = @_;
    my $does = $PRESS{$key} or return;
    $does->($self);
    return;
}

sub _faster {
    my ($self, $way) = @_;
    my ($at) = grep { $RATES[$_] == $self->{rate} } 0 .. $#RATES;
    $at = 2 unless defined $at;
    $at += $way;
    $at = 0 if $at < 0;
    $at = $#RATES if $at > $#RATES;
    $self->{rate} = $RATES[$at];
    $self->{note} = "$self->{rate} times the speed";
    return;
}

sub _put {
    my ($self, $kind, $value, $says) = @_;
    my $session = $self->{session};
    $self->{note} = $session->input($kind, $value) ? $says
                  : $session->over ? 'the flight is over'
                  : 'a replay: t takes it over';
    return;
}

sub _wind {
    my ($self, $way, $kind) = @_;
    $kind ||= 'wind';
    my $now = sprintf '%.0f', $self->{view}->state->{"${kind}_mean"} + $way * WIND_STEP;
    $now = 40 if $now > 40;
    $now = -40 if $now < -40;
    $self->_put($kind => $now, "$kind $now m/s");
    $self->{view}->update;
    return;
}

# Up and down: the throttle in the plane, and in space the other way there is.
sub _along {
    my ($self, $way) = @_;
    return $self->_by_hand ? $self->_stick($way, 'crossstick') : $self->_wind($way, 'crosswind') if $self->_space;
    $self->_thrust($way) if $self->_by_hand;
    return;
}

sub _engine {
    my ($self, $n) = @_;
    $self->_put(engine => $n, "engine $n out") if $n <= $self->_constants->{engines};
    return;
}

sub _gusty {
    my ($self) = @_;
    my $now = $self->{view}->state->{gusts};
    $now = $now < 0.25 ? 0.5 : $now < 0.75 ? 1 : 0;
    $self->_put(gusts => $now, "gusts $now");
    $self->{view}->update;
    return;
}

sub _flip {
    my ($self, $kind, $is, $on, $off) = @_;
    my $now = $self->{view}->state->{$is} ? 0 : 1;
    $self->_put($kind, $now, $now ? $on : $off);
    $self->{view}->update;
    return;
}

sub _by_hand   { return $_[0]{view}->state->{manual} }
sub _space     { return $_[0]{session}->flight->dimensions == 3 }
sub _constants { return Rocket::Touchdown::CLI::Craft->of($_[0]{session}->flight->vehicle)->constants }

# Look at it from further round.
sub _turn {
    my ($self, $way) = @_;
    $self->{turn} = $self->{scene}->turn($way * TURN);
    $self->{close}->turn($self->{turn} - $self->{close}->turn) if $self->{close};
    return;
}

# Another type of vehicle, or the other number of dimensions: the same seed, and what
# was given that still means something.
sub _vehicle {
    my ($self) = @_;
    my $flight = $self->{session}->flight;
    my ($at) = grep { $VEHICLES[$_] eq $flight->vehicle } 0 .. $#VEHICLES;
    my %given = %{ $flight->given };
    delete $given{fuel};
    return $self->_other(%given, vehicle => $VEHICLES[ ($at + 1) % @VEHICLES ], dimensions => $flight->dimensions);
}

sub _dimensions {
    my ($self) = @_;
    my $flight = $self->{session}->flight;
    my %given = %{ $flight->given };
    delete @given{ grep { m/^cross/ } keys %given };
    return $self->_other(%given, vehicle => $flight->vehicle, dimensions => 5 - $flight->dimensions);
}

sub _other {
    my ($self, %start) = @_;
    my $session = $self->{session};
    $session->restart(seed => $session->flight->seed, %start, chaos => $self->{option}{chaos});
    $self->_again(sprintf '%s in %s', $start{vehicle}, $start{dimensions} == 3 ? 'space' : 'the plane');
    $self->_open;
    return;
}

# A held key is a run of presses, and each is an input.
sub _stick {
    my ($self, $way, $kind) = @_;
    $kind ||= 'stick';
    my $lean = sprintf '%.0f', $self->{view}->state->{$kind} * 57.29577951308232 + $way * STICK;
    $lean = 20 if $lean > 20;
    $lean = -20 if $lean < -20;
    $self->_put($kind => $lean, $kind eq 'stick' ? "lean $lean" : "lean $lean away");
    $self->{view}->update;
    return;
}

sub _thrust {
    my ($self, $way) = @_;
    my $now = sprintf '%.2f', $self->{view}->state->{thrust} + $way * THRUST;
    my $least = $self->_constants->{throttle_least};
    $now = 1 if $now > 1;
    $now = $least if $now < $least;
    $self->_put(thrust => $now, sprintf 'throttle %.0f%%', $now * 100);
    $self->{view}->update;
    return;
}

sub _again {
    my ($self, $note) = @_;
    $self->{view}->reset($self->{session}->flight);
    $self->{note} = $note;
    return;
}

sub _next_seed {
    my ($self) = @_;
    my $flight = $self->{session}->flight;
    my $seed = $flight->seed + 1;
    $self->{session}->restart(seed => $seed, vehicle => $flight->vehicle, dimensions => $flight->dimensions,
        %{ $flight->given }, chaos => $self->{option}{chaos});
    $self->_again("seed $seed");
    return;
}

sub _take_over {
    my ($self) = @_;
    if (!$self->{session}->replaying) {
        $self->{note} = 'it is yours already';
        return;
    }
    $self->{session}->take_over;
    $self->{note} = 'taken over';
    return;
}

# The start, on a form. False when it was left without one.
sub _form {
    my ($self) = @_;
    my $flight = $self->{session}->flight;
    my @kind = (vehicle => $flight->vehicle, dimensions => $flight->dimensions);
    my %value = (seed => $flight->seed, @kind, %{ $flight->given });
    my $form = Game::Terminal::Kit::Form->new(
        title  => 'Where it starts',
        action => 'Fly',
        extra  => 0,
        screen => $self->{screen},
        values => \%value,
        fields => [
            { name => 'seed', type => 'int', min => 0, max => 999_999_999, help => 'the gusts, and all that is not set' },
            { name => 'vehicle', type => 'enum', choices => \@VEHICLES, help => 'what flies' },
            { name => 'dimensions', type => 'enum', choices => [ 2, 3 ], help => 'in the plane, or in space' },
            map { {
                name => $_->{name}, help => join(', ', grep { length } @{$_}{qw/help unit/}),
                $_->{unit} ? (type => 'int', min => $_->{min}, max => $_->{max})
                           : (type => 'enum', choices => [qw/0 0.25 0.5 0.75 1/]),
            } } Rocket::Touchdown::Flight->settings(@kind),
        ],
    );
    $self->{screen}->clear;
    my ($event) = $form->run($self->{keys}, $self->{screen});
    return 0 if $event ne 'chosen';
    delete @value{ grep { m/^cross/ } keys %value } if $value{dimensions} == 2;
    my $fly = eval { $self->{session}->restart(%value, chaos => $self->{option}{chaos}) };
    $self->{note} = $fly ? 'seed ' . $self->{session}->flight->seed : Rocket::Touchdown::plainly($@);
    return 1;
}

# ---- the frame --------------------------------------------------------------

my %TONE = (landed => 'good', missed => 'note', flying => 'text');

sub draw {
    my ($self) = @_;
    my ($screen, $session) = @{$self}{qw/screen session/};
    my ($columns, $rows) = $screen->size;
    $self->_open if "$columns $rows" ne $self->{size};
    my ($raster, $scene, $panel, $view) = @{$self}{qw/raster scene panel view/};
    my $outcome = $view->state->{outcome};
    $raster->back;
    $scene->draw($view);
    $panel->strip($view, $rows - 1 - $self->{strip}, $self->{strip}, $columns - SIDE);
    $panel->header($self->_title, sprintf('T+ %.1f s', $session->flight->time), $self->_mode);
    my $row = $panel->gauges($view, 1, $self->{tall});
    $row = $panel->says($row, 4, $view->says, $TONE{$outcome} // 'bad');
    $row = $panel->says($row, 1, join(', ', $view->faults), 'bad');
    $row = $panel->says($row, 1, $self->{note}, 'note');
    $self->{close}->draw_close($view) if $self->{close};
    $screen->draw($raster->changes);
    return;
}

sub _title {
    my ($self) = @_;
    my $flight = $self->{session}->flight;
    return join '  ', 'seed ' . $flight->seed, $flight->vehicle, $flight->dimensions == 3 ? '3D' : ();
}

# Who flies, and how fast it goes.
sub _mode {
    my ($self) = @_;
    return ('PAUSED', 'note') if $self->{paused};
    return ('REPLAY', 'key') if $self->{session}->replaying;
    return ('BY HAND', 'note') if $self->_by_hand;
    return ("x $self->{rate}", 'good');
}

sub usage {
    my $settings = join '', map {
        sprintf "  --%-14s %s%s, %s to %s%s\n", "$_->{name}=N", $_->{help}, $_->{unit} ? " ($_->{unit})" : '',
            $_->{min}, $_->{max}, $_->{name} =~ m/^cross/ ? '; in 3D' : '';
    } grep { $_->{name} ne 'fuel' } @SETTINGS;
    my $vehicles = join '', map { sprintf "    %-12s %s\n", @{$_}{qw/name says/} } Rocket::Touchdown::vehicles();
    return <<"END";
usage: touchdown [options]

Watch a vehicle land itself.

  --seed=N         which flight; it picks the gusts and whatever is not given
  --vehicle=NAME   what flies:
$vehicles  --3d             in three dimensions
$settings  --fuel=N         fuel left (kg), as much as the vehicle holds
  --start          set the start on a form first
  --rate=N         times the speed: 0.25, 0.5, 1, 2, 4 or 8
  --save=FILE      save the flight there when it is over
  --replay=FILE    watch a saved flight again
  --link=LINK      watch a shared one
  --verify=FILE    fly a saved flight again and say whether it is the same
  --chaos          lose an engine on the way
  --headless       fly it without showing it and say how it went
  --ascii          no characters beyond ASCII; --no-ascii for them all
  --fine           blocks of a sixth of a character; --no-fine for none finer
                   than a quarter
  --help, --version

While it flies: left and right turn the wind, g and h are a gust from either
side, b how gusty it is. 1 to 9 put an engine out and 0 has them back, j jams
the gimbal, v the throttle. m takes the stick, or hands it back: left and right
then lean it, up and down are the throttle, and [ and ] the wind. x is another
vehicle, d the other number of dimensions. In three, up and down are the wind
the other way, y and u a gust that way, < and > look at it from further round;
by hand up and down lean it, and a and z are the throttle. space pauses, . is
one frame, + and - the speed, r again, n the next seed, f the start, s saves, t
takes over a replay, q stops.
END
}

1;

__END__

=head1 NAME

Rocket::Touchdown::CLI - the demonstration in a terminal

=head1 VERSION

Version 0.03

=head1 SYNOPSIS

    use Rocket::Touchdown::CLI;

    exit(Rocket::Touchdown::CLI->run(@ARGV));

=head1 DESCRIPTION

What L<touchdown> is. A booster comes down and lands itself: the whole descent
and the plan ahead of it on the left, drawn by L<Rocket::Touchdown::CLI::Scene>,
with how hard the engines work under it, and gauges and the vehicle close up on
the right, by L<Rocket::Touchdown::CLI::Panel>. L<Game::Terminal::Kit> has the
terminal, its keys and the time. The viewer can turn the wind, blow a gust at it,
break it or fly it; the keys are in L<touchdown>.

It draws thirty two pictures a second and flies a frame for each. A terminal
too slow for that has fewer pictures, not other frames: what is drawn has no
part in what is flown.

Without a terminal, or with C<--headless>, the flight is flown and what came of
it is printed.

=head1 CONSTANTS

=head2 SIDE

=head2 LEAST

=head2 WORDS

=head2 VTE

=head2 WIND_STEP

=head2 KICK

=head2 STICK

=head2 THRUST

=head2 TURN

The columns the gauges have; the least window; the rows for what is said; the
first VTE that draws the sixths of a character itself; and how much a key turns the
wind, how hard a gust blows, how far a key moves the stick and the throttle, and how far round
it looks from.

=head1 METHODS

=head2 run

    my $status = Rocket::Touchdown::CLI->run(@argv);

A command line, from beginning to end. Returns the status to exit with: 0 when
the booster landed or what was asked was done, 1 when it did not land or a
record was not verified, 2 for a command line that was wrong. Errors go to
C<STDERR> as one sentence.

=head2 new

    my $cli = Rocket::Touchdown::CLI->new(
        option => { seed => 3 }, out => $handle,
        keys => $keys, screen => $screen, ticker => $ticker);

The same with the options already read, and whatever a test wants in place of
the terminal: a L<Game::Terminal::Kit::Keys>, a L<Game::Terminal::Kit::Screen>,
a L<Game::Terminal::Kit::Ticker>.

=head2 from_argv

The object for a command line. Dies with a sentence for one that is wrong.

=head2 headless

Fly the flight there is and print what came of it. Returns the status.

=head2 watch

Show the flight until the viewer stops. Returns the status.

=head2 press

    $cli->press('left');

What a key does, by the name L<Game::Terminal::Kit::Keys> gives it. A key that
does nothing does nothing.

=head2 draw

Draw the flight as it is now.

=head2 usage

What C<--help> prints.

=head1 SEE ALSO

L<touchdown>, L<Rocket::Touchdown::View>, L<Game::Terminal::Kit>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
