#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels;

# The engine unpacks one thing: the zlib stream a PNG keeps its pixels in
# (RFC 1950 round RFC 1951), into room of exactly the length it is told. Here
# it is given streams by themselves. They are written bit by bit in this
# file, from the two RFCs, so that each can go wrong in one chosen way, and
# then, where the common library is at hand, written by it as well.
#
# Where that library is at hand it is also asked what it makes of every
# stream written here, so that a stream this file calls sound is one, and one
# it calls unsound is not merely one that this file wrote badly.

eval { alarm 600 };

my $refused = 'not a picture of a kind read here, or not a whole one';

my $zlib = eval { require Compress::Raw::Zlib; 1 } ? 1 : 0;
note($zlib ? 'the common library is here: Compress::Raw::Zlib ' . Compress::Raw::Zlib->VERSION . ', zlib ' . Compress::Raw::Zlib::zlib_version()
           : 'the common library is not here, so nothing is checked against it');

# What the common library unpacks a stream to, or undef when it will not.
sub elsewhere {
    my ($stream) = @_;
    my ($reader, $status) = Compress::Raw::Zlib::Inflate->new(-WindowBits => 15, -Bufsize => 65536);
    return undef unless $reader;
    my ($in, $out) = ($stream, '');
    $status = $reader->inflate($in, $out);
    return $status == Compress::Raw::Zlib::Z_STREAM_END() ? $out : undef;
}

