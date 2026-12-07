#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Kaleidoscope;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));

sub stream  { [ Video::Kaleidoscope::_stream(@_) ] }
sub hash_of { (Video::Kaleidoscope::_stream('', $_[0], 1, 3))[0] }

# The two generators against numbers their authors' own program wrote:
# the first thousand for each of eight seeds.
{
    my $file = File::Spec->catfile($here, 'data', 'random', 'vectors.txt');
    open my $fh, '<', $file or die "cannot read $file: $!";
    my $lines = 0;
    while (my $line = <$fh>) {
        my ($generator, $seed, @want) = split ' ', $line;
        $lines++;
        is(scalar @want, 1000, "$generator from $seed has a thousand numbers written down");
        my $got = stream('', $seed, 1000, $generator eq 'splitmix64' ? 1 : 2);
        my ($first) = grep { $got->[$_] ne $want[$_] } 0 .. 999;
        ok(!defined $first, "and they are the numbers made here")
            or diag "number $first is $got->[$first] and should be $want[$first]";
    }
    close $fh;
    is($lines, 16, 'eight seeds for each of the two generators');
}

# FNV-1a of 64 bits against its published vectors.
{
    my %published = (
        ''       => 'cbf29ce484222325',
        'a'      => 'af63dc4c8601ec8c',
        'b'      => 'af63df4c8601f1a5',
        'foo'    => 'dcb27518fed9d577',
        'foobar' => '85944171f73967e8',
        "\0"     => 'af63bd4c8601b7df',
    );
    is(hash_of($_), $published{$_}, 'the hash of ' . (length $_ ? $_ eq "\0" ? 'one zero byte' : "\"$_\"" : 'nothing')) for sort keys %published;
}

# A stream begins from the hash of its name, a zero byte, and the seed.
{
    for my $pair ([ 'shapes', 'tulip' ], [ 'motion', '' ], [ 'a', "\0\xff" ]) {
        my ($name, $seed) = @$pair;
        my $by_hand = stream('', hash_of("$name\0$seed"), 20, 2);
        is_deeply(stream($name, $seed, 20), $by_hand, "the stream \"$name\" of a seed of " . length($seed) . ' bytes');
    }
    isnt(stream('shapes', 'tulip', 1)->[0], stream('motion', 'tulip', 1)->[0], 'two names with one seed are two streams');
    isnt(stream('ab', 'c', 1)->[0], stream('a', 'bc', 1)->[0], 'and so are ab with c and a with bc');
    isnt(stream('a', 'tulip', 1)->[0], stream('a', 'Tulip', 1)->[0], 'and one name with two seeds');
    is_deeply(stream('a', 'tulip', 8), [ @{ stream('a', 'tulip', 16) }[ 0 .. 7 ] ], 'a stream is the same each time it is begun');
}

# A number below n is below n, and each comes up as often as the others.
{
    for my $n (1, 2, 3, 7, 10, 16, 1000, 4294967295) {
        my ($over, @counts) = Video::Kaleidoscope::_below('below', "seed $n", $n, 1_000_000);
        is($over, 0, "a million numbers below $n are all below it");
        if ($n == 3) {
            my @far = grep { abs($counts[$_] / 1_000_000 - 1 / 3) > 0.01 } 0 .. 2;
            ok(!@far, 'and each of the three comes up within a hundredth of a third') or diag "@counts[0 .. 2]";
        }
        if ($n == 1) {
            is($counts[0], 1_000_000, 'and below 1 there is only 0');
        }
    }
    is((Video::Kaleidoscope::_below('below', 'seed', 0, 10))[1], 10, 'below 0 there is 0, and nothing is drawn for ever');
}

# 64 bits at and above the largest multiple of n are thrown away.
{
    my @from = Video::Kaleidoscope::_below_from(3, 'ffffffffffffffff', 'fffffffffffffffe', '0000000000000007');
    is_deeply(\@from, [ 1, 2 ], 'for 3 the last number of all is thrown away and the one before it is kept');
    @from = Video::Kaleidoscope::_below_from(7, 'ffffffffffffffff', 'fffffffffffffffe', 'fffffffffffffffd');
    is_deeply(\@from, [ 2, 6 ], 'for 7 the last two are thrown away');
    @from = Video::Kaleidoscope::_below_from(16, 'ffffffffffffffff');
    is_deeply(\@from, [ 0, 15 ], 'for 16 nothing is');
    @from = Video::Kaleidoscope::_below_from(10, 'fffffffffffffffa', 'fffffffffffffff9');
    is_deeply(\@from, [ 1, 9 ], 'for 10 the last six are');
    @from = Video::Kaleidoscope::_below_from(3, 'ffffffffffffffff');
    is_deeply(\@from, [], 'and where every draw is thrown away nothing is given');
}

# A number between two.
{
    my @range = Video::Kaleidoscope::_between('between', 'seed', -3, 3, 100_000);
    is_deeply(\@range, [ -3, 3 ], 'numbers from -3 to 3 reach both and pass neither');
    @range = Video::Kaleidoscope::_between('between', 'seed', 5, 5, 100);
    is_deeply(\@range, [ 5, 5 ], 'from 5 to 5 there is 5');
    @range = Video::Kaleidoscope::_between('between', 'seed', 9, 2, 100);
    is_deeply(\@range, [ 9, 9 ], 'and from 9 down to 2 there is 9');
    @range = Video::Kaleidoscope::_between('between', 'seed', -2147483648, 2147483647, 100_000);
    cmp_ok($range[0], '<', -2_000_000_000, 'across all of 32 bits the least is far down');
    cmp_ok($range[1], '>', 2_000_000_000, 'and the most is far up');
}

done_testing;
