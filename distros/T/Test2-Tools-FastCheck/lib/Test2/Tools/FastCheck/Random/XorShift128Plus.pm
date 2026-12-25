package Test2::Tools::FastCheck::Random::XorShift128Plus;

use v5.36;

# Ported from pure-rand v8.4.2: src/generator/xorshift128plus.ts
#
# The original handles two 64-bit words as four 32-bit integers, here we directly
# use the unsigned 64-bit integers of perl: [ s0, s1 ].

my @JUMPS = (1667051007, 2321340297, 1548169110, 304075285);

sub new ($class, $seed) {
    my $s = $seed & 0xffffffff;
    return bless [ (0xffffffff << 32) | ($s ^ 0xffffffff), $s << 32 ], $class;
}

sub clone ($self) { bless [@$self], ref $self }

# Returns a signed 32-bit integer
sub next ($self) {
    my ($s0, $s1) = @$self;
    my $x   = $s0 ^ ($s0 << 23);
    my $out = (($s0 & 0xffffffff) + ($s1 & 0xffffffff)) & 0xffffffff;

    $self->[0] = $s1;
    $self->[1] = $x ^ $s1 ^ ($x >> 18) ^ ($s1 >> 5);

    return $out >= 0x80000000 ? $out - 4294967296 : $out;
}

sub jump ($self) {
    my ($s0, $s1) = @$self;
    my ($n0, $n1) = (0, 0);

    for my $jump (@JUMPS) {
        my $bits = $jump;

        for (1 .. 32) {
            if ($bits & 1) {
                $n0 ^= $s0;
                $n1 ^= $s1;
            }

            $bits >>= 1;
            my $x = $s0 ^ ($s0 << 23);
            ($s0, $s1) = ($s1, $x ^ $s1 ^ ($x >> 18) ^ ($s1 >> 5));
        }
    }

    @$self = ($n0, $n1);
    return;
}

# Same layout as pure-rand: [ s01, s00, s11, s10 ] as signed 32-bit integers
sub get_state ($self) {
    return [
        map { $_ >= 0x80000000 ? $_ - 4294967296 : $_ }
            map { ($_ >> 32, $_ & 0xffffffff) } @$self
    ];
}

1;
