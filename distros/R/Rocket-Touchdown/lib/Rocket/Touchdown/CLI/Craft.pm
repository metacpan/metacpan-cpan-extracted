package Rocket::Touchdown::CLI::Craft;

use 5.014;
use strict;
use warnings;

use Rocket::Touchdown ();

our $VERSION = '0.04';

use constant UNFOLD => [ 260, 110 ];    # metres, where legs begin to open and are

my %KNOWN;

# A type of vehicle, as something to draw: its numbers, and where its parts are along
# it from its feet.
sub of {
    my ($class, $name) = @_;
    return $KNOWN{$name} if $KNOWN{$name};
    my $c = Rocket::Touchdown::constants($name);
    my $top = $c->{foot_down} + $c->{length};
    my $draw = $class->can("_$name");
    return $KNOWN{$name} = bless {
        name => $name, c => $c, r => $c->{radius}, engines => $c->{foot_down}, top => $top,
        tall => $top + 1, unit => $top / 33.5, legs => $c->{foot_out},
        draw => $draw ? $draw : $class->can('_booster'),
    }, $class;
}

sub constants { return $_[0]{c} }
sub tall      { return $_[0]{tall} }
sub top       { return $_[0]{top} }
sub engines   { return $_[0]{engines} }
sub radius    { return $_[0]{r} }
sub unit      { return $_[0]{unit} }

# Wide enough to see when it is drawn bigger than it is: more for a thin one.
sub broad {
    my ($self, $big) = @_;
    my $most = $self->{c}{length} > 8 * $self->{r} ? 1.7 : 1.15;
    return $big < 1 ? 1 : $big < $most ? $big : $most;
}

sub blend {
    my ($p, $q, $f) = @_;
    my $out = 0;
    for my $shift (0, 8, 16) {
        my ($a, $b) = ($p >> $shift & 255, $q >> $shift & 255);
        $out |= int($a + ($b - $a) * $f + 0.5) << $shift;
    }
    return $out;
}

# A piece of the round of it, between two heights, so wide at each: dark at its edges,
# bright to the left of its middle.
sub _round {
    my ($raster, $at, $low, $high, $r, $to, $edge, $bright, $away) = @_;
    my $half = ($low + $high) / 2;
    my $wide = ($r + $to) / 2;
    $raster->poly([ $at->($low, -$r, $high, -$to, $high, $to, $low, $r) ], blend($bright, $away, 0.4));
    $raster->poly([ $at->($low, -$r, $high, -$to, $high, -0.25 * $to, $low, -0.25 * $r) ], $edge, 1, $bright, 1,
        $at->($half, -$wide), $at->($half, -0.25 * $wide));
    $raster->poly([ $at->($low, -0.25 * $r, $high, -0.25 * $to, $high, $to, $low, $r) ], $bright, 1, $away, 1,
        $at->($half, -0.25 * $wide), $at->($half, $wide));
    return;
}

# Legs that are folded against it, or open, or between.
sub _legs {
    my ($self, $raster, $at, $open) = @_;
    my ($r, $u) = @{$self}{qw/r unit/};
    my $hinge = 3.2 * $u;
    my $out = $self->{legs} - $r;
    my $long = sqrt($out ** 2 + $hinge ** 2);
    my $turn = atan2($out, -$hinge) * $open;
    for my $side (-1, 1) {
        my ($along, $far) = ($hinge + $long * cos $turn, $r + 0.25 * $u * (1 - $open) + $long * sin $turn);
        if ($open > 0.15) {
            $raster->line($at->($hinge + 6 * $u, $side * $r * 0.9), $at->(($hinge + 2 * $along) / 3, $side * ($r + 2 * $far) / 3),
                1.6, 0x5d6773);
        }
        $raster->poly([ $at->($hinge + 0.7 * $u, $side * $r * 0.8, $hinge - 0.5 * $u, $side * $r * 0.8, $along, $side * $far,
                              $along + 0.35 * $u, $side * ($far + 0.3 * $u)) ], 0x9aa5b1);
        $raster->poly([ $at->($along, $side * ($far - 0.9 * $u), $along, $side * ($far + 0.7 * $u), $along + 0.5 * $u, $side * ($far + 0.5 * $u),
                              $along + 0.5 * $u, $side * ($far - 0.7 * $u)) ], 0xc4ccd4) if $open > 0.6;
    }
    return;
}

