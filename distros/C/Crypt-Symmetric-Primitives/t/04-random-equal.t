#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Crypt::Symmetric::Primitives qw(random_bytes equal);

# The two functions that are public here and were test doors where they came
# from.

for my $n (0, 1, 65536) {
    my $bytes = random_bytes($n);
    is(length $bytes, $n, "$n bytes asked for, $n given");
    ok(!utf8::is_utf8($bytes), "$n bytes are bytes");
}
is(random_bytes(0), '', 'no bytes is the empty string');
ok(defined random_bytes(0), 'which is defined');
isnt(random_bytes(32), random_bytes(32), 'two calls differ');
is(length random_bytes('16'), 16, 'a length given as text is a length');
is(length random_bytes(16 * 1024 * 1024), 16 * 1024 * 1024, '16 MiB is the most that can be asked for');

{
    Crypt::Symmetric::Primitives::_random_fails(1);
    my $bytes = eval { random_bytes(32) };
    my $error = $@;
    my $none  = eval { random_bytes(0) };
    my $empty = $@;
    Crypt::Symmetric::Primitives::_random_fails(0);
    is($bytes, undef, 'a source that fails gives no bytes');
    like($error, qr/\Athe system gave no random bytes at /, 'and the call croaks saying so');
    is($none, undef, 'nor does it give the empty string');
    like($empty, qr/\Athe system gave no random bytes at /, 'a failing source fails whatever is asked of it');
    is(length random_bytes(32), 32, 'the system source is back afterwards');
}

my $length = qr/\Arandom_bytes: a length is a whole number from 0 to 16777216 at /;
my @refusals = (
    [ sub { random_bytes() },                     qr/\AUsage: Crypt::Symmetric::Primitives::random_bytes\(len\)/, 'no length at all' ],
    [ sub { random_bytes(undef) },                $length, 'undef' ],
    [ sub { random_bytes(-1) },                   $length, 'a length below zero' ],
    [ sub { random_bytes(16 * 1024 * 1024 + 1) }, $length, 'a byte more than 16 MiB' ],
    [ sub { random_bytes(2**32 + 16) },           $length, 'a length past 32 bits, which is not taken for 16' ],
    [ sub { random_bytes(1.5) },                  $length, 'a length with a fraction' ],
    [ sub { random_bytes('many') },               $length, 'a word' ],
    [ sub { random_bytes('') },                   $length, 'the empty string' ],
    [ sub { random_bytes([ 16 ]) },               $length, 'a reference' ],
    [ sub { random_bytes(18446744073709551615) }, $length, 'a whole number too big to hold signed' ],
    [ sub { random_bytes(9**9**9) },              $length, 'infinity' ],
    [ sub { random_bytes(-9**9**9) },             $length, 'infinity below zero' ],
    [ sub { random_bytes(-sin(9**9**9)) },        $length, 'what is not a number' ],
    [ sub { random_bytes(1e300) },                $length, 'a number far past any whole one that is held exactly' ],
    [ sub { random_bytes(-1e300) },               $length, 'and one as far below' ],
    [ sub { random_bytes('-1') },                 $length, 'a length below zero that is written as text' ],
    [ sub { random_bytes(9007199254740993) },     $length, 'an integer one past the last that a fraction holds exactly' ],
    [ sub { random_bytes(-9007199254740993) },    $length, 'and one as far below zero' ],
    [ sub { random_bytes(*STDOUT) },              $length, 'a filehandle' ],
    [ sub { my $word = 'many'; { no warnings 'numeric'; my $once = $word + 0 } random_bytes($word) },
                                                  $length, 'a word that has been used as a number' ],
    [ sub { equal('one') },                       qr/\AUsage: Crypt::Symmetric::Primitives::equal\(a, b\)/, 'one string to compare' ],
    [ sub { equal("\x{263a}", 'abc') },           qr/\AWide character/, 'a character above 255 in the first string' ],
    [ sub { equal('abc', "\x{263a}") },           qr/\AWide character/, 'a character above 255 in the second string' ],
    [ sub { equal([ 'abc' ], 'abc') },            qr/\Aa reference is not bytes/, 'a reference' ],
);
for my $case (@refusals) {
    my ($code, $pattern, $name) = @$case;
    my $lived = eval { $code->(); 1 };
    ok(!$lived, "$name is refused");
    like($@, $pattern, "$name says why");
}

# Numbers that are held in ways of their own, and are the whole number they
# say all the same.
{
    is(length random_bytes('+16'), 16, 'a length written with a plus sign is that length');
    is(random_bytes('-0'), '', 'and nothing written with a minus sign is nothing');
    my $text = '16';
    my $root = sqrt $text;
    is(length random_bytes($text), 16, 'text that has been used as a fraction is still the whole number it says');
    my $count = 16;
    my $half  = $count + 0.5;
    is(length random_bytes($count), 16, 'and so is a whole number that has been used as one');
}

ok(equal('the same', 'the same'), 'equal strings are equal');
is(equal('the same', 'the same'), 1, 'and the answer is 1');
is(equal('xhe same', 'the same'), '', 'a first byte that differs is the empty string');
is(equal('the same', 'the samf'), '', 'and so is a last byte that differs');
is(equal('the same', 'the same') + 0, 1, 'equal is 1 as a number');
{
    no warnings 'numeric';
    is(equal('the same', 'the samf') + 0, 0, 'and unequal is 0 as a number');
}

is(equal('abc', 'abcd'), '', 'a string is not equal to a longer one that begins with it');
is(equal('abcd', 'abc'), '', 'nor the longer to the shorter');
is(equal('short', 'a good deal longer than that'), '', 'two lengths are not equal');
is(equal('', 'a'), '', 'nothing is not something');
is(equal("\0", ''), '', 'a zero byte is a byte');

ok(equal('', ''), 'two empty strings are equal');
is(equal("a\0b", "a\0b"), 1, 'a zero byte inside does not end the comparing');
is(equal("a\0b", "a\0c"), '', 'and what follows one is compared');

{
    my $all   = join '', map { chr } 0 .. 255;
    my @blind = grep {
        my $other = $all;
        substr($other, $_, 1) = chr((ord(substr $all, $_, 1) + 1) % 256);
        equal($all, $other);
    } 0 .. 255;
    is_deeply(\@blind, [], 'a change at any one of 256 places is seen');
    is(equal($all, "$all"), 1, 'and a copy of all 256 byte values is equal');
}

{
    my $plain = "caf\xe9";
    my $wide  = $plain;
    utf8::upgrade($wide);
    is(equal($wide, $plain), 1, 'a string perl holds upgraded is compared as the same bytes');
    ok(utf8::is_utf8($wide), 'and is left as it was held');
}

{
    my @warned;
    local $SIG{__WARN__} = sub { push @warned, $_[0] };
    is(equal(undef, ''), 1, 'undef is the empty string');
    is(scalar @warned, 1, 'with one warning, as it is in every other argument');
}

done_testing;
