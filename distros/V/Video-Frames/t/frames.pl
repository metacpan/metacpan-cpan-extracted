use 5.010;
use strict;
use warnings;

# The test frames, each made from nothing by a written rule. No photograph
# and no clip from elsewhere: a frame is a name, a size and a rule.
#
#     my $rgba = TestFrames::frame('ramp-across', 64, 48);
#     my @names = TestFrames::names();

package TestFrames;

my $state;

sub seeded { $state = $_[0] % 2147483648 }

sub drawn {
    $state = ((($state >> 16) * 1103515245 % 32768) * 65536 + ($state & 65535) * 1103515245 + 12345) % 2147483648;
    return $state >> 8;
}

sub held { my ($x) = @_; $x < 0 ? 0 : $x > 255 ? 255 : int $x }

# A number as a perl whose numbers are 8 bytes holds it. Where they are
# longer, each step of a sum is brought back to 8 bytes, so that a rule
# makes the same frame on every perl.
my $long = length(pack 'F', 0) > 8;
sub d { $long ? unpack('d', pack 'd', $_[0]) : $_[0] }

our %RULE;
our @NAMES;

BEGIN {
    %RULE = (
        'flat-grey'   => sub { (128, 128, 128) },
        'flat-red'    => sub { (220, 30, 40) },
        'flat-black'  => sub { (0, 0, 0) },
        'flat-white'  => sub { (255, 255, 255) },
        'ramp-across' => sub { my ($x, $y, $w, $h) = @_; my $v = int(255 * $x / ($w - 1)); ($v, $v, $v) },
        'ramp-down'   => sub { my ($x, $y, $w, $h) = @_; my $v = int(255 * $y / ($h - 1)); ($v, int($v / 2) + 60, 255 - $v) },
        'slope'       => sub { my ($x, $y, $w, $h) = @_; my $v = int(255 * ($x + $y) / ($w + $h - 2)); ($v, 255 - $v, int($v / 3) + 80) },
        'bars'        => sub {
            my ($x, $y, $w, $h) = @_;
            my @bar = ([ 255, 255, 255 ], [ 255, 255, 0 ], [ 0, 255, 255 ], [ 0, 255, 0 ],
                       [ 255, 0, 255 ], [ 255, 0, 0 ], [ 0, 0, 255 ], [ 0, 0, 0 ]);
            @{ $bar[ int(8 * $x / $w) ] };
        },
        'discs'       => sub {
            my ($x, $y, $w, $h) = @_;
            my @at = ([ 0.3, 0.3, 0.22, 255, 0, 68 ], [ 0.7, 0.4, 0.25, 255, 212, 0 ], [ 0.5, 0.75, 0.2, 11, 61, 145 ]);
            my @c = (20, 24, 40);
            for my $d (@at) {
                my ($dx, $dy) = (d($x - d(d($d->[0]) * $w)), d($y - d(d($d->[1]) * $h)));
                my $r = d(d($d->[2]) * ($w < $h ? $w : $h));
                @c = @$d[ 3 .. 5 ] if d(d($dx * $dx) + d($dy * $dy)) <= d($r * $r);
            }
            @c;
        },
        'edges'       => sub {
            my ($x, $y) = @_;
            my $on = (($x >> 1) ^ ($y >> 2)) & 1 ? ((($x * 7 + $y * 13) % 11) < 6) : ((($x + 3 * $y) % 5) < 2);
            $on ? (16, 16, 16) : (240, 240, 232);
        },
        'chequer'     => sub { my ($x, $y) = @_; (($x ^ $y) & 1) ? (255, 255, 255) : (0, 0, 0) },
        'blend'       => sub {
            my ($x, $y, $w, $h) = @_;
            my ($u, $v) = (d($x / $w), d($y / $h));
            my ($nu, $nv) = (d(1 - $u), d(1 - $v));
            (held(d(d(d(255 * $u) * $nv) + d(40 * $v))), held(d(d(200 * $v) + d(30 * $nu))), held(d(d(145 * $nu) + d(d(90 * $u) * $v))));
        },
        (map {
            my $strength = $_;
            ("noise-$strength" => sub {
                my ($x, $y, $w, $h) = @_;
                my $base = int(d(d(128 + d(60 * d(d($x / $w) - 0.5))) + d(40 * d(d($y / $h) - 0.5))));
                map { held($base + (drawn() % (2 * $strength + 1)) - $strength) } 1 .. 3;
            })
        } 2, 8, 24, 64, 255),
    );
    @NAMES = sort keys %RULE;
}

sub names { @NAMES }

# The frame of a name at a size, as RGBA. The fourth byte is 255.
sub frame {
    my ($name, $width, $height) = @_;
    my $rule = $RULE{$name} or die "no test frame is called $name";
    my $seed = 0;
    $seed = ($seed * 31 + ord) % 2147483648 for split //, "$name $width $height";
    seeded($seed);
    my $rgba = '';
    for my $y (0 .. $height - 1) {
        for my $x (0 .. $width - 1) {
            $rgba .= pack 'C4', $rule->($x, $y, $width, $height), 255;
        }
    }
    return $rgba;
}

1;
