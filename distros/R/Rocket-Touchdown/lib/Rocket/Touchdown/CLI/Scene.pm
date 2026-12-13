package Rocket::Touchdown::CLI::Scene;

use 5.014;
use strict;
use warnings;

use POSIX ();
use Rocket::Touchdown::CLI::Craft ();
use Rocket::Touchdown::CLI::Raster ();

our $VERSION = '0.03';

my ($ACROSS, $DOWN) = (Rocket::Touchdown::CLI::Raster::ACROSS, Rocket::Touchdown::CLI::Raster::DOWN);

use constant GROUND => 0.12;            # of the height, under the horizon
use constant FIELD  => 0.22;            # and in space, where there is more of it to see
use constant LEAST  => 0.27;            # of the height, that the vehicle has at least
use constant NEAR   => 84;              # metres of height, at the nearest
use constant CLOSE  => 54;              # and close up
use constant ABOVE  => 0.2;             # radians, that it is looked at from above in space
use constant INSET  => (26, 13);        # columns and rows of the view from the top

sub new {
    my ($class, %option) = @_;
    my $self = bless {
        raster => $option{raster},
        x      => $option{column} * $ACROSS, y => $option{row} * $DOWN,
        width  => $option{columns} * $ACROSS, height => $option{rows} * $DOWN,
        plain  => $option{plain} ? 1 : 0,
        space  => $option{space} ? 1 : 0,
        turn   => 0.5,
        (map { $_ => $option{$_} } qw/column row columns rows/),
    }, $class;
    my $under = int($option{rows} * ($self->{space} ? FIELD : GROUND) + 0.5);
    $under = 2 if $under < 2;
    $self->{horizon} = $self->{y} + ($option{rows} - $under) * $DOWN;
    $self->{ground} = $self->{horizon} + ($self->{space} ? int($under * $DOWN * 0.42) : 0);
    return $self;
}

# Which way it is looked at in space, as an angle round the vertical.
sub turn {
    my ($self, $by) = @_;
    $self->{turn} += $by if defined $by;
    return $self->{turn};
}

# ---- where things are -------------------------------------------------------

# A direction in the world, as how far that is across the picture and up it.
sub _seen {
    my ($self, $x, $z, $y) = @_;
    my $camera = $self->{camera};
    return ($x, $z) if !$self->{space};
    return ($x * $camera->{ca} + $y * $camera->{sa},
            $z * $camera->{ce} + ($y * $camera->{ca} - $x * $camera->{sa}) * $camera->{se});
}

