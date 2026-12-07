package TestKaleidoscopes;
use 5.010;
use strict;
use warnings;

# What the tests of a frame, of the two checks and of a video share: three
# lists of colours, six seeds, and each of the five arrangements named as
# the nine numbers the door for the mirrors takes.

my @lists = (
    [ '#ff0044', '#ffd400', '#0b3d91' ],
    [ '#0d1b2a', '#e0e1dd', '#f77f00', '#2a9d8f', '#e63946' ],
    [ '#111111', '#f5f5f5' ],
);
sub lists { @lists }
sub seeds { qw(tulip amber 7 glass north-kite 2026) }

# kind, copies, turn, part of the side as two numbers, a rectangle's shape
# as two, whether it stands, and the corner at the middle.
my %mirrors = (
    'a rosette of 5'        => [ 0, 5, 3, 0, 0, 0, 0, 0, 0 ],
    'a rosette of 12'       => [ 0, 12, 7, 0, 0, 0, 0, 0, 0 ],
    'a rectangle'           => [ 1, 0, 2, 1, 4, 2, 3, 1, 2 ],
    'a 45-45-90 triangle'   => [ 2, 0, 6, 1, 3, 1, 1, 0, 1 ],
    'a 60-60-60 triangle'   => [ 3, 0, 10, 1, 4, 1, 1, 0, 2 ],
    'a 30-60-90 triangle'   => [ 4, 0, 14, 2, 5, 1, 1, 0, 1 ],
);
sub mirrors { map { [ $_, $mirrors{$_} ] } sort keys %mirrors }

sub made {
    my (%how) = @_;
    return Video::Kaleidoscope::_kaleidoscope(colours => $lists[0], seed => 'tulip', size => 64, seconds => 1, %how);
}

# The colours a picture is drawn in, as three bytes each: those given, and
# after them ink and light.
sub palette {
    my (@colours) = @_;
    return ((map { [ Video::Kaleidoscope::_colour($_) ] } @colours), [ 22, 22, 30 ], [ 255, 255, 255 ]);
}

# How many different pixels a frame has.
sub different {
    my ($rgba) = @_;
    my %seen;
    $seen{$_} = 1 for unpack '(a4)*', $rgba;
    return scalar keys %seen;
}

1;
