#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels;

# How long a stream is, where nothing else says. The pixels of a PNG are
# unpacked into room whose size its header gives. The text of one, and its
# colour profile, are packed too, and nothing gives their size. So such a
# stream is first only measured: read to its end with every check made and
# no byte written, and with no memory asked for. Room of that size is then
# made and the stream is read into it.
#
# t/50-inflate.t holds the reading to the two RFCs, and holds the measuring
# to the reading for every stream it writes. Here is what the measuring has
# of its own: the most it will count to, the check it leaves to the reading,
# and that it asks for no memory however much a stream says it holds.

eval { alarm 300 };

my $refused = 'not a picture of a kind read here, or not a whole one';

# What the engine says a stream holds, where it may hold no more than $most:
# "ok" and the number, or its words.
sub measured {
    my ($stream, $most) = @_;
    my @got = Image::Pixels::_inflate_length($stream, $most // 4294967295);
    return "ok $got[1]" if @got == 2 && $got[0] eq 'ok' && defined $got[1];
    return $got[0] if @got == 1;
    return 'neither: ' . join ' ', map { defined $_ ? $_ : 'undef' } @got;
}

sub said { my ($code) = @_; return eval { $code->(); 1 } ? 'no croak' : $@ }

# The check that ends a stream: two sums of the bytes it holds.
sub check {
    my ($low, $high) = (1, 0);
    for my $byte (unpack 'C*', $_[0]) {
        $low  = ($low + $byte) % 65521;
        $high = ($high + $low) % 65521;
    }
    return pack 'n n', $high, $low;
}

# ---- a stream of each kind of block ------------------------------------------

# A text of 300 letters and a stream of it in each kind of block there is,
# as t/60-abi.t has them: the first written here, the other two written by
# the common library, once, and kept as they came.
my $letters = do {
    my $state = 20261129;
    my @from  = split //, "eeeeeeeeeeeettttttttaaaaaaaoooooooiiiiiinnnnnnsssssrrrrrhhhhlllddcu  \n";
    join '', map { $state = ($state * 1664525 + 1013904223) % 4294967296; $from[ ($state >> 8) % @from ] } 1 .. 300;
};
my %stream = (
    'not packed' => "\x78\x01\x01" . pack('v v', length $letters, 0xFFFF ^ length $letters) . $letters . check($letters),
    'in the fixed codes' => pack('H*',
    '78014bcd4bcd4f2c4ecdcc2fc9e44a4c4d4dcd5348cd4b49cccb2fce4ccd294e2d4a4c050a7295649494a4a6660295e6' .
    '9516972416979494e4a4028580ba7272f212534b328b5213137332808a525381a62516e70195e7e71597e467a62a0015' .
    '95002d014ae6e5e7a7e627a70289d422a07c625166517e497e4a51716a49514e4e717e09574a5e49a602d0c4cc94a2bc' .
    'a2bce2e4e2cca262aed4cce2c40ca0ddf989f9a919f95c459989a940f34bf281ce4ccdcbc9cf4ccc00999f023414e8b8' .
    '9c7ca0f3121313f33215f28b53538b32f33272f28af2f333804e4cce48cc494d290132521512f3801ecac8cfcc2b013a' .
    '4b210fe8da9c7ca0b6d4c4fce2bc927ca0b7735233327332f212817ecbc84fce2b4a2c020057507978'),
    'bringing its own codes' => pack('H*',
    '78da158f418a45410803f77d8abe9abc0e28880175eeff331b118db182026d10dc3806a02eea59710239688386677d17' .
    '0849eb6fd66677131ae92ab30c1b0db3748900b9d994e4ac5906ae44ab275a16097e50416b6f1dcde5ebc176e670cfab' .
    '8d2bc7785d5df34df41cc498eb378d709e0e83fc97c24425c3fcdfffc9547049e19959c5e5001de5594dba103fb7c45b' .
    '35b8560ae48c5a61dd126d5267304e2d153be1915ea66cceafdafa0757507978'),
);
{
    my %kind = map { $_ => (ord(substr $stream{$_}, 2, 1) >> 1) & 3 } keys %stream;
    is_deeply(\%kind, { 'not packed' => 0, 'in the fixed codes' => 1, 'bringing its own codes' => 2 }, 'three streams of 300 letters, one of each kind of block');
}

for my $how (sort keys %stream) {
    my $packed = $stream{$how};
    is(measured($packed), 'ok 300', "the stream $how is measured as the 300 bytes it holds");
    is_deeply([ Image::Pixels::_inflate($packed, 300) ], [ 'ok', $letters ], 'which is the room it is then read into');
    is(measured($packed, 300), 'ok 300', 'it is measured when exactly 300 are allowed');
    is_deeply([ grep { measured($packed, $_) ne $refused } 299, 150, 1, 0 ], [], 'and is refused when one fewer is, or half as many, or one, or none');
    is(measured($packed, 301), 'ok 300', 'more allowed than it holds is still what it holds');

    my @early = grep { measured(substr $packed, 0, $_) ne $refused } 0 .. length($packed) - 1;
    is_deeply(\@early, [], 'cut short at any of its ' . length($packed) . ' bytes it is refused, its four bytes of check among them');

    # The check is the reading's to look at. A stream whose check is wrong
    # is measured all the same, and is then refused when it is read.
    my @wrong;
    for my $at (1 .. 4) {
        my $changed = $packed;
        substr($changed, -$at, 1) = chr(ord(substr $changed, -$at, 1) ^ 0x55);
        push @wrong, "byte $at from the end: measured " . measured($changed) unless measured($changed) eq 'ok 300';
        push @wrong, "byte $at from the end: read" unless (Image::Pixels::_inflate($changed, 300))[0] eq $refused;
    }
    is_deeply(\@wrong, [], 'with any byte of its check changed it is measured as it was, and the reading refuses it');
    is(measured($packed . 'and more'), 'ok 300', 'and what comes after the check is nothing to it');
}

# ---- nothing, and what is no stream -------------------------------------------

{
    my $nothing = "\x78\xDA\x03\x00\x00\x00\x00\x01";
    is(measured($nothing), 'ok 0', 'a stream that holds nothing is measured as nothing');
    is(measured($nothing, 0), 'ok 0', 'where nothing is allowed as well');
    is_deeply([ grep { measured($_) ne $refused } '', 'x', 'not a stream', "\x78\x01", "\x78\x01\x01\x00\x00", "\x78\x02" . substr($nothing, 2),
                                                 "\x79\xDA" . substr($nothing, 2), "\x78\xFA" . substr($nothing, 2) ], [],
        'no bytes, words, a stream that stops after its first two bytes and one with a wrapper that is not one are each refused');
}

# ---- a stream that says it holds a great deal ----------------------------------

# One letter and then the same letter copied, 258 at a time, in the fixed
# codes of RFC 1951. Each copy is thirteen bits, so a stream of some hundred
# thousand bytes holds twenty million. It is what a file is made of that is
# sent to use up the memory of whoever opens it.
sub code { my ($value, $count) = @_; return join '', map { ($value >> $_) & 1 } reverse 0 .. $count - 1 }
sub copies {
    my ($count) = @_;
    my $bits = '1' . '10' . code(0x30 + ord 'a', 8) . (code(0xC0 + 5, 8) . code(0, 5)) x $count . code(0, 7);
    return "\x78\x01" . pack 'b*', $bits;
}

{
    my $holds  = 'a' x (1 + 258 * 100);
    my $packed = copies(100) . check($holds);
    is(measured($packed), 'ok ' . length $holds, 'a letter and a hundred copies of what went before is measured as ' . length($holds) . ' bytes');
    is_deeply([ Image::Pixels::_inflate($packed, length $holds) ], [ 'ok', $holds ], 'and is read as that many of the letter');
    is(measured($packed, length $holds), 'ok ' . length $holds, 'it is measured when exactly that many are allowed');
    is(measured($packed, length($holds) - 1), $refused, 'and refused when one fewer is, which stops it in the last of its copies');
    is(measured($packed, length($holds) - 258), $refused, 'or a whole copy fewer');
    is(measured($packed, 0), $refused, 'or none, which stops it at its first letter');
}

{
    my $many   = 77_520;
    my $length = 1 + 258 * $many;
    # Its check is four bytes of nothing: no room this test makes is ever
    # read into, so nobody looks.
    my $packed = copies($many) . "\0\0\0\0";
    cmp_ok(length $packed, '<', 130_000, 'a stream of ' . length($packed) . ' bytes');
    cmp_ok($length, '>', 16_777_216, "says it holds $length, which is more than 16 MiB");

    Image::Pixels::_allocator_hook(-1);
    my $whole = measured($packed);
    my $asked = Image::Pixels::_allocator_calls();
    Image::Pixels::_allocator_restore();
    is($whole, "ok $length", 'it is measured as that');
    is($asked, 0, 'with no memory asked for');

    Image::Pixels::_allocator_hook(0);
    my $starved = measured($packed);
    Image::Pixels::_allocator_restore();
    is($starved, "ok $length", 'so it is measured the same when there is none to be had');

    is(measured($packed, 16_777_216), $refused, 'where 16 MiB is the most allowed it is refused');
    is(measured($packed, $length), "ok $length", 'and it is measured where exactly what it holds is');
    is(measured($packed, $length - 1), $refused, 'and not where one fewer is');
}

# ---- what it is asked with ------------------------------------------------------

{
    my $packed = $stream{'not packed'};
    for my $bad (-1, 1.5, 'many', '', [], 4294967296) {
        like(said(sub { Image::Pixels::_inflate_length($packed, $bad) }), qr/\A_inflate_length: the most is a whole number from 0 to 4294967295 at /,
            'not a most to ask with: ' . (ref $bad ? 'a list' : "'$bad'"));
    }
    like(said(sub { Image::Pixels::_inflate_length($packed) }), qr/\AUsage: Image::Pixels::_inflate_length\(bytes, most\) at /, 'it takes a stream and a most');
    like(said(sub { Image::Pixels::_inflate_length("\x{100}", 1) }), qr/\AWide character /, 'and a stream is bytes');
}

is(Image::Pixels::_allocator_live(), 0, 'and when all of it is done, nothing of this module\'s is held');

done_testing;