# Legs that do not fold: a strut and a brace, and a foot.
sub _struts {
    my ($self, $raster, $at, $from, $brace) = @_;
    my ($r, $u, $foot) = @{$self}{qw/r unit legs/};
    my $wide = 0.16 * $self->{r};
    for my $side (-1, 1) {
        $raster->line($at->($brace, $side * $r * 0.75), $at->(0.1, $side * $foot * 0.96), 1.4, 0x6d7681);
        $raster->poly([ $at->($from, $side * $r * 0.9, $from - $wide, $side * $r * 0.9, 0, $side * ($foot - $wide), 0, $side * $foot) ], 0xa9b3bd);
        $raster->poly([ $at->(0, $side * ($foot - 2 * $wide), 0, $side * ($foot + $wide), 1.4 * $wide, $side * ($foot + 0.5 * $wide), 1.4 * $wide, $side * ($foot - 1.5 * $wide)) ], 0xd0d6dc);
    }
    return;
}

# The bells, from where the engines are, turned by the gimbal.
sub _bells {
    my ($self, $raster, $at, $how) = @_;
    my $size = 1.5 * ($self->{unit} < 0.45 ? 0.45 : $self->{unit});
    my ($gs, $gc) = (sin $how->{gimbal}, cos $how->{gimbal});
    my $from = $self->{engines} + 0.25 * $size;
    my $i = 0;
    for my $middle (@{ $how->{places} }) {
        my $bell = sub {
            my @p;
            while (@_) {
                my ($down, $side) = splice @_, 0, 2;
                push @p, $from - $down * $gc - $side * $gs, $middle - $down * $gs + $side * $gc;
            }
            return [ $at->(@p) ];
        };
        my $out = $how->{out} & 1 << $i++;
        $raster->poly($bell->(0, -0.19 * $size, 0, 0.19 * $size, $size, 0.35 * $size, $size, -0.35 * $size),
            $out ? 0xd02828 : 0x6a7078, 1, $out ? 0x501010 : $how->{lit} ? 0xffd9a0 : 0x2a2e33, 1, $at->($from, 0), $at->($from - $size, 0));
    }
    return;
}

# ---- each ------------------------------------------------------------------

# White, sooted, with a dark stage above and fins that steer.
sub _booster {
    my ($self, $raster, $at, $how) = @_;
    my ($r, $top, $foot) = @{$self}{qw/r top engines/};
    my ($tank, $stage) = ($foot + 2, $top - 7.5);
    $self->_bells($raster, $at, $how);
    $self->_legs($raster, $at, $how->{open});
    _round($raster, $at, $tank, $stage, $r, $r, 0x7b8794, 0xfbfdff, 0x39424e);
    $raster->poly([ $at->($tank, -$r, 17, -$r, 17, $r, $tank, $r) ], 0x15130f, 0.62, 0x15130f, 0, $at->($tank, 0), $at->(17, 0));
    _round($raster, $at, $stage, $top, $r, $r, 0x363d46, 0x7f8a97, 0x1a1e24);
    _round($raster, $at, $foot, $tank, $r * 1.06, $r * 1.06, 0x23272d, 0x5a626c, 0x0d0f12);
    $raster->line($at->($_, -$r), $at->($_, $r), 1, 0x2a3038, 0.55) for $how->{fine} ? (11.5, 20, $stage) : ($stage);
    if ($how->{fine}) {
        $raster->poly([ $at->(21.5, -0.75, 24.3, -0.75, 24.3, 0.1, 21.5, 0.1) ], 0x2f6fd0, 0.9);
        $raster->poly([ $at->(21.5, 0.25, 22.7, 0.25, 22.7, 0.9, 21.5, 0.9) ], 0x2f6fd0, 0.75);
    }
    my $fin = $top - 2.6;
    for my $side (-1, 1) {
        $raster->poly([ $at->($fin - 0.2, $side * $r, $fin + 0.4, $side * $r, $fin + 0.4, $side * ($r + 0.3), $fin - 0.2, $side * ($r + 0.3)) ], 0x39414a);
        $raster->poly([ $at->($fin - 0.7, $side * ($r + 0.2), $fin + 0.9, $side * ($r + 0.2),
                              $fin + 0.9, $side * ($r + 1.7), $fin - 0.7, $side * ($r + 1.7)) ], $how->{fine} ? 0x68727d : 0x8e99a5);
        next unless $how->{fine};
        for my $k (1 .. 3) {
            my $f = $r + 0.2 + 1.5 * $k / 4;
            $raster->line($at->($fin - 0.7, $side * $f), $at->($fin + 0.9, $side * $f), 1, 0x1d2228, 0.8);
        }
        $raster->line($at->($fin + 0.1, $side * ($r + 0.2)), $at->($fin + 0.1, $side * ($r + 1.7)), 1, 0x1d2228, 0.8);
    }
    $raster->poly([ $at->($fin - 0.7, -0.7, $fin + 0.9, -0.7, $fin + 0.9, 0.7, $fin - 0.7, 0.7) ], 0xa4afba, 0.8);
    return;
}

