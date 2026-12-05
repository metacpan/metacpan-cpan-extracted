package App::AnteREPL::Game;

use strict;
use warnings;
use Time::HiRes ();

our $VERSION = '0.03';
our $registration;
my $monotonic = eval { Time::HiRes::CLOCK_MONOTONIC() };

sub _now {
    return defined $monotonic ? Time::HiRes::clock_gettime($monotonic) : Time::HiRes::time();
}

sub start {
    my ($class, %game) = @_;
    die "Start a game from a numbered RUN listing.\n" unless $registration;
    die "Only one game can start per RUN.\n" if @$registration;
    die "A game needs tick and draw callbacks.\n"
        unless ref($game{tick}) eq 'CODE' && ref($game{draw}) eq 'CODE';
    for my $axis (qw(width height)) {
        die "A game needs a positive integer $axis.\n"
            unless ($game{$axis} // '') =~ /\A[1-9][0-9]*\z/;
    }
    $game{legend} //= 'Ctrl-C RUN/STOP';
    push @$registration, bless \%game, $class;
    return;
}

sub play {
    my ($game, $screen) = @_;
    local $screen->{playing_game} = 1;
    local $screen->{game_frame_rows};
    local $screen->{game_frame_legend};
    my $stop;
    local $SIG{INT} = sub { $stop = 1 };
    my $interval = 1 / 20;
    my $deadline = _now();
    my ($too_small, $waiting, @keys);
    # Use one logical tile per 2x2 dots or more, with whole cells horizontally.
    # One additional row goes to the HUD.
    my $minimum_w = $game->{width};
    my $minimum_h = int(($game->{height} + 1) / 2) + 1;
    my $ok = eval {
        TICK: while (!$stop) {
            $screen->dimensions;
            my ($w, $h) = @{$screen}{qw(width height)};
            $waiting = 1 if $too_small && $w >= $minimum_w && $h >= $minimum_h;
            $too_small = $w < $minimum_w || $h < $minimum_h;
            if ($too_small || $waiting) {
                my $message = $too_small ? 'Resize to ' . ($minimum_w + 2) . 'x' .
                    ($minimum_h + 3) . ' terminal or larger' : 'Enter to resume';
                $screen->render([$message], $game->{legend});
            }
            elsif (_now() >= $deadline) {
                # Advance at most two ticks before presenting and checking input.
                # Only the first tick consumes the queued keys.
                for (1 .. 2) {
                    last TICK if $stop || !$game->{tick}->(\@keys);
                    @keys = ();
                    $deadline += $interval;
                    last if _now() < $deadline;
                }
                last TICK if $stop;
                my $now = _now();
                $deadline = $now + $interval if $deadline <= $now;
                my $scale_x = int($w / $game->{width});
                my $scale_y = int(2 * ($h - 1) / $game->{height});
                my $scale = $scale_x < $scale_y ? $scale_x : $scale_y;
                $scale = 2 if $scale > 2;
                my $frame = App::AnteREPL::Game::Frame->new($game->{width}, $game->{height}, $scale);
                $game->{draw}->($frame);
                $screen->render($frame->rows($w, $h), $game->{legend});
            }
            my $wait = $interval / 2;
            unless ($too_small || $waiting) {
                my $remaining = $deadline - _now();
                $wait = $remaining > 0 ? $remaining : -1 if $remaining < $wait;
            }
            last if $stop;
            my $key = $screen->key($wait);
            if ((!ref($key) && $key eq 'CANCEL') || $stop) { $stop = 1; last; }
            last if !ref($key) && ($key eq 'ESC' || $key eq 'ENDINPUT' || $key eq 'EOF');
            if ($waiting && !$too_small && !ref($key) && $key eq 'ENTER') {
                $waiting = 0;
                @keys = ();
                $deadline = _now();
            }
            next if $too_small || $waiting;
            $key = $key->[1] if ref($key) && $key->[0] eq 'TEXT';
            push @keys, $key if !ref($key) && $key ne 'NONE' && @keys < 64;
        }
        1;
    };
    my $error = $@;
    delete $screen->{last_frame};
    die $error unless $ok;
    return $stop;
}

package App::AnteREPL::Game::Frame;

use strict;
use warnings;

my @dots = ([1, 8], [2, 16], [4, 32], [64, 128]);
my $graille_available;

sub new {
    my ($class, $width, $height, $scale) = @_;
    my $rows = int(($height * $scale + 1) / 2);
    my $self = bless {
        width => $width, height => $height, cols => $width * $scale,
        rows => $rows, scale => $scale, masks => [], hud => ''
    }, $class;
    $graille_available //= eval { require Term::Graille; 1 } || 0;
    if ($graille_available) {
        $self->{canvas} = Term::Graille->new(width => 2 * $self->{cols}, height => 4 * $rows);
    }
    return $self;
}

sub tile {
    my ($self, $x, $y, $mask) = @_;
    return if $x < 0 || $x >= $self->{width} || $y < 0 || $y >= $self->{height};
    $mask //= 15;
    my $scale = $self->{scale};
    for my $dy (0 .. 2 * $scale - 1) {
        for my $dx (0 .. 2 * $scale - 1) {
            next unless $mask & (1 << (int($dy / $scale) * 2 + int($dx / $scale)));
            my ($px, $py) = ($x * 2 * $scale + $dx, $y * 2 * $scale + $dy);
            if (my $canvas = $self->{canvas}) {
                $canvas->set($px, $self->{rows} * 4 - 1 - $py);
            }
            else {
                $self->{masks}[int($py / 4)][int($px / 2)] |= $dots[$py % 4][$px % 2];
            }
        }
    }
}

sub hud { $_[0]{hud} = $_[1] }

sub graille {
    return $_[0]{canvas} // die "Install Term::Graille to use the Graille canvas.\n";
}

sub rows {
    my ($self, $width, $height) = @_;
    my $left = ' ' x int(($width - $self->{cols}) / 2);
    my @rows = ('') x int(($height - $self->{rows} - 1) / 2);
    my $hud = $self->{hud};
    $hud =~ s/[^ -~]/ /g;
    push @rows, $left . $hud;
    if (my $canvas = $self->{canvas}) {
        my @canvas_rows = split /\n/, $canvas->as_string;
        # Graille 0.10 adds a blank row above canvases sized to whole cells.
        splice @canvas_rows, 0, @canvas_rows - $self->{rows} if @canvas_rows > $self->{rows};
        for my $row (@canvas_rows) {
            $row =~ s/\e\[[0-9;]*m//g;
            $row =~ s/[^ -~\x{2800}-\x{28ff}]/ /g;
        }
        push @rows, map { $left . substr($canvas_rows[$_] // '', 0, $self->{cols}) } 0 .. $self->{rows} - 1;
    }
    else {
        for my $y (0 .. $self->{rows} - 1) {
            push @rows, $left . join '', map {
                my $mask = $self->{masks}[$y][$_] // 0;
                $mask ? chr(0x2800 + $mask) : ' ';
            } 0 .. $self->{cols} - 1;
        }
    }
    return \@rows;
}

1;