# How many bytes the engine says a stream holds when it only measures it,
# which is how it reads a stream whose length nothing gives: every step
# taken and nothing written. undef when it will not. t/52-inflate-length.t
# has what the measuring has of its own.
sub measured {
    my ($stream, $most) = @_;
    my @got = Image::Pixels::_inflate_length($stream, $most // 16777216);
    return @got == 2 && $got[0] eq 'ok' ? $got[1] : undef;
}

# What the engine makes of a stream that should hold $length bytes: "ok" and
# the bytes in hex, or its words. Every stream that is read is measured as
# well, and one that was read at a length is one that is measured as that
# length.
my ($measured, @unmeasured) = (0);
sub unpacked {
    my ($stream, $length) = @_;
    my @got = Image::Pixels::_inflate($stream, $length);
    if (@got == 2 && $got[0] eq 'ok' && defined $got[1] && !utf8::is_utf8($got[1])) {
        my $holds = measured($stream);
        $measured++;
        push @unmeasured, 'a stream read as ' . $length . ' bytes is measured as ' . ($holds // 'no stream') unless defined $holds && $holds == $length;
        return 'ok ' . unpack('H*', $got[1]);
    }
    return $got[0] if @got == 1;
    return 'neither: ' . join ' ', map { defined $_ ? $_ : 'undef' } @got;
}

my ($sound, $unsound, @disagree) = (0, 0);

# A stream that holds exactly $holds.
sub holds {
    my ($stream, $holds, $name) = @_;
    $sound++;
    push @disagree, "$name: the common library does not unpack it to that"
        if $zlib && !(defined elsewhere($stream) && elsewhere($stream) eq $holds);
    # Measured, it holds that many when exactly that many are allowed, and
    # is refused when one fewer is.
    push @unmeasured, "$name: measured with exactly its " . length($holds) . ' bytes allowed' unless (measured($stream, length $holds) // -1) == length $holds;
    push @unmeasured, "$name: measured with one byte fewer allowed" if length $holds && defined measured($stream, length($holds) - 1);
    return is(unpacked($stream, length $holds), 'ok ' . unpack('H*', $holds), $name);
}

# A stream that is refused, whatever length it is asked for among these.
sub is_refused {
    my ($stream, $lengths, $name) = @_;
    $unsound++;
    my @taken = grep { unpacked($stream, $_) ne $refused } @$lengths;
    return is_deeply(\@taken, [], $name);
}

# The same, and the common library will not have it either.
sub unsound {
    my ($stream, $lengths, $name) = @_;
    push @disagree, "$name: the common library unpacks it" if $zlib && defined elsewhere($stream);
    return is_refused($stream, $lengths, $name);
}

# ---- writing a stream -------------------------------------------------------- #

# The check that ends a stream: two sums of the bytes it holds.
sub check {
    my ($low, $high) = (1, 0);
    for my $byte (unpack 'C*', $_[0]) {
        $low  = ($low + $byte) % 65521;
        $high = ($high + $low) % 65521;
    }
    return pack 'n n', $high, $low;
}

# The two bytes a stream begins with, its blocks, and the check of what they
# hold.
sub stream {
    my ($blocks, $holds) = @_;
    return "\x78\x01" . $blocks . check($holds);
}

# A block with nothing packed in it. It begins on a whole byte.
sub plain_block {
    my ($bytes, $last) = @_;
    return chr($last ? 1 : 0) . pack('v v', length $bytes, 0xFFFF ^ length $bytes) . $bytes;
}

# Bits go into a byte from its low end. A number is written low bit first,
# and a code high bit first.
my @bits;
sub number { my ($value, $count) = @_; push @bits, map { ($value >> $_) & 1 } 0 .. $count - 1; return }
sub code   { my ($value, $count) = @_; push @bits, map { ($value >> $_) & 1 } reverse 0 .. $count - 1; return }
sub written { my $bytes = pack 'b*', join '', @bits; @bits = (); return $bytes }

my @LENGTH   = (3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258);
my @LENGTH_MORE = (0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0);
my @DISTANCE = (1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                4097, 6145, 8193, 12289, 16385, 24577);
my @DISTANCE_MORE = (0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13);

# The fixed codes of RFC 1951, 3.2.6.
sub begin   { my ($last, $kind) = @_; number($last ? 1 : 0, 1); number($kind, 2); return }
sub symbol  {
    my ($s) = @_;
    return code(0x30 + $s, 8)         if $s < 144;
    return code(0x190 + $s - 144, 9)  if $s < 256;
    return code($s - 256, 7)          if $s < 280;
    return code(0xC0 + $s - 280, 8);
}
sub letters { symbol($_) for unpack 'C*', $_[0]; return }
sub copy {
    my ($length, $distance) = @_;
    my $l = $length == 258 ? 28 : 27;
    $l-- while $LENGTH[$l] > $length;
    symbol(257 + $l);
    number($length - $LENGTH[$l], $LENGTH_MORE[$l]);
    my $d = 29;
    $d-- while $DISTANCE[$d] > $distance;
    code($d, 5);
    number($distance - $DISTANCE[$d], $DISTANCE_MORE[$d]);
    return;
}
sub ended { symbol(256); return }

# What a copy leaves, worked out a byte at a time as the RFC has it: what is
# copied may be what the copy itself has just written.
sub copied {
    my ($so_far, $length, $distance) = @_;
    $so_far .= substr $so_far, length($so_far) - $distance, 1 for 1 .. $length;
    return $so_far;
}

# ---- blocks with nothing packed -------------------------------------------- #

my $words = 'hello world';
holds(stream(plain_block($words, 1), $words), $words, 'one block of eleven letters, not packed');
holds(stream(plain_block('', 1), ''), '', 'a block of nothing at all');
holds(stream(plain_block('hello ', 0) . plain_block('world', 1), $words), $words, 'two blocks, the second the last');
holds(stream(plain_block('', 0) . plain_block($words, 0) . plain_block('', 1), $words), $words, 'an empty block before and after');
{
    my $long = join '', map { chr($_ * 7 % 251) } 1 .. 65535;
    holds(stream(plain_block($long, 1), $long), $long, 'a block of 65535 bytes, which is the longest there is');
    holds(stream(plain_block($long, 0) . plain_block($long, 0) . plain_block('z', 1), "$long${long}z"), "$long${long}z", 'and two of them and one byte more');
}

{
    my $good = stream(plain_block($words, 1), $words);
    is_refused($good, [ 0, 10, 12, 100 ], 'a stream that holds eleven bytes is refused when asked for fewer or for more');
    unsound(substr($good, 0, $_), [ 0, 11 ], "the same stream cut to $_ of its " . length($good) . ' bytes') for 0 .. length($good) - 1;

    for my $at (5, 6) {
        my $bad = $good;
        substr($bad, $at, 1) = chr(ord(substr $bad, $at, 1) ^ 1);
        unsound($bad, [ 11, 10 ], 'a block whose length and the other spelling of its length do not agree, at byte ' . $at);
    }
    for my $at (length($good) - 4 .. length($good) - 1) {
        my $bad = $good;
        substr($bad, $at, 1) = chr(ord(substr $bad, $at, 1) ^ 0x80);
        unsound($bad, [11], 'a check that is wrong in byte ' . ($at - length($good) + 5) . ' of its four');
    }
    my $changed = $good;
    substr($changed, 8, 1) = 'j';
    unsound($changed, [11], 'a letter changed, which the check is there to catch');

    unsound("\x78\x01" . chr(1) . pack('v v', 12, 0xFFFF ^ 12) . $words . check($words), [ 11, 12 ],
        'a block that says it is one byte longer than it is');
    unsound("\x78\x01" . chr(1) . pack('v v', 100, 0xFFFF ^ 100) . $words . check($words), [ 11, 100 ],
        'and one that says it is longer than all that is left');
    unsound("\x78\x01" . plain_block($words, 0) . check($words), [11], 'a stream whose last block does not say it is the last');
    holds($good . 'and more', $words, 'what comes after the check is not looked at');
}

# ---- the two bytes a stream begins with ------------------------------------- #

{
    my $body = plain_block($words, 1) . check($words);
    holds($_ . $body, $words, 'a stream that begins ' . unpack('H*', $_)) for "\x78\x01", "\x78\x5E", "\x78\x9C", "\x78\xDA", "\x08\x1D", "\x18\x19", "\x48\x0D";
    unsound("\x78\x02$body", [11], 'two first bytes that are not a multiple of 31 together');
    unsound("\x78\x00$body", [11], 'nor these');
    unsound("\x79\x18$body", [11], 'a method that is not the one there is');
    unsound("\x88\x1C$body", [11], 'a window wider than there is');
    unsound("\x78\x20$body", [11], 'a dictionary agreed beforehand, which no picture has');
    unsound('', [ 0, 11 ], 'nothing at all');
    unsound("\x78", [ 0, 11 ], 'one byte');
    unsound("\x78\x01", [ 0, 11 ], 'the two bytes and nothing after them');
    unsound("\x78\x01" . check(''), [0], 'the two bytes and a check with no block between');
}

# ---- the fixed codes ---------------------------------------------------------- #

sub fixed_stream {
    my ($holds, $last) = @_;
    return stream(written(), $holds);
}

begin(1, 1); letters($words); ended();
holds(fixed_stream($words), $words, 'eleven letters in the fixed codes');

begin(1, 1); ended();
holds(fixed_stream(''), '', 'a block in the fixed codes that holds nothing');

{
    my $every = join '', map { chr } 0 .. 255;
    begin(1, 1); letters($every); ended();
    holds(fixed_stream($every), $every, 'every byte there is, which is codes of 8 bits and of 9');
}

begin(1, 1); letters('abc'); copy(6, 3); ended();
holds(fixed_stream('abcabcabc'), 'abcabcabc', 'three letters and a copy of six from three back, which copies what it has just written');

begin(1, 1); letters('a'); copy(258, 1); ended();
holds(fixed_stream('a' x 259), 'a' x 259, 'one letter and the longest copy there is, from one back');

{
    # Every length there is, from the nearest place.
    my @wrong;
    for my $length (3 .. 258) {
        begin(1, 1); letters('xy'); copy($length, 2); ended();
        my $want   = copied('xy', $length, 2);
        my $stream = fixed_stream($want);
        push @wrong, $length if unpacked($stream, length $want) ne 'ok ' . unpack('H*', $want);
        push @disagree, "a copy of $length: the common library does not unpack it to that"
            if $zlib && !(defined elsewhere($stream) && elsewhere($stream) eq $want);
    }
    is_deeply(\@wrong, [], 'a copy of every length from 3 to 258');
    $sound += 256;
}

{
    # Every distance a code begins at and ends at, from behind a block of
    # 32768 bytes that were not packed.
    my $before = join '', map { chr(($_ * 131 + ($_ >> 8)) % 256) } 0 .. 32767;
    my (@wrong, $tried);
    for my $d (0 .. 29) {
        my $far = $DISTANCE[$d] + (1 << $DISTANCE_MORE[$d]) - 1;
        for my $distance ($DISTANCE[$d], $far) {
            begin(1, 1); copy(4, $distance); ended();
            my $want   = copied($before, 4, $distance);
            my $stream = "\x78\x01" . plain_block($before, 0) . written() . check($want);
            $tried++;
            push @wrong, $distance if unpacked($stream, length $want) ne 'ok ' . unpack('H*', $want);
            push @disagree, "a copy from $distance back: the common library does not unpack it to that"
                if $zlib && !(defined elsewhere($stream) && elsewhere($stream) eq $want);
        }
    }
    is_deeply(\@wrong, [], "a copy from each of $tried distances back: the nearest and the furthest of every code, 32768 the furthest of all");
    $sound += $tried;

    begin(1, 1); copy(3, 32768); ended();
    my $short = substr $before, 1;
    unsound("\x78\x01" . plain_block($short, 0) . written() . check($short . 'abc'), [ 32767 + 3 ],
        'a copy from 32768 back when only 32767 bytes are there');
}

begin(1, 1); letters('a'); copy(3, 2); ended();
unsound(fixed_stream('aaaa'), [ 4, 1 ], 'a copy from further back than the beginning');
begin(1, 1); copy(3, 1); ended();
unsound(fixed_stream('aaa'), [ 3, 0 ], 'a copy when nothing has been written yet');

begin(1, 1); letters('a'); copy(5, 1); ended();
{
    my $six = fixed_stream('a' x 6);
    holds($six, 'a' x 6, 'one letter and a copy of five');
    is_refused($six, [ 5, 1, 0, 7 ], 'which is refused when the room is for five, for one, for none or for seven: a copy is not cut to fit');
}
begin(1, 1); letters('abc'); ended();
is_refused(fixed_stream('abc'), [ 2, 0, 4 ], 'as letters are when there is room for fewer, or for more');

for my $no_such (286, 287) {
    begin(1, 1); letters('a'); symbol($no_such); code(0, 5); ended();
    unsound(fixed_stream('aaaa'), [ 4, 1 ], "a length of the code $no_such, which the fixed codes can spell and which means nothing");
}
for my $no_such (30, 31) {
    begin(1, 1); letters('a'); symbol(257); code($no_such, 5); ended();
    unsound(fixed_stream('aaaa'), [ 4, 1 ], "a distance of the code $no_such, which means nothing");
}

begin(1, 1); letters($words);
unsound(fixed_stream($words), [11], 'a block that never says it has ended, with the check where the end should be');
begin(1, 1); letters($words);
unsound("\x78\x01" . written(), [11], 'and one that only stops');

begin(1, 3);
unsound("\x78\x01" . written() . "\0\0\0\0" . check(''), [0], 'a block of the kind there is none of');

begin(0, 1); letters('hello '); ended(); begin(1, 1); letters('world'); ended();
holds(fixed_stream($words), $words, 'two blocks in the fixed codes, the second begun in the middle of a byte');

# A block that is not packed is begun where the one before it ended, in the
# middle of a byte, and its bytes then start at the next whole one.
begin(0, 1); letters('hello '); ended(); begin(1, 0);
holds("\x78\x01" . written() . pack('v v', 5, 0xFFFF ^ 5) . 'world' . check($words), $words,
    'a block in the fixed codes and then one not packed, whose bytes begin on the next whole byte');

# ---- codes that the stream brings with it ----------------------------------- #

# The lengths of the codes are themselves written in a code, whose own
# lengths come first, three bits each, in an order the RFC gives.
my @ORDER = (16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15);

# A block that brings its own codes: how many lengths of each kind, the
# lengths of the code they are written in, and then whatever the caller
# writes with number() and code().
sub brought {
    my ($last, $letters, $distances, %length_of) = @_;
    begin($last, 2);
    number($letters - 257, 5);
    number($distances - 1, 5);
    my $count = 19;
    $count-- while $count > 4 && !$length_of{ $ORDER[ $count - 1 ] };
    number($count - 4, 4);
    number($length_of{ $ORDER[$_] } // 0, 3) for 0 .. $count - 1;
    return;
}

# One letter, an end, and no distances: the smallest block of this kind.
# The code the lengths are written in has three words: 0 is "0", 1 is "10"
# and 18 is "11", which says "so many noughts" and is followed by how many
# over eleven in seven bits.
sub noughts {
    my ($count) = @_;
    while ($count >= 11) {
        my $run = $count > 138 ? 138 : $count;
        code(3, 2);
        number($run - 11, 7);
        $count -= $run;
    }
    code(0, 1) for 1 .. $count;
    return;
}
sub one_letter_block {
    my ($last, $letter, $times) = @_;
    brought($last, 257, 1, 0 => 1, 1 => 2, 18 => 2);
    noughts(ord $letter);
    code(2, 2);
    noughts(255 - ord $letter);
    code(2, 2);
    code(0, 1);
    code(0, 1) for 1 .. $times;
    code(1, 1);
    return;
}

one_letter_block(1, 'a', 5);
holds(fixed_stream('aaaaa'), 'aaaaa', 'a block that brings a code of two words, a letter and the end, and uses no distance');

one_letter_block(1, "\0", 3);
holds(fixed_stream("\0\0\0"), "\0\0\0", 'the same for the first byte there is');

one_letter_block(1, "\xFF", 2);
holds(fixed_stream("\xFF\xFF"), "\xFF\xFF", 'and for the last');

{
    # The end alone, in a code of one word, which is short of whole and is
    # allowed to be because it is one word long.
    brought(1, 257, 1, 0 => 1, 1 => 2, 18 => 2);
    code(3, 2); number(138 - 11, 7); code(3, 2); number(118 - 11, 7);
    code(2, 2);
    code(0, 1);
    code(0, 1);
    holds(fixed_stream(''), '', 'a block whose own code has one word in it, the end, and that holds nothing');
}

{
    # A letter, a length and the end, and one distance, which is again a
    # code of one word.
    brought(1, 258, 1, 0 => 1, 1 => 2, 2 => 3, 18 => 3);
    code(7, 3); number(97 - 11, 7);
    code(2, 2);
    code(7, 3); number(138 - 11, 7); code(7, 3); number(20 - 11, 7);
    code(6, 3);
    code(6, 3);
    code(2, 2);
    code(0, 1); code(3, 2); code(0, 1); code(2, 2);
    holds(fixed_stream('aaaa'), 'aaaa', 'a block with a letter, a copy of three from one back through a distance code of one word, and the end');
}

brought(1, 257 + 30, 1, 0 => 1, 1 => 2, 18 => 2);
unsound("\x78\x01" . written() . ("\0" x 40), [ 0, 1 ], 'a block that says it brings 287 codes for letters and lengths, which is one too many');
brought(1, 257, 31, 0 => 1, 1 => 2, 18 => 2);
unsound("\x78\x01" . written() . ("\0" x 40), [ 0, 1 ], 'and one that says it brings 31 for distances');
brought(1, 257, 32, 0 => 1, 1 => 2, 18 => 2);
unsound("\x78\x01" . written() . ("\0" x 40), [ 0, 1 ], 'or 32');

begin(1, 2); number(0, 5); number(0, 5); number(0, 4); number(0, 3) for 1 .. 4;
unsound("\x78\x01" . written() . ("\0" x 40), [ 0, 1 ], 'a block whose lengths are written in a code with no words in it');

brought(1, 257, 1, 0 => 1, 1 => 1, 18 => 1);
unsound("\x78\x01" . written() . ("\0" x 40), [ 0, 1 ], 'and in one with more words than there is room for');

brought(1, 257, 1, 0 => 1, 16 => 1);
code(1, 1); number(0, 2);
unsound("\x78\x01" . written() . ("\0" x 40), [ 0, 1 ], 'a block whose first length is "the same again", with none before it to be the same as');

brought(1, 257, 1, 0 => 1, 16 => 1);
code(0, 1) for 1 .. 257;
code(1, 1); number(0, 2);
unsound("\x78\x01" . written() . ("\0" x 40), [ 0, 1 ], 'one whose lengths run on past the last of them');

brought(1, 257, 1, 0 => 1, 18 => 1);
code(1, 1); number(138 - 11, 7); code(1, 1); number(120 - 11, 7);
unsound("\x78\x01" . written() . ("\0" x 40), [ 0, 1 ], 'one with no way to say that it has ended');

{
    # Two letters and the end, each a code of one bit: more words than fit.
    brought(1, 257, 1, 0 => 1, 1 => 2, 18 => 2);
    code(3, 2); number(97 - 11, 7);
    code(2, 2); code(2, 2);
    code(3, 2); number(138 - 11, 7); code(3, 2); number(19 - 11, 7);
    code(2, 2);
    code(0, 1);
    unsound("\x78\x01" . written() . ("\0" x 40), [ 0, 1, 2 ], 'one whose code for letters has three words of one bit, which is one more than there can be');
}

{
    # A letter of two bits and the end of two bits, and nothing else: a code
    # short of whole with more than one word in it.
    brought(1, 257, 1, 0 => 1, 2 => 2, 18 => 2);
    code(3, 2); number(97 - 11, 7);
    code(2, 2);
    code(3, 2); number(138 - 11, 7); code(3, 2); number(20 - 11, 7);
    code(2, 2);
    code(0, 1);
    unsound("\x78\x01" . written() . ("\0" x 40), [ 0, 1, 2 ], 'and one whose code is short of whole and has two words in it');
}

# ---- written by the common library ------------------------------------------ #

SKIP: {
    skip 'the common library is not here', 7 unless $zlib;

    # What is random is drawn from sums that give the same numbers on every
    # perl. The sum is kept to 32 bits by a remainder and never by a mask: a
    # perl whose integers are 32 bits long holds the product as a float, and
    # a mask would make of every such float the one number 4294967295.
    my $state = 20261129;
    my $draw  = sub { $state = ($state * 1664525 + 1013904223) % 4294967296; return $state >> 8 };

    my %texts = (
        'nothing'             => '',
        'one byte'            => 'a',
        'the same few words'  => 'hello ' x 40,
        'one byte over and over' => "\0" x 5000,
        'noise'               => join('', map { chr($draw->() & 255) } 1 .. 3000),
        'rows of a picture'   => join('', map { my $row = $_; chr(0) . join '', map { chr(($row * 3 + $_) & 255) x 3 } 0 .. 99 } 0 .. 79),
        'noise, said twice, 40000 apart' => do { my $noise = join '', map { chr($draw->() & 255) } 1 .. 40000; $noise . $noise },
        'words with noise between' => join('', map { ('the quick brown fox ' x ($draw->() % 9)) . chr($draw->() & 255) x ($draw->() % 5) } 1 .. 600),
    );
    my @ways = (
        [ 'as it comes',        -Level => 6 ],
        [ 'at its quickest',    -Level => 1 ],
        [ 'at its smallest',    -Level => 9 ],
        [ 'with nothing packed', -Level => 0 ],
        [ 'in the fixed codes', -Level => 9, -Strategy => Compress::Raw::Zlib::Z_FIXED() ],
        [ 'with codes and no copies', -Level => 6, -Strategy => Compress::Raw::Zlib::Z_HUFFMAN_ONLY() ],
        [ 'with runs alone',    -Level => 6, -Strategy => Compress::Raw::Zlib::Z_RLE() ],
        [ 'in a small window',  -Level => 9, -WindowBits => 9 ],
    );

    my (@wrong, %kinds, $made, $one);
    for my $what (sort keys %texts) {
        for my $way (@ways) {
            my ($how, @options) = @$way;
            my ($writer, $status) = Compress::Raw::Zlib::Deflate->new(-Bufsize => 65536, @options);
            my ($stream, $rest) = ('', '');
            $writer->deflate($texts{$what}, $stream) == Compress::Raw::Zlib::Z_OK() or die "the common library would not pack $what";
            $writer->flush($rest) == Compress::Raw::Zlib::Z_OK() or die "the common library would not finish $what";
            $stream .= $rest;
            $made++;
            $kinds{ (ord(substr $stream, 2, 1) >> 1) & 3 }++;
            $one = [ $stream, $texts{$what} ] if $what eq 'words with noise between' && $how eq 'at its smallest';
            push @wrong, "$what, $how" if unpacked($stream, length $texts{$what}) ne 'ok ' . unpack('H*', $texts{$what});
            push @wrong, "$what, $how, asked for one byte more" if unpacked($stream, 1 + length $texts{$what}) ne $refused;
            push @wrong, "$what, $how, asked for one byte fewer" if length $texts{$what} && unpacked($stream, length($texts{$what}) - 1) ne $refused;
        }
    }
    is_deeply(\@wrong, [], "each of $made streams the common library wrote is unpacked to what was packed, and to no other length");
    is(join(' ', sort keys %kinds), '0 1 2', 'they begin with blocks of all three kinds: not packed, in the fixed codes, and bringing their own');

    # One of them, a long one that brings its own codes, cut short at every
    # place, and with every byte of it changed. A stream that is not whole is
    # refused. One with a byte changed is refused, or is still what it was.
    my ($stream, $text) = @$one;
    my $want = 'ok ' . unpack 'H*', $text;
    cmp_ok(length $stream, '>', 500, 'one of them is ' . length($stream) . ' bytes of codes of its own');
    is((ord(substr $stream, 2, 1) >> 1) & 3, 2, 'which is the kind of block it begins with');
    my @early = grep { unpacked(substr($stream, 0, $_), length $text) ne $refused } 0 .. length($stream) - 1;
    is_deeply(\@early, [], 'cut short at any of its bytes, it is refused');
    my (@other, %answer);
    for my $at (0 .. length($stream) - 1) {
        for my $mask ($at < 64 ? (1 .. 255) : (0x01, 0x10, 0x80, 0xFF)) {
            my $changed = $stream;
            substr($changed, $at, 1) = chr(ord(substr $stream, $at, 1) ^ $mask);
            my $got = unpacked($changed, length $text);
            $answer{ $got eq $refused ? 'refused' : $got eq $want ? 'the same' : 'other' }++;
            push @other, "byte $at changed by $mask" unless $got eq $refused || $got eq $want;
        }
    }
    is_deeply(\@other, [], 'with any byte of it changed it is refused, or is what it was: ' . join(', ', map { "$answer{$_} $_" } sort keys %answer));
    cmp_ok($answer{refused} // 0, '>', 10_000, 'and nearly always it is refused');
}

is_deeply(\@unmeasured, [], "each of the $measured times a stream was read, it was measured as the length it was read at, and each sound one is measured with that many allowed and no fewer");
is_deeply(\@disagree, [], "of $sound streams written here as sound and $unsound as unsound, the common library says the same of each" . ($zlib ? '' : ' (it was not here to ask)'));

done_testing;