# Steel, with a nose and flaps, one side of it tiled black.
sub _heavy {
    my ($self, $raster, $at, $how) = @_;
    my ($r, $top, $foot) = @{$self}{qw/r top engines/};
    my $shoulder = $top - 0.24 * ($top - $foot);
    $self->_bells($raster, $at, $how);
    $self->_legs($raster, $at, $how->{open});
    for my $side (-1, 1) {
        for my $flap ([ $foot + 1, $foot + 8.5, 3.2 ], [ $shoulder + 1, $shoulder + 6, 2.4 ]) {
            my ($low, $high, $out) = @{$flap};
            $raster->poly([ $at->($low, $side * $r * 0.8, $high, $side * $r * 0.7, $high - 1.6, $side * ($r + 0.6 * $out), $low, $side * ($r + $out)) ],
                0x4a525b, 1, 0x262b31, 1, $at->($low, $side * $r), $at->($low, $side * ($r + $out)));
        }
    }
    _round($raster, $at, $foot, $shoulder, $r, $r, 0x8b949d, 0xf4f7fa, 0x2b3037);
    my ($low, $wide) = ($shoulder, $r);
    for my $step ([ 0.45, 0.93 ], [ 0.75, 0.74 ], [ 0.92, 0.48 ], [ 1, 0.2 ]) {
        my $high = $shoulder + $step->[0] * ($top - $shoulder);
        _round($raster, $at, $low, $high, $wide, $r * $step->[1], 0x8b949d, 0xf4f7fa, 0x2b3037);
        ($low, $wide) = ($high, $r * $step->[1]);
    }
    $raster->poly([ $at->($foot, 0.35 * $r, $shoulder, 0.35 * $r, $shoulder, $r, $foot, $r) ], 0x14171b, 0.55);
    if ($how->{fine}) {
        for (my $ring = $foot + 3; $ring < $shoulder; $ring += 3.4) {
            $raster->line($at->($ring, -$r), $at->($ring, $r), 1, 0x6b747d, 0.35);
        }
    }
    $raster->poly([ $at->($foot, -$r, $foot + 5, -$r, $foot + 5, $r, $foot, $r) ], 0x2a2118, 0.6, 0x2a2118, 0, $at->($foot, 0), $at->($foot + 5, 0));
    return;
}

# A tank on legs with a pointed nose.
sub _hopper {
    my ($self, $raster, $at, $how) = @_;
    my ($r, $top, $foot) = @{$self}{qw/r top engines/};
    my $all = $top - $foot;
    my ($tank, $nose) = ($foot + 0.14 * $all, $top - 0.26 * $all);
    $self->_bells($raster, $at, $how);
    $self->_struts($raster, $at, $foot + 0.36 * $all, $foot + 0.14 * $all);
    _round($raster, $at, $foot + 0.04 * $all, $tank, 0.7 * $r, $r, 0x30353c, 0x76808b, 0x15181c);
    _round($raster, $at, $tank, $nose, $r, $r, 0x96785c, 0xffe9cf, 0x54402f);
    _round($raster, $at, $nose, $top - 0.1 * $all, $r, 0.62 * $r, 0xa03a22, 0xff7a4a, 0x541c10);
    _round($raster, $at, $top - 0.1 * $all, $top, 0.62 * $r, 0.08 * $r, 0xa03a22, 0xff7a4a, 0x541c10);
    for my $band (0.3, 0.5, 0.62) {
        $raster->poly([ $at->($foot + $band * $all, -$r, $foot + ($band + 0.035) * $all, -$r, $foot + ($band + 0.035) * $all, $r, $foot + $band * $all, $r) ], 0x2d3640, 0.8);
    }
    return;
}

