use v5.36;
use Test2::V0;

use Math::BigInt;
use Test2::Tools::FastCheck::Random;
use Test2::Tools::FastCheck::Random::XorShift128Plus;

# Gives the chosen numbers, in [0, 2**32[, instead of random ones
package Draws {
    sub new ($class, @numbers) { bless { numbers => \@numbers }, $class }

    sub clone ($self) { $self }

    sub next ($self) {
        die "no number is left\n" unless @{ $self->{numbers} };
        return shift(@{ $self->{numbers} }) - 2147483648;
    }
}

my $XorShift = 'Test2::Tools::FastCheck::Random::XorShift128Plus';

sub drawn ($method, $min, $max, @numbers) {
    my $draws = Draws->new(@numbers);
    my $value = Test2::Tools::FastCheck::Random->new($draws)->$method($min, $max);
    return [ "$value", scalar @{ $draws->{numbers} } ];
}

# To be uniform, the last numbers are drawn again when they do not fill the range once more
subtest 'next_int' => sub {
    is drawn(next_int => 0, 2, 4294967294), [ 2, 0 ], 'the last number accepted for 3 values';
    is drawn(next_int => 0, 2, 4294967295, 4), [ 1, 0 ], 'the first one rejected';
    is drawn(next_int => -5, 4294967290, 7), [ 2, 0 ], '2**32 values';

    my $max = 2 * 4294967296 + 4;
    is drawn(next_int => 0, $max, 1, 9), [ 4294967305, 0 ], 'more than 32 bits';
    is drawn(next_int => 0, $max, 2, 4), [ $max, 0 ], 'the largest value';
    is drawn(next_int => 0, $max, 2, 5, 0, 1), [ 1, 0 ], 'larger than it, so drawn again';
};

for my $method (qw(next_int64 next_big_int)) {
    my sub range ($min, $max) {
        return $method eq 'next_big_int' ? map { Math::BigInt->new($_) } $min, $max : ($min, $max);
    }

    subtest $method => sub {
        my @ten = range(10, 19);
        is drawn($method => @ten, 3), [ 13, 0 ], 'smaller than the number of values';
        is drawn($method => @ten, 10), [ 10, 0 ], 'as large as it';
        is drawn($method => @ten, 4294967289), [ 19, 0 ], 'the last number accepted';
        is drawn($method => @ten, 4294967290, 3), [ 13, 0 ], 'the first one rejected';
        is drawn($method => @ten, 4294967295, 4294967290, 12), [ 12, 0 ], 'rejected twice';
        is drawn($method => range(0, 4294967295), 7, 9), [ 7, 1 ], '2**32 values need one number';

        # 2**64 is 25 more than a multiple of 2**32 + 5
        my @large = range(10, 4294967296 + 14);
        is drawn($method => @large, 1, 2), [ 4294967308, 0 ], 'more than 32 bits';
        is drawn($method => @large, 1, 5), [ 10, 0 ], 'as large as the number of values';
        is drawn($method => @large, 4294967295, 4294967270), [ 4294967310, 0 ],
           'the last number accepted, with 64 bits';
        is drawn($method => @large, 4294967295, 4294967271, 0, 3), [ 13, 0 ],
           'the first one rejected, with 64 bits';
    };
}

subtest 'state' => sub {
    my $random = Test2::Tools::FastCheck::Random->new($XorShift->new(42));
    is $random->get_state, [ -1, -43, 42, 0 ], 'signed 32-bit integers, as in pure-rand';
    is Test2::Tools::FastCheck::Random->new(Draws->new)->get_state, undef,
       'not required from a custom random generator';

    is bless([ 0x7fffffff, 0 ], $XorShift)->next, 2147483647, 'the largest number';
    is bless([ 0x80000000, 0 ], $XorShift)->next, -2147483648, 'the smallest one';
    is bless([ 0x80000000 << 32, 0x7fffffff ], $XorShift)->get_state,
       [ -2147483648, 0, 0, 2147483647 ], 'the same limits in the state';
};

done_testing;