sub _spot {
    my ($self, $x, $z, $y) = @_;
    my $camera = $self->{camera};
    my ($across, $up) = $self->_seen($x, $z, $y // 0);
    return ($camera->{x} + ($across - $camera->{at}) / $camera->{scale}, $camera->{y} - $up / $camera->{scale});
}

sub _cell { return (int($_[1] / $ACROSS), int($_[2] / $DOWN)) }

sub _look {
    my ($self, $above) = @_;
    my ($turn, $up) = $self->{space} ? ($self->{turn}, $above) : (0, 0);
    return (ca => cos $turn, sa => sin $turn, ce => cos $up, se => sin $up);
}

# All of the descent, closing in as it comes down, and the vehicle as much bigger
# than life as it has to be to be seen.
sub camera {
    my ($self, $view) = @_;
    my $s = $view->state;
    my $craft = $self->{craft} = Rocket::Touchdown::CLI::Craft->of($s->{vehicle});
    my $camera = $self->{camera} = { $self->_look(ABOVE) };
    my ($across, $high) = $self->_seen($s->{offset}, $s->{altitude}, $s->{crossoffset});
    $high = 0 if $high < 0;
    my $room = $self->{ground} - $self->{y} - 6;
    my $near = NEAR * $craft->unit;
    $near = 46 if $near < 46;
    my $scale = $high / ($room - LEAST * $self->{height} - 4);
    for my $need (($high + $craft->tall + 4 * $craft->unit) / $room, $near / $self->{height}, (2.4 * abs($across) + 0.8 * $near) / $self->{width}) {
        $scale = $need if $need > $scale;
    }
    my $big = LEAST * $self->{height} * $scale / $craft->tall;
    my $least = $craft->unit < 0.5 ? 0.55 : 1;      # a small one has less of it
    $big *= $least;
    @{$camera}{qw/scale big at x y/} = ($scale, $big > 1 ? $big : 1, $across * 0.5, $self->{x} + $self->{width} / 2, $self->{ground});
    return $camera;
}

sub _near {
    my ($self, $view) = @_;
    my $s = $view->state;
    my $craft = $self->{craft} = Rocket::Touchdown::CLI::Craft->of($s->{vehicle});
    my $camera = $self->{camera} = { $self->_look(ABOVE / 2) };
    my ($across, $high) = $self->_seen($s->{offset}, $s->{altitude} > 0 ? $s->{altitude} : 0, $s->{crossoffset});
    my $tall = CLOSE * $craft->unit;
    my $wide = 2.6 * $craft->constants->{foot_out} * $self->{height} / $self->{width};
    $tall = $wide if $wide > $tall;
    my $scale = $tall / $self->{height};
    @{$camera}{qw/scale big at x y/} = ($scale, 1, $across, $self->{x} + $self->{width} / 2,
        $self->{y} + $self->{height} * 0.685 + $high / $scale);
    return $camera;
}

# ---- colours ----------------------------------------------------------------

sub _blend { return Rocket::Touchdown::CLI::Craft::blend(@_) }

my @HEAT = (0x3f8cff, 0x35d0c8, 0xf4d35e, 0xff8a3c, 0xff4a3c);

# Blue where the engines idle, through yellow, to red where they are flat out.
sub heat {
    my ($burn) = @_;
    my $at = $burn * $#HEAT;
    my $i = int $at;
    return $HEAT[-1] if $i >= $#HEAT;
    return _blend(@HEAT[ $i, $i + 1 ], $at - $i);
}

# A number from 0 to 1 that is always the same for the same two.
sub _chance {
    my ($i, $j) = @_;
    my $f = sin($i * 127.1 + $j * 311.7) * 43758.5453;
    return $f - POSIX::floor($f);
}

# ---- what never changes -----------------------------------------------------

my @SKY = ([ 0, 0x04060f ], [ 0.45, 0x0b1533 ], [ 0.78, 0x24325f ], [ 0.92, 0x59497a ], [ 0.98, 0xa8636b ], [ 1, 0xe08a5a ]);

# The sky, the stars, the hills and the ground: the horizon is always as high in
# the picture, so they are drawn once.
sub backdrop {
    my ($self) = @_;
    my $raster = $self->{raster};
    my ($x, $y, $w, $h) = @{$self}{qw/x y width height/};
    my $horizon = $self->{horizon};
    $raster->clip($x, $y, $w, $h);
    if ($self->{plain}) {
        $raster->rect($x, $y, $w, $h, 0);
        $raster->rect($x, $horizon, $w, 2, 0xffffff);
        $raster->clip;
        return $self;
    }
    my $deep = $horizon - $y;
    for my $i (1 .. $#SKY) {
        my ($from, $to) = @SKY[ $i - 1, $i ];
        $raster->rect($x, $y + $deep * $from->[0], $w, $deep * ($to->[0] - $from->[0]) + 1, $from->[1], 1, $to->[1], 1);
    }
    for my $i (1 .. $self->{columns} * $self->{rows} / 26) {
        my ($across, $down) = (_chance($i, 1), _chance($i, 2) ** 1.4);
        next if $down > 0.86;
        $raster->dot($x + $across * $w, $y + $down * $deep, 0xe8f0ff, (0.25 + 0.6 * _chance($i, 3)) * (1 - $down));
    }
    for my $ridge ([ 0.115, 0x3a3358, 3.1 ], [ 0.06, 0x221f38, 7.7 ]) {
        my ($tall, $rgb, $seed) = @{$ridge};
        my @points = ($x, $horizon + 1);
        for my $k (0 .. 28) {
            my $f = $k / 28;
            my $up = 0.5 + 0.28 * sin($f * 9 + $seed) + 0.22 * sin($f * 23 + 2 * $seed);
            push @points, $x + $f * $w, $horizon - $up * $tall * $deep;
        }
        $raster->poly([ @points, $x + $w, $horizon + 1 ], $rgb);
    }
    $raster->rect($x, $horizon, $w, $y + $h - $horizon, 0x2a2a2c, 1, 0x0b0c0e, 1);
    $raster->rect($x, $horizon, $w, 1, 0x5c4a48);
    $raster->clip;
    return $self;
}

# ---- the vehicle ------------------------------------------------------------

# Points of the vehicle on the screen, so far along its axis from its feet and so
# far to its right.
sub _frame {
    my ($self, $x, $z, $y, $axis, $big) = @_;
    my ($fx, $fy) = $self->_spot($x, $z, $y);
    my $scale = $big / $self->{camera}{scale};
    my $broad = $scale * $self->{craft}->broad($big);
    my ($right, $up) = $self->_seen(@{$axis}[ 0, 2, 1 ]);
    my $long = sqrt($right ** 2 + $up ** 2) || 1;
    my ($sin, $cos) = ($right / $long, $up / $long);
    return sub {
        my @spot;
        while (@_) {
            my ($along, $side) = (shift(@_) * $scale, shift(@_) * $broad);
            push @spot, $fx + $along * $right + $side * $cos, $fy - $along * $up + $side * $sin;
        }
        return @spot;
    };
}

# How it is, for what draws it: what is lit, and which way its engines are.
sub _how {
    my ($self, $s) = @_;
    my $craft = $self->{craft};
    my @axis = $self->_seen(@{ $s->{axis} }[ 0, 2, 1 ]);
    my @nozzle = $self->_seen(@{ $s->{nozzle} }[ 0, 2, 1 ]);
    my $long = sqrt($axis[0] ** 2 + $axis[1] ** 2) || 1;
    my $place = $craft->constants->{places};
    my @places;
    for my $i (0 .. $#{$place} / 2) {
        my ($px, $py) = @{$place}[ 2 * $i, 2 * $i + 1 ];
        my @seen = $self->_seen(map { $px * $s->{body_x}[$_] + $py * $s->{body_y}[$_] } 0, 2, 1);
        push @places, ($seen[0] * $axis[1] - $seen[1] * $axis[0]) / $long;
    }
    return {
        gimbal => atan2($nozzle[0], $nozzle[1]) - atan2($axis[0], $axis[1]), places => \@places,
        lit => $s->{level} > 0, out => $s->{out}, open => $craft->spread($s->{altitude}),
        fine => $self->{camera}{big} / $self->{camera}{scale} * $craft->radius > 5,
    };
}

# ---- fire -------------------------------------------------------------------

# The exhaust of every engine that burns, turned by the gimbal. It shivers from
# frame to frame, by the number of the frame and nothing else.
sub _exhaust {
    my ($self, $view, $at, $how, $big) = @_;
    my $s = $view->state;
    return if $s->{outcome} ne 'flying' || !$s->{engines};
    my $raster = $self->{raster};
    my $craft = $self->{craft};
    my $u = $craft->unit;
    my $unit = $big / $self->{camera}{scale};
    my $broad = $unit * $craft->broad($big);
    my @live = grep { !($s->{out} & 1 << $_) } 0 .. $#{ $how->{places} };
    my $wide = $craft->radius * (0.55 + 0.45 * @live / @{ $how->{places} });
    my ($gs, $gc) = (sin $how->{gimbal}, cos $how->{gimbal});
    my $power = $s->{level};
    my $shiver = 0.9 + 0.1 * _chance($s->{frame}, 5);
    my $flame = $u < 0.5 ? 0.5 : $u;                        # a small one is not so short
    my $long = (10 + 24 * $power) * $flame * (0.75 + 0.25 * @live / @{ $how->{places} }) * $shiver;
    my $from = $craft->engines - $u;
    my $reach = sub { my ($middle, $d) = @_; return $at->($from - $d * $gc, $middle - $d * $gs) };
    my $centre = 0;
    $centre += $how->{places}[$_] / @live for @live;

    # kept above the ground, which it spreads along
    $raster->clip($self->{x}, $self->{y}, $self->{width}, $self->{floor} - $self->{y});
    my ($nx, $ny) = $reach->($centre, 0);
    $raster->glow($nx, $ny, 9 * $flame * $unit, 9 * $flame * $unit, 0xff7a28, 0.30 + 0.25 * $power) unless $self->{plain};
    my ($tx, $ty) = $reach->($centre, $long);
    $raster->jet($nx, $ny, $tx, $ty, 0.8 * $wide * $broad, 1.3 * $wide * $broad, 0xff7a20, 0x7a1c08, 0.75 + 0.2 * $power);
    my $each = 0.31 * $craft->radius * (@{ $how->{places} } > 1 ? 1 : 1.8) * $broad;
    for my $engine (@live) {
        my $middle = $how->{places}[$engine];
        my ($x0, $y0) = $reach->($middle, 0);
        $raster->jet($x0, $y0, $reach->($middle * 0.55, $long * 0.6), $each, 1.1 * $each, 0xffe9b0, 0xff8a28, 0.9);
        $raster->jet($x0, $y0, $reach->($middle * 0.75, $long * 0.3), 0.76 * $each, 0.45 * $each, 0xffffff, 0xffe0a0, 0.9);
    }
    # where the shocks stand: further apart the harder it blows
    my $apart = (2 + 2.6 * $power) * $flame;
    for my $k (1 .. 4) {
        my $d = 0.6 * $flame + $apart * $k;
        last if $d > 0.8 * $long;
        my ($x, $y) = $reach->($centre * (1 - $d / $long), $d);
        my $size = (0.95 - 0.14 * $k) * 0.55 * $wide;
        $raster->glow($x, $y, $size * $broad * 1.1, $size * $unit * 1.1, 0xfff0d0, 0.95 - 0.18 * $k);
    }
    $raster->clip($self->{x}, $self->{y}, $self->{width}, $self->{height});

    my (undef, $gy) = $self->_spot($s->{offset}, 0, $s->{crossoffset});
    my $height = ($gy - $ny) / $unit;       # of the nozzle, in its own metres
    my $left = 1 - $height / ($long * 1.25);
    return if $left <= 0 || $self->{plain};
    # what is left of it when it gets there spreads, and takes the dust with it
    my $dust = $unit * $flame;
    my $foot = $nx + ($tx - $nx) * $height / $long;
    $raster->glow($foot, $gy, 26 * $dust, 5 * $dust, 0xff9040, 0.7 * $left);
    for my $way (-1, 1) {
        $raster->jet($foot, $gy - 0.8 * $dust, $foot + $way * 22 * $left * $dust, $gy - 1.6 * $dust, 1.1 * $dust, 2.2 * $dust, 0xffb060, 0x802810, 0.8 * $left);
        for my $k (1 .. 7) {
            my $f = (($s->{frame} * 0.9 + $k * 5) % 35) / 35;
            my $puff = (1.6 + 4.5 * $f) * $dust;
            $raster->glow($foot + $way * (3 + 30 * $f * (0.6 + 0.4 * $left)) * $dust,
                $gy - (0.6 + 5 * $f * _chance($k, 9)) * $dust, $puff, $puff * 0.7, 0xb8a894, 0.34 * $left * (1 - $f));
        }
    }
    return;
}

# What is left of it, burning.
sub _wreck {
    my ($self, $view, $big) = @_;
    my $raster = $self->{raster};
    my $s = $view->state;
    my ($x, $y) = $self->_spot($s->{offset}, 0, $s->{crossoffset});
    my $unit = $big / $self->{camera}{scale} * ($self->{craft}->unit < 0.5 ? 0.5 : $self->{craft}->unit);
    for my $k (0 .. 9) {                    # smoke, going up and away with the wind
        my $f = $k / 9;
        my $puff = (2.5 + 6 * $f) * $unit;
        my ($px, $py) = ($x + (_chance($k, 2) * 4 - 2 + $f * $s->{wind} * 0.7) * $unit, $y - (3 + 26 * $f) * $unit);
        $raster->poly([ map { my $a = $_ * 0.5236; ($px + $puff * cos $a, $py + $puff * sin $a) } 0 .. 11 ], 0x3a3634, 0.30 * (1 - $f) + 0.08);
    }
    for my $k (0 .. 6) {
        my $off = ($k - 3) * 1.5 * $unit;
        my $tall = (6 + 9 * _chance($k, 4)) * (1 - abs($k - 3) / 5) * $unit;
        $raster->jet($x + $off, $y, $x + $off * 1.2, $y - $tall, 1.2 * $unit, 0.4 * $unit, 0xffa030, 0x901808, 0.9);
    }
    $raster->glow($x, $y, 14 * $unit, 9 * $unit, 0xff7a28, 0.7);
    for my $piece ([ -6, 0, -2.5, 1.9, -1.8, 0.2 ], [ 1, 0, 3, 2.6, 6.5, 0 ], [ 5, 0, 8.5, 0.9, 9, 0 ], [ -9, 0, -8.6, 0.8, -7, 0 ]) {
        my @p = @{$piece};
        $raster->poly([ map { ($x + $p[ 2 * $_ ] * $unit, $y - $p[ 2 * $_ + 1 ] * $unit) } 0 .. 2 ], 0x2b2f35, 1, 0x596069, 1, $x, $y, $x, $y - 3 * $unit);
    }
    return;
}

# ---- the ground -------------------------------------------------------------

# In space: how far it is from the pad in round numbers, and the two ways there are.
sub _field {
    my ($self) = @_;
    my $raster = $self->{raster};
    my $reach = $self->{width} * $self->{camera}{scale} / 2;
    my ($step) = grep { $reach / $_ <= 4 } 10, 20, 50, 100, 200, 500, 1000, 2000, 5000;
    for my $ring (1 .. 4) {
        my $r = $ring * $step;
        my ($at, @from) = (0);
        for my $k (0 .. 48) {
            my @to = $self->_spot($r * cos($k * 0.1309), 0, $r * sin($k * 0.1309));
            $at = $raster->dots(@from, @to, 0x8a90a8, 0.42, 2, 4, $at) if @from;
            @from = @to;
        }
        my ($column, $row) = $self->_cell($self->_spot($r * $self->{camera}{ca}, 0, $r * $self->{camera}{sa}));
        $raster->text($column + 1, $row, "$r", 0x6f7a96) if $column + 6 < $self->{column} + $self->{columns};
    }
    for my $way ([ 1, 0 ], [ 0, 1 ]) {
        my ($x, $y) = map { 4 * $step * $_ } @{$way};
        $raster->dots($self->_spot(-$x, 0, -$y), $self->_spot($x, 0, $y), 0x8a90a8, 0.3, 2, 8);
    }
    return;
}

# What is above the ground, on it: a shadow of the vehicle and how far down that is,
# and where its way and its plan pass over.
sub _shadows {
    my ($self, $view) = @_;
    my $raster = $self->{raster};
    my $s = $view->state;
    my $drop = sub { my ($points, $y, $rgb) = @_;
        my @from;
        for (my $i = 0; $i < @{$points}; $i += 2) {
            my @to = $self->_spot($points->[$i][0], 0, $points->[$i][$y]);
            $raster->dots(@from, @to, $rgb, 0.6, 1, 3) if @from;
            @from = @to;
        } };
    $drop->($view->trail, 2, 0x9aa6bd);
    $drop->($view->plan, 4, 0x5f9cff);
    my ($x, $y) = $self->_spot($s->{offset}, 0, $s->{crossoffset});
    my ($fx, $fy) = $self->_spot($s->{offset}, $s->{altitude} > 0 ? $s->{altitude} : 0, $s->{crossoffset});
    $raster->dots($fx, $fy, $x, $y, 0xb8c4da, 0.5, 2, 6);
    my $wide = $self->{craft}->radius * 1.6 * $self->{camera}{big} / $self->{camera}{scale};
    $wide = 4 if $wide < 4;
    $raster->poly([ map { ($x + $wide * cos($_ * 0.5236), $y + 0.35 * $wide * sin($_ * 0.5236)) } 0 .. 11 ], 0x000000, 0.5);
    return;
}

sub _pad {
    my ($self, $view) = @_;
    my $raster = $self->{raster};
    my $s = $view->state;
    my $half = $self->{craft}->constants->{pad_half};
    my ($middle, $y) = $self->_spot(0, 0);
    my $unit = 1 / $self->{camera}{scale};
    my $out = $half * $unit < 9 ? 9 : $half * $unit;
    my ($left, $wide) = ($middle - $out, 2 * $out);
    if (!$self->{plain}) {
        for my $tower ([ -62, 46, 0 ], [ 62, 46, 0 ], [ 96, 30, 20 ]) {     # for the size of it
            my ($x, $base) = $self->_spot($tower->[0], 0, $tower->[2]);
            my $tall = $tower->[1] * $unit;
            next if $tall < 8;
            $raster->line($x - 0.9 * $unit, $base, $x, $base - $tall, 1, 0x55506a, 0.9);
            $raster->line($x + 0.9 * $unit, $base, $x, $base - $tall, 1, 0x55506a, 0.9);
            $raster->glow($x, $base - $tall, 3.5, 3.5, 0xff3020, $s->{frame} % 32 < 16 ? 0.9 : 0.25);
        }
    }
    if ($self->{space}) { $self->_round_pad($middle, $y, $out) }
    else {
        my $thick = 1.2 * $unit < 3 ? 3 : 1.2 * $unit;
        $raster->rect($left, $y, $wide, $thick, 0x9aa2ac, 1, 0x4c525a, 1);
        $raster->rect($left, $y + $thick, $wide, 1.5, 0x14161a, 0.7);
        $raster->rect($middle - $wide / 16, $y, $wide / 8, $thick, 0xffd166);
        $raster->rect($left, $y, $wide / 24 + 1, $thick, 0xe8e8e8);
        $raster->rect($left + $wide - $wide / 24 - 1, $y, $wide / 24 + 1, $thick, 0xe8e8e8);
    }
    return if $self->{plain};
    my $deep = $self->{space} ? $out * $self->{camera}{se} : 0;
    for my $lamp (0 .. 6) {
        my $on = ($s->{frame} >> 2) % 7 == ($lamp < 4 ? $lamp : 6 - $lamp) ? 0.9 : 0.35;
        my $f = $lamp / 3 - 1;
        $raster->glow($middle + $out * $f, $y + $deep * sqrt(1 - $f * $f), 4, 3, 0x6fd0ff, $on);
    }
    return if $unit < 0.8;
    $self->_sock($s);
    return;
}

# The pad, from above.
sub _round_pad {
    my ($self, $x, $y, $out) = @_;
    my $raster = $self->{raster};
    my $se = $self->{camera}{se};
    my $disc = sub { my ($r, $down) = @_; return [ map { ($x + $r * cos($_ * 0.2618), $y + $down + $r * $se * sin($_ * 0.2618)) } 0 .. 23 ] };
    $raster->poly($disc->($out, 2), 0x14161a, 0.9);
    $raster->poly($disc->($out, 0), 0xe8e8e8);
    $raster->poly($disc->($out * 0.93, 0), 0x7d858f);
    $raster->poly($disc->($out * 0.5, 0), 0xffd166);
    $raster->poly($disc->($out * 0.42, 0), 0x7d858f);
    $raster->poly($disc->($out * 0.12, 0), 0xffd166);
    return;
}

# A windsock, as the wind is across the picture.
sub _sock {
    my ($self, $s) = @_;
    my $raster = $self->{raster};
    my $unit = 1 / $self->{camera}{scale};
    my ($x, $y) = $self->_spot(-34, 0);
    my $tall = 11 * $unit;
    $raster->line($x, $y, $x, $y - $tall, 1, 0xb0b6c0);
    my ($f) = $self->_seen($s->{wind} / 15, 0, $s->{crosswind} / 15);
    $f = $f > 1 ? 1 : $f < -1 ? -1 : $f;
    my $droop = 1 - abs $f;
    for my $k (0 .. 3) {
        my ($a, $b) = (1.5 * $k * $unit, 1.5 * ($k + 1) * $unit);
        my $way = $f < 0 ? -1 : 1;
        my ($dx, $dy) = ($way * (1 - 0.85 * $droop), $droop);
        $raster->line($x + $a * $dx, $y - $tall + 0.8 * $unit + $a * $dy, $x + $b * $dx, $y - $tall + 0.8 * $unit + $b * $dy,
            (1.5 - 0.22 * $k) * $unit, $k % 2 ? 0xf0f0f0 : 0xff6a3c);
    }
    return;
}

# ---- air --------------------------------------------------------------------

# Streaks carried by the wind, so that it can be seen and not only read.
sub _air {
    my ($self, $view, $many) = @_;
    my $raster = $self->{raster};
    my ($x, $y, $w) = @{$self}{qw/x y width/};
    my $s = $view->state;
    my ($wind) = $self->_seen($s->{wind}, 0, $s->{crosswind});
    my $long = abs($wind) * 1.6;
    return if $long < 2 || $self->{plain};
    my $deep = $self->{floor} - $y;
    for my $i (1 .. $many) {
        my $far = 0.4 + 0.6 * _chance($i, 11);
        my $at = _chance($i, 12) * ($w + 80) + $s->{frame} * $wind * 0.18 * $far;
        $at -= ($w + 80) * POSIX::floor($at / ($w + 80));
        my $down = $y + _chance($i, 13) * ($deep - 6);
        $raster->dots($x + $at - 40, $down, $x + $at - 40 + $long * $far, $down, 0x9fc4f0, 0.30 * $far);
    }
    return;
}

# How high, up the side, in round numbers.
sub _heights {
    my ($self) = @_;
    my $raster = $self->{raster};
    my $all = ($self->{ground} - $self->{y}) * $self->{camera}{scale};
    my $step = 1;
    for my $try (10, 20, 50, 100, 200, 500, 1000) {
        $step = $try;
        last if $all / $try <= 6;
    }
    for (my $z = $step; $z < 2 * $all; $z += $step) {
        my (undef, $y) = $self->_spot(0, $z);
        last if $y < $self->{y} + 6;
        my ($column, $row) = $self->_cell($self->{x}, $y);
        $raster->dots($self->{x} + 24, $y, $self->{x} + $self->{width}, $y, 0x8fa8d8, 0.22, 2, 10);
        $raster->text($column + 1, $row, $z, 0x7f93bd);
    }
    return;
}

# ---- where it is going ------------------------------------------------------

# A line through the air, in dots; which of a point's numbers is how far away.
sub _thread {
    my ($self, $points, $away, $rgb, $a, $on, $off, $every) = @_;
    my $raster = $self->{raster};
    my ($at, @from) = (0);
    for (my $i = 0; $i < @{$points}; $i += $every) {
        my @to = $self->_spot(@{ $points->[$i] }[ 0, 1, $away ]);
        $at = $raster->dots(@from, @to, $rgb, $a, $on, $off, $at) if @from;
        @from = @to;
    }
    return;
}

# The vehicle as the plan has it later: its outline, and its flame as hard as the
# plan burns.
sub _pose {
    my ($self, $point, $big, $a) = @_;
    my $raster = $self->{raster};
    my $craft = $self->{craft};
    my ($x, $z, $burn, $lean, $y, $away) = @{$point};
    my ($across, $beyond) = map { sin($_) / cos $_ } $lean, $away;
    my $long = sqrt(1 + $across ** 2 + $beyond ** 2);
    my $at = $self->_frame($x, $z, $y, [ $across / $long, $beyond / $long, 1 / $long ], $big);
    my ($r, $low, $top, $u) = ($craft->radius, $craft->engines, $craft->top, $craft->unit);
    my $rgb = heat($burn);
    my $unit = $big / $self->{camera}{scale};
    $raster->jet($at->($low, 0), $at->($low - (3 + 14 * $burn) * $u, 0), 0.75 * $r * $unit, $r * $unit, $rgb, $rgb, 0.5) unless $self->{plain};
    $raster->poly([ $at->($low, -$r, $top, -$r, $top, $r, $low, $r) ], 0xcfe2ff, $a, 0xcfe2ff, $a * 0.6, $at->($low, 0), $at->($top, 0));
    my @edge = ([ $low, -$r ], [ $top, -$r ], [ $top, $r ], [ $low, $r ], [ $low, -$r ]);
    $raster->dots($at->(@{ $edge[ $_ - 1 ] }), $at->(@{ $edge[$_] }), 0xcfe2ff, 0.75) for 1 .. $#edge;
    return;
}

sub _projection {
    my ($self, $view) = @_;
    my $raster = $self->{raster};
    my $s = $view->state;
    my $ghosts = $view->ghosts;
    for my $i (reverse 1 .. $#{$ghosts}) {
        $self->_thread($ghosts->[$i], 4, 0xc77dff, 0.62 - 0.09 * $i, 2, 4, 2);
    }
    my $trail = $view->trail;
    $self->_thread([ @{$trail}, [ @{$s}{qw/offset altitude crossoffset/} ] ], 2, 0xa9bbd6, 0.75, 1, 0, 1);
    my $plan = $view->plan;
    return if !@{$plan};
    $self->_slope;

    my @spot = map { [ $self->_spot(@{$_}[ 0, 1, 4 ]) ] } @{$plan};
    my $wide = $self->{height} / 120;
    $wide = 2.4 if $wide < 2.4;
    for my $pass ([ 3.2, 0.13 ], [ 1, 0.95 ]) {
        for my $k (1 .. $#spot) {
            my ($p, $q) = @spot[ $k - 1, $k ];
            my $rgb = heat($plan->[$k][2]);
            if ($self->{plain}) { $raster->dots(@{$p}, @{$q}, $rgb) }
            else { $raster->line(@{$p}, @{$q}, $wide * $pass->[0], $rgb, $pass->[1]) }
        }
    }

    # the vehicle along it, as far apart as it is long
    my $tall = $self->{craft}->tall * $self->{camera}{big} / $self->{camera}{scale};
    my $big = $self->{camera}{big} * 0.52;
    my $apart = $tall * 0.66;
    my $last = $spot[0][1] + $tall * 0.15;
    for my $k (1 .. $#spot) {
        my ($x, $y) = @{ $spot[$k] };
        next if $y - $last < $apart || $spot[-1][1] - $y < $apart * 0.75;
        $self->_pose($plan->[$k], $big, 0.14);
        $last = $y;
    }
    $self->_seconds($view, $plan, \@spot);
    return;
}

# No plan goes below this.
sub _slope {
    my ($self) = @_;
    my $raster = $self->{raster};
    my $c = $self->{craft}->constants;
    my $reach = $self->{width} * $self->{camera}{scale};
    my $out = $c->{slope_slack} / $c->{slope};
    my ($ca, $sa) = @{ $self->{camera} }{qw/ca sa/};
    for my $way (-1, 1) {
        $raster->dots($self->_spot($way * $out * $ca, 0, $way * $out * $sa),
            $self->_spot($way * ($out + $reach) * $ca, $reach * $c->{slope}, $way * ($out + $reach) * $sa), 0x6fae9a, 0.45, 2, 6);
    }
    return;
}

# When it is where: a mark a second, a number every five, and the place where the
# engines open up.
sub _seconds {
    my ($self, $view, $plan, $spot) = @_;
    my $raster = $self->{raster};
    my $apart = $view->apart;
    my $tf = $apart * $#{$plan};
    my $drawn = -99;
    my $clear = $spot->[0][1] + 0.35 * $self->{craft}->tall * $self->{camera}{big} / $self->{camera}{scale};     # of the flame
    my $right = $self->{column} + $self->{columns};
    my $ignition = $view->ignition;
    my (undef, $fire) = $ignition ? $self->_cell($self->_spot(@{$ignition}{qw/x z y/})) : (0, -99);
    for (my $t = 1; $t < $tf; $t++) {
        my $at = ($tf - $t) / $apart;       # so many seconds before the end of it
        my $k = int $at;
        my $f = $at - $k;
        my ($p, $q) = @{$spot}[ $k, $k + 1 ];
        my ($x, $y) = ($p->[0] + $f * ($q->[0] - $p->[0]), $p->[1] + $f * ($q->[1] - $p->[1]));
        my $size = $t % 5 ? 1.4 : 2.6;
        $raster->poly([ $x - $size, $y, $x, $y - $size, $x + $size, $y, $x, $y + $size ], $t % 5 ? 0xdfe8f8 : 0xffffff);
        next if $t % 5;
        my ($column, $row) = $self->_cell($x, $y);
        next if abs($row - $drawn) < 2 || abs($row - $fire) < 2 || $y < $clear;
        $raster->text($column + 2, $row, "-$t s", 0xa9bbd6) if $column + 8 < $right;
        $drawn = $row;
    }
    return if !$ignition;
    my ($x, $y) = $self->_spot(@{$ignition}{qw/x z y/});
    $raster->glow($x, $y, 10, 10, 0xff7a28, 0.9) unless $self->{plain};
    $raster->poly([ $x - 5, $y, $x, $y - 5, $x + 5, $y, $x, $y + 5 ], 0xff8a3c);
    $raster->poly([ $x - 2.5, $y, $x, $y - 2.5, $x + 2.5, $y, $x, $y + 2.5 ], 0xfff2d0);
    my ($column, $row) = $self->_cell($x, $y);
    my $says = sprintf 'burn in %.1f s', $ignition->{in};
    my $left = $column + 3 + length $says < $right ? $column + 3 : $column - 3 - length $says;
    $left = $self->{column} + 1 if $left <= $self->{column};
    $raster->text($left, $row, $says, 0xffb070, -1, 1);
    return;
}

# Where it will touch, and how far off the middle that is.
sub _aim {
    my ($self, $view) = @_;
    my ($aim, $away) = $view->aim or return;
    my $raster = $self->{raster};
    my $half = $self->{craft}->constants->{pad_half};
    my ($x, $y) = $self->_spot($aim, 0, $away);
    my $off = sqrt($aim ** 2 + $away ** 2);
    my $rgb = $off <= $half / 3 ? 0x5dffa0 : $off <= $half ? 0xffd166 : 0xff5a4a;
    if (!$self->{plain}) {
        my ($wide, $tall) = ($self->{width} / 90 + 2, $self->{height} * 0.16);
        $raster->rect($x - $wide, $y - $tall, 2 * $wide, $tall, $rgb, 0, $rgb, 0.30);
    }
    my $thick = 4 + (1.2 / $self->{camera}{scale} < 3 ? 3 : 1.2 / $self->{camera}{scale});
    $thick += $half / $self->{camera}{scale} * $self->{camera}{se} if $self->{space};
    my $room = $self->{y} + $self->{height} - $y - 22;
    $thick = $room if $thick > $room;               # for it and what it says
    $raster->poly([ $x, $y + $thick, $x - 7, $y + $thick + 8, $x + 7, $y + $thick + 8 ], $rgb);
    my ($column, $row) = $self->_cell($x, $y + $thick + 13);
    my $says = $off < 0.05 ? 'on the centre' : sprintf '%.1f m %s', $off, $self->{space} ? 'off' : $aim < 0 ? 'left' : 'right';
    my $left = $column - int(length($says) / 2);
    my $most = $self->{column} + $self->{columns} - 1 - length $says;
    $left = $most if $left > $most;
    $left = $self->{column} + 1 if $left < $self->{column} + 1;
    $raster->text($left, $row, $says, $rgb, -1, 1);
    return;
}

# In space, the same from the top: rings about the pad, the way it came, the plan, and
# where it is and goes. The way it is looked at is up.
sub _inset {
    my ($self, $view) = @_;
    my ($columns, $rows) = INSET;
    return if $columns > 0.4 * $self->{columns} || $rows > 0.5 * $self->{rows};
    my $raster = $self->{raster};
    my $s = $view->state;
    my ($w, $h) = ($columns * $ACROSS, $rows * $DOWN);
    my ($x, $y) = ($self->{x} + $self->{width} - $w - $ACROSS, $self->{y} + $DOWN);
    my ($cx, $cy) = ($x + $w / 2, $y + $h / 2);
    my ($ca, $sa) = @{ $self->{camera} }{qw/ca sa/};
    my $off = sqrt($s->{offset} ** 2 + $s->{crossoffset} ** 2);
    my ($ring) = grep { $_ >= $off } 20, 50, 100, 200, 500, 1000, 2000, 5000, 20000;
    my $scale = 1.12 * $ring / ($h / 2);
    my $to = sub { my ($px, $py) = @_; return ($cx + ($px * $ca + $py * $sa) / $scale, $cy - ($py * $ca - $px * $sa) / $scale) };
    $raster->clip($x, $y, $w, $h);
    $raster->rect($x, $y, $w, $h, $self->{plain} ? 0 : 0x060a14, $self->{plain} ? 1 : 0.72);
    for my $r ($ring, $ring / 2) {
        my @from;
        for my $k (0 .. 36) {
            my @spot = ($cx + $r / $scale * cos($k * 0.17453), $cy + $r / $scale * sin($k * 0.17453));
            $raster->dots(@from, @spot, 0x5b6c94, 0.8, 2, 3) if @from;
            @from = @spot;
        }
    }
    my $line = sub { my ($points, $away, $rgb) = @_;
        my @from;
        for my $point (@{$points}) {
            my @spot = $to->(@{$point}[ 0, $away ]);
            $raster->dots(@from, @spot, $rgb) if @from;
            @from = @spot;
        } };
    my $pad = 15 / $scale < 3 ? 3 : 15 / $scale;
    my @rim = map { [ $cx + $pad * cos($_ * 0.2618), $cy + $pad * sin($_ * 0.2618) ] } 0 .. 24;
    $raster->poly([ map { @{$_} } @rim[ 0 .. 23 ] ], 0xffd166, 0.16);
    $raster->dots(@{ $rim[ $_ - 1 ] }, @{ $rim[$_] }, 0xffd166) for 1 .. 24;
    $line->($view->trail, 2, 0xa9bbd6);
    $line->($view->plan, 4, 0x3f8cff);
    my ($px, $py) = $to->(@{$s}{qw/offset crossoffset/});
    $raster->poly([ $px - 3, $py, $px, $py - 3, $px + 3, $py, $px, $py + 3 ], 0xffffff);
    my $speed = sqrt($s->{vx} ** 2 + $s->{vy} ** 2);
    if ($speed > 1) {
        my $long = (6 + $speed) / $speed;
        $raster->line($px, $py, $px + ($s->{vx} * $ca + $s->{vy} * $sa) * $long, $py - ($s->{vy} * $ca - $s->{vx} * $sa) * $long, 1.4, 0x58d8ff);
    }
    $raster->clip($self->{x}, $self->{y}, $self->{width}, $self->{height});
    my ($column, $row) = $self->_cell($x, $y);
    $raster->text($column + 1, $row, "top, $ring m", 0x7f93bd);
    return;
}

# ---- the end, large ---------------------------------------------------------

my %LETTER = map { my ($letter, @rows) = split m{/}; ($letter => \@rows) } split /\n/, <<'END';
A/.##./#..#/####/#..#/#..#
C/.###/#.../#.../#.../.###
D/###./#..#/#..#/#..#/###.
E/####/#.../###./#.../####
F/####/#.../###./#.../#...
H/#..#/#..#/####/#..#/#..#
L/#.../#.../#.../#.../####
N/#..#/##.#/#.##/#..#/#..#
O/.##./#..#/#..#/#..#/.##.
P/###./#..#/###./#.../#...
R/###./#..#/###./#.#./#..#
S/.###/#.../.##./...#/###.
T/#####/..#../..#../..#../..#..
 /../../../../..
END

my %BANNER = (
    landed => [ 'LANDED', 0x5dffa0 ], missed => [ 'OFF THE PAD', 0xffd166 ], hard => [ 'CRASHED', 0xff5a4a ],
    tipped => [ 'TOPPLED', 0xff5a4a ], gone => [ 'LOST', 0xff5a4a ],
);

sub _banner {
    my ($self, $view) = @_;
    my $is = $BANNER{ $view->state->{outcome} } or return;
    my ($word, $rgb) = @{$is};
    my $raster = $self->{raster};
    my @letter = map { $LETTER{$_} } split //, $word;
    my $long = -1;
    $long += 1 + length $_->[0] for @letter;
    my $size = 4 * int($self->{width} * 0.15 / $long);      # whole quarters of a character
    my $most = 4 * int($self->{height} / 80);
    $size = $most if $size > $most;
    $size = 2 if $size < 2;
    my $x = $self->{x} + $ACROSS * int(($self->{width} - $long * $size) / 2 / $ACROSS);
    my $y = $self->{y} + 2 * $DOWN;
    $raster->rect($self->{x}, $y - $DOWN, $self->{width}, 5 * $size + 2 * $DOWN, 0x05070c, 0.55) unless $self->{plain};
    for my $letter (@letter) {
        for my $row (0 .. 4) {
            my @bit = split //, $letter->[$row];
            for my $column (grep { $bit[$_] eq '#' } 0 .. $#bit) {
                $raster->rect($x + $column * $size, $y + $row * $size, $size, $size, $rgb);
            }
        }
        $x += (1 + length $letter->[0]) * $size;
    }
    return;
}

# ---- the pictures -----------------------------------------------------------

# The vehicle however it is, with what it does to the air and the ground.
sub _subject {
    my ($self, $view) = @_;
    my $s = $view->state;
    my $outcome = $s->{outcome};
    my $craft = $self->{craft};
    my $big = $self->{camera}{big};
    return if $outcome eq 'gone';
    return $self->_wreck($view, $big) if $outcome eq 'hard';
    my $how = $self->_how($s);
    my @place = @{$s}{qw/offset altitude crossoffset/};
    my $axis = $s->{axis};
    if ($outcome eq 'tipped') {
        my $over = $axis->[0] < 0 ? -1 : 1;
        $place[1] = $craft->radius * $big;
        $axis = [ $over * $self->{camera}{ca}, $over * $self->{camera}{sa}, 0 ];
    }
    elsif ($outcome ne 'flying') {                  # and standing
        $place[1] = 0;
        $axis = [ 0, 0, 1 ];
    }
    else { $place[1] += sqrt($axis->[0] ** 2 + $axis->[1] ** 2) * $craft->constants->{foot_out} }
    my $at = $self->_frame(@place, $axis, $big);
    $self->_exhaust($view, $at, $how, $big);
    $craft->draw($self->{raster}, $at, $how);
    return;
}

sub draw {
    my ($self, $view) = @_;
    my $raster = $self->{raster};
    my $s = $view->state;
    $self->camera($view);
    my (undef, $under) = $self->_spot($s->{offset}, 0, $s->{crossoffset});
    $self->{floor} = $self->{space} ? $under : $self->{horizon};
    $raster->clip(@{$self}{qw/x y width height/});
    $self->_heights;
    $self->_air($view, $self->{columns} * $self->{rows} / 200);
    if ($self->{space}) {
        $raster->clip($self->{x}, $self->{horizon}, $self->{width}, $self->{y} + $self->{height} - $self->{horizon});
        $self->_field;
        $raster->clip(@{$self}{qw/x y width height/});
    }
    $self->_pad($view);
    $self->_shadows($view) if $self->{space};
    $raster->clip(@{$self}{qw/x y width/}, $self->{horizon} - $self->{y}) if !$self->{space};
    $self->_projection($view);
    $raster->clip(@{$self}{qw/x y width height/});
    $self->_subject($view);
    $self->_aim($view);
    $self->_inset($view) if $self->{space} && $s->{outcome} eq 'flying';
    $self->_banner($view);
    $raster->clip;
    return $self;
}

# The vehicle close up, as big as it is.
sub draw_close {
    my ($self, $view) = @_;
    my $raster = $self->{raster};
    my $s = $view->state;
    $self->_near($view);
    my ($x, $y, $w, $h) = @{$self}{qw/x y width height/};
    $raster->clip($x, $y, $w, $h);
    my (undef, $ground) = $self->_spot($s->{offset}, 0, $s->{crossoffset});
    $self->{floor} = $ground > $y + $h ? $y + $h : $ground;
    if (!$self->{plain}) {
        my $f = $s->{altitude} < 0 ? 0 : $s->{altitude} > 2000 ? 1 : $s->{altitude} / 2000;
        $raster->rect($x, $y, $w, $h, _blend(0x1b2850, 0x060a1a, $f), 1, _blend(0x6a5078, 0x101c40, $f), 1);
    }
    $raster->rect($x, $ground - ($self->{space} ? 3 : 0), $w, $h, $self->{plain} ? 0 : 0x26272a) if $ground < $y + $h;
    $self->_air($view, 10);
    $self->_pad($view) if $ground < $y + $h;
    $self->_subject($view);
    $self->_arrows($view);
    $raster->clip;
    return $self;
}

# From a place, so far, and what it is.
sub _arrow {
    my ($self, $x, $y, $dx, $dy, $rgb, $is) = @_;
    my $raster = $self->{raster};
    my $long = sqrt($dx * $dx + $dy * $dy);
    return if $long < 2;
    my ($ux, $uy) = ($dx / $long, $dy / $long);
    my ($ex, $ey) = ($x + $dx, $y + $dy);
    $raster->line($x, $y, $ex - 3 * $ux, $ey - 3 * $uy, 1.8, $rgb);
    $raster->poly([ $ex, $ey, $ex - 6 * $ux - 3 * $uy, $ey - 6 * $uy + 3 * $ux, $ex - 6 * $ux + 3 * $uy, $ey - 6 * $uy - 3 * $ux ], $rgb);
    my ($column, $row) = $self->_cell($dy ? $x : $x + $dx / 2, $y);     # at its tail, or under it
    $raster->text($column - int(length($is) / 2), $row + ($dy > 0 ? -1 : 1), $is, $rgb);
    return;
}

# How it moves, how it is pushed, and the wind.
sub _arrows {
    my ($self, $view) = @_;
    my $s = $view->state;
    return if $s->{outcome} ne 'flying';
    my ($x, $y, $w, $h) = @{$self}{qw/x y width height/};
    my $most = $h * 0.4;
    my ($across, $up) = $self->_seen(@{$s}{qw/vx vz vy/});
    my $speed = sqrt($across ** 2 + $up ** 2);
    my $long = $speed > 0 ? $most * ($speed > 120 ? 1 : sqrt($speed / 120)) / $speed : 0;
    $self->_arrow($x + $w - 16, $y + $h * 0.40, $across * $long, -$up * $long, 0x58d8ff, 'speed');
    my $push = $s->{level} * $s->{engines} / $self->{craft}->constants->{engines} * $most;
    ($across, $up) = $self->_seen(@{ $s->{nozzle} }[ 0, 2, 1 ]);
    $self->_arrow($x + 16, $y + $h * 0.84, $push * $across, -$push * $up, 0xffa040, 'thrust');
    my ($wind) = $self->_seen($s->{wind} * 1.1, 0, $s->{crosswind} * 1.1);
    $wind = $wind > 30 ? 30 : $wind < -30 ? -30 : $wind;
    $self->_arrow($x + 18 - $wind / 2, $y + 4, $wind, 0, 0xb9c8dc, 'wind');
    return;
}

1;

__END__

=head1 NAME

Rocket::Touchdown::CLI::Scene - a flight, drawn

=head1 VERSION

Version 0.03

=head1 SYNOPSIS

    use Rocket::Touchdown::CLI::Scene;

    my $scene = Rocket::Touchdown::CLI::Scene->new(
        raster => $raster, column => 0, row => 1, columns => 100, rows => 40);
    $scene->backdrop;
    $raster->keep;

    $raster->back;
    $scene->draw($view);
    print $raster->changes;

=head1 DESCRIPTION

What L<Rocket::Touchdown::View> has of a flight, drawn on a
L<Rocket::Touchdown::CLI::Raster>.

The whole descent has the vehicle as much bigger than life as it must be to be
seen, and its flight ahead of it: the plan in the colour of how hard the engines
work there, a mark for every second of it and a number for every fifth, the
vehicle at places along it leaning as it will, the place where the engines open
up and how long until then, and a light where it will touch with how far from
the centre that is. Plans it has given up fade behind, in dots, with the way it
has come and the glide slope no plan goes below.

Close up it is as big as it is, with its speed, its thrust and the wind as
arrows.

In space there are rings on the ground about the pad, the shadow of the vehicle and of
its way, and a view from the top in the corner, if there is room.

=head1 CONSTANTS

=head2 GROUND

=head2 FIELD

=head2 LEAST

=head2 NEAR

=head2 CLOSE

=head2 ABOVE

=head2 INSET

The shares of the height that are under the horizon, in the plane and in space, and that
the vehicle has at least; the metres of height there are at the nearest, and close up,
for the first type; how far from above it is looked at in space; and the columns and rows
of the view from the top.

=head1 METHODS

=head2 new

    my $scene = Rocket::Touchdown::CLI::Scene->new(
        raster => $raster, column => 0, row => 0, columns => 100, rows => 40, plain => 0);

A scene on a part of a raster, in characters. A C<plain> one has a dark sky and
no light, for a terminal without colours. One of C<space> is looked at from a little
above and to one side.

=head2 turn

    my $turn = $scene->turn;
    my $turn = $scene->turn(0.1);

Which way it is looked at in space, an angle round the vertical; and from further round.

=head2 backdrop

Draw what never changes: the sky, the stars, the hills and the ground.

=head2 draw

    $scene->draw($view);

Draw the whole descent over it.

=head2 draw_close

    $scene->draw_close($view);

Draw the vehicle close up. It needs no backdrop.

=head2 camera

    my $camera = $scene->camera($view);

How the whole descent is looked at: C<scale>, the metres to a sample, C<big>, how
many times its size the vehicle has, C<at>, the distance from the pad that is in
the middle, and C<x> and C<y>, where the ground there is.

=head2 heat

    my $rgb = Rocket::Touchdown::CLI::Scene::heat($burn);

The colour of how hard the engines work, from 0 to 1.

=head1 SEE ALSO

L<Rocket::Touchdown::CLI>, L<Rocket::Touchdown::CLI::Craft>, L<Rocket::Touchdown::CLI::Panel>, L<Rocket::Touchdown::View>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