# A stage in gold foil and a cabin on top of it.
sub _lander {
    my ($self, $raster, $at, $how) = @_;
    my ($r, $top, $foot) = @{$self}{qw/r top engines/};
    my $all = $top - $foot;
    my ($deck, $lid) = ($foot + 0.1 * $all, $foot + 0.5 * $all);
    $self->_bells($raster, $at, $how);
    $self->_struts($raster, $at, $foot + 0.42 * $all, $deck + 0.2);
    _round($raster, $at, $deck, $lid, $r * 0.96, $r, 0x7a5a1c, 0xffd879, 0x4a330c);
    for my $seam (-0.5, 0.05, 0.55) {
        $raster->line($at->($deck, $seam * $r), $at->($lid, $seam * $r * 1.04), 1, 0x6b4c14, 0.7);
    }
    $raster->line($at->($lid, -$r), $at->($lid, $r), 1.5, 0x2a2f36, 0.9);
    _round($raster, $at, $lid, $top - 0.16 * $all, $r * 0.72, $r * 0.66, 0x6d7681, 0xf2f5f8, 0x39414b);
    _round($raster, $at, $top - 0.16 * $all, $top, $r * 0.66, $r * 0.3, 0x6d7681, 0xe4e9ee, 0x39414b);
    $raster->poly([ $at->($lid + 0.12 * $all, -0.42 * $r, $lid + 0.26 * $all, -0.36 * $r, $lid + 0.26 * $all, -0.02 * $r, $lid + 0.12 * $all, -0.02 * $r) ], 0x0e1722, 0.95);
    $raster->line($at->($top, 0.1 * $r), $at->($top + 0.14 * $all, 0.16 * $r), 1, 0xc0c8d0);
    return;
}

# How far its legs are open, so high up.
sub spread {
    my ($self, $altitude) = @_;
    my ($from, $to) = @{ +UNFOLD };
    my $open = ($from - $altitude) / ($from - $to);
    return $open < 0 ? 0 : $open > 1 ? 1 : $open;
}

sub draw {
    my ($self, $raster, $at, $how) = @_;
    return $self->{draw}->($self, $raster, $at, $how);
}

1;

__END__

=head1 NAME

Rocket::Touchdown::CLI::Craft - a type of vehicle, drawn

=head1 VERSION

Version 0.04

=head1 SYNOPSIS

    use Rocket::Touchdown::CLI::Craft;

    my $craft = Rocket::Touchdown::CLI::Craft->of('lander');
    $craft->draw($raster, sub {
        my @spot;                               # of a point along and across it
        while (@_) { push @spot, 100 + $_[1], 200 - $_[0]; splice @_, 0, 2 }
        return @spot;
    }, { gimbal => 0, places => [ -1, 1 ], lit => 1, out => 0, open => 1, fine => 1 });

=head1 DESCRIPTION

What each of L<Rocket::Touchdown/vehicles> looks like. One that nobody has drawn looks
like the first.

=head1 CONSTANTS

=head2 UNFOLD

The altitudes where legs that fold begin to open and are open.

=head1 METHODS

=head2 of

    my $craft = Rocket::Touchdown::CLI::Craft->of($name);

There is one of each.

=head2 draw

    $craft->draw($raster, $at, $how);

Draw it, with a function that has the place on the raster of points along its axis from
its feet and to its right, in metres. How it is: the C<gimbal>'s angle, the C<places> of
its engines to the right, whether they are C<lit>, a bit for each that is C<out>, how far
its legs are C<open>, and whether there is room for what is C<fine>.

=head2 constants

=head2 tall

=head2 top

=head2 engines

=head2 radius

=head2 unit

L<Rocket::Touchdown/constants> of it; how tall it is to draw; where its top and its
engines are, from its feet; its radius; and its size next to the first.

=head2 broad

    my $times = $craft->broad($big);

How much wider to draw it than it is, when it is drawn so much bigger.

=head2 spread

    my $open = $craft->spread($altitude);

How far its legs are open so high up, from 0 to 1.

=head2 blend

    my $rgb = Rocket::Touchdown::CLI::Craft::blend($from, $to, $share);

A colour between two.

=head1 SEE ALSO

L<Rocket::Touchdown::CLI>, L<Rocket::Touchdown::CLI::Scene>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
