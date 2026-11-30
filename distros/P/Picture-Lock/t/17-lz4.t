#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Picture::Lock;
use Crypt::Symmetric::Primitives;

# A second decoder, in Perl, written from the format and not from the code
# under test. It judges every block here on whatever machine this runs on.
my $reference = do './t/lz4-reference.pl'
    or die 'cannot load t/lz4-reference.pl: ' . ($@ || $!);
my ($decode, $build) = @{$reference}{qw(decode block)};

sub squeeze { Picture::Lock::compress($_[0]) }
sub stretch { Picture::Lock::decompress($_[0], $_[1]) }
sub bytes   { $_[0] eq '-' ? '' : pack 'H*', $_[0] }

# The same bytes on a 32 bit perl as on a 64 bit one.
my $state = 20261128;
sub noise {
    my ($length) = @_;
    use integer;
    my $out = '';
    for (1 .. $length) {
        $state = ($state * 1103515245 + 12345) & 0x7fffffff;
        $out .= chr(($state >> 16) & 255);
    }
    return $out;
}

my @words = qw(the lock picture click and a of directory image key);
sub text {
    my ($length) = @_;
    my $out = '';
    $out .= $words[ ord(noise(1)) % @words ] . ' ' while length $out < $length;
    return substr $out, 0, $length;
}

sub repeats {
    my ($length) = @_;
    my $out = '';
    while (length $out < $length) {
        my ($roll, $back, $run) = unpack 'C3', noise(3);
        if (length $out > 8 && $roll % 3 == 0) {
            $back = 1 + $back % (length $out < 200 ? length $out : 200);
            $out .= substr $out, -$back, 1 for 1 .. 4 + $run % 40;
        }
        else {
            $out .= chr $roll;
        }
    }
    return substr $out, 0, $length;
}

my %kind = (
    'zeros'            => sub { "\0" x $_[0] },
    'a run'            => sub { 'A' x $_[0] },
    'a period of 3'    => sub { substr 'abc' x $_[0], 0, $_[0] },
    'a period of 7'    => sub { join '', map { chr($_ % 7 * 31) } 0 .. $_[0] - 1 },
    'noise'            => \&noise,
    'text'             => \&text,
    'noise that repeats' => \&repeats,
);

# ---- the hand-built vectors -------------------------------------------- #

{
    open my $fh, '<', 't/data/lz4.txt' or die "cannot read t/data/lz4.txt: $!";
    my (%rows, %rules, @file, @valid, @invalid, @shape);
    while (my $line = <$fh>) {
        chomp $line;
        next if $line =~ /^#/ || $line eq '';
        my ($kind, $name, $out_len, $block, $expected, $rule) = split /\t/, $line;
        $rows{$kind}++;
        $block = bytes($block);
        my ($theirs, $broke) = $decode->($block, $out_len);
        my $ours = stretch($block, $out_len);
        if ($kind eq 'valid') {
            my $want = bytes($expected);
            push @file,  $name unless defined $theirs && $theirs eq $want && length $want == $out_len;
            push @valid, $name unless defined $ours && $ours eq $want;

            my ($cut) = grep { defined stretch(substr($block, 0, $_), $out_len) } 0 .. length($block) - 1;
            push @shape, "$name cut to $cut bytes" if defined $cut;
            push @shape, "$name for one byte fewer" if $out_len && defined stretch($block, $out_len - 1);
            push @shape, "$name for one byte more" if defined stretch($block, $out_len + 1);
            my ($after) = grep { defined stretch($block . chr, $out_len) } 0 .. 255;
            push @shape, "$name with the byte $after after it" if defined $after;
        }
        else {
            $rules{$rule}++;
            push @file,    $name unless !defined $theirs && defined $broke && $broke =~ /\A\Q$rule\E:/;
            push @invalid, $name if defined $ours;
        }
    }
    close $fh;

    cmp_ok($rows{valid} || 0,   '>=', 45, 'the valid vectors are there');
    cmp_ok($rows{invalid} || 0, '>=', 30, 'the invalid vectors are there');
    is_deeply([ grep { !$rules{$_} } qw(D1 D3 D4 D5 D6 D7 D8) ], [], 'every rule a block can break has a vector that breaks it');
    is($rules{D2}, undef, 'none is filed under D2: reading past the input is the input ending in the wrong place, D4');
    is_deeply(\@file, [], 'the reference decoder agrees with every label in the file');
    is_deeply(\@valid, [], 'every valid block decodes to the bytes it should');
    is_deeply(\@invalid, [], 'every invalid block is refused');
    is_deeply(\@shape, [], 'no valid block is still one when cut short, told another length, or given a byte more');
}

# ---- what goes in comes out -------------------------------------------- #

{
    my (@lost, @theirs, @long, @spelt, @spare, $count);
    for my $name (sort keys %kind) {
        for my $length (0 .. 300, 4096, 65535, 65536, 65537, 70000) {
            my $data  = $kind{$name}->($length);
            my $block = squeeze($data);
            $count++;
            my $back = stretch($block, $length);
            push @lost, "$name, $length" unless defined $back && $back eq $data;
            push @long, "$name, $length" if length $block > Picture::Lock::_lz4_bound($length) || !length $block;
            next if $length > 300 && $length != 65536;
            my ($judged) = $decode->($block, $length, \my @sequences);
            push @theirs, "$name, $length" unless defined $judged && $judged eq $data;
            next unless @sequences;
            push @spelt, "$name, $length" if $build->(@sequences) ne $block;
            push @spare, "$name, $length" if $sequences[-1]{nibble};
        }
    }
    is($count, 7 * 306, 'seven kinds of data at 306 lengths');
    is_deeply(\@lost, [], 'every one comes back');
    is_deeply(\@theirs, [], 'and the reference decoder reads every block, so each obeys the format');
    is_deeply(\@long, [], 'no block is longer than the bound, and none is empty');
    is_deeply(\@spelt, [], 'every block is its own sequences written the one way the format allows');
    is_deeply(\@spare, [], 'and the spare half of its last token is 0');
}

is(squeeze(''), "\0", 'nothing compresses to the one byte 0');
is(stretch("\0", 0), '', 'and that byte decompresses to nothing, which is defined');
is(stretch('', 0), undef, 'no bytes at all are not a block');
is(unpack('H*', squeeze('a')), '1061', 'one byte is a token and the byte');
is(length squeeze('abcdefghijkl'), 13, '12 bytes that do not repeat are 13');
is(unpack('H*', squeeze('a' x 12)), 'c0' . '61' x 12, '12 bytes of one value are still literals: too short for a match');
is(unpack('H*', squeeze('a' x 13)), '1361010050' . '61' x 5, '13 bytes of one value are the smallest block with a match');
is(unpack('H*', squeeze('hello ' x 7 . 'hello')), '6f68656c6c6f20' . '0600' . '11' . '50' . '68656c6c6f',
    'a pinned block: the same bytes on every machine');
is(unpack('H*', squeeze('x' x 1000)), '1f78' . '0100' . 'ffffffd2' . '50' . '78' x 5, 'a pinned run of 1000');

# The blocks above are too small for two places to want one slot of the
# compressor's table, so a machine that hashed its bytes another way round
# would still write them. This one is not.
{
    my $kept = $state;
    $state = 20261128;
    my $block = squeeze(repeats(65536));
    $state = $kept;
    is(length $block, 22079, 'a pinned 64 KiB of noise that repeats: its length');
    is(unpack('H*', Crypt::Symmetric::Primitives::blake2b($block, 16)), '82dfa351b60aa43b6877935cc544ab6b',
        'and its bytes, by their hash: the same on every machine, whatever its byte order');
}

{
    my $plain = join '', map { chr } 1 .. 48;
    is(unpack('H*', substr squeeze($plain), 0, 2), 'f021', '48 literals are written as 15 and 33');
    $plain = join '', map { chr($_ % 256) . chr($_ >> 8) } 0 .. 139;
    is(unpack('H*', substr squeeze($plain), 0, 3), 'f0ff0a', '280 literals are written as 15, 255 and 10');
    $plain = join '', map { chr } 1 .. 15;
    is(unpack('H*', substr squeeze($plain), 0, 2), 'f000', '15 literals are written as 15 and a closing 0');
}

{
    my $random = noise(65536);
    my $block  = squeeze($random);
    cmp_ok(length $block, '>', 65536, 'data that does not repeat grows');
    cmp_ok(length $block, '<=', 65536 + 257 + 16, 'by no more than the bound allows');
    is(length $block, 1 + 257 + 65536, 'by exactly a token and the bytes that spell its length');
    is(Picture::Lock::_lz4_bound(65536), 65536 + 257 + 16, 'the bound for 64 KiB');
    is(Picture::Lock::_lz4_bound(0), 16, 'the bound for nothing');
    cmp_ok(length squeeze("\0" x 65536), '<', 300, 'data that only repeats shrinks to almost nothing');
}

{
    my $data = text(5000);
    my $one  = squeeze($data);
    squeeze(noise(5000));
    is(squeeze($data), $one, 'the same bytes give the same block, whatever was compressed between');
    # A table kept from one call to the next would find hXYZ at 15, where
    # the call before left it, and write another block for the same bytes.
    squeeze(('.' x 15) . 'hXYZ' . 'qwertyuiopasdfghjklz');
    is(unpack('H*', squeeze('abcdefghabcdefghXYZ0123456789!@#$%^&*()hXYZABCDEFGHIJKLMNOP')),
        '8461626364656667680800f01c58595a3031323334353637383921402324255e262a28296858595a4142434445464748494a4b4c4d4e4f50',
        'and after a call that would mislead a table kept between calls, the block is the one these bytes give alone');
    ok(!utf8::is_utf8($one), 'a block is bytes');
    ok(!utf8::is_utf8(stretch($one, 5000)), 'and so is what comes back');
    my $wide = "caf\xe9" x 20;
    my $held = $wide;
    utf8::upgrade($held);
    is(squeeze($held), squeeze($wide), 'a string perl holds upgraded compresses as the same bytes');
}

# ---- how far back a match reaches --------------------------------------- #

{
    my $head = join '', map { chr(1 + ord($_) % 255) } split //, noise(100);
    my %size;
    my @lost;
    for my $apart (65535, 65536, 66100) {
        my $data  = $head . "\0" x ($apart - 100) . $head;
        my $block = squeeze($data);
        $size{$apart} = length $block;
        my $back = stretch($block, length $data);
        push @lost, $apart unless defined $back && $back eq $data;
    }
    is_deeply(\@lost, [], 'a repeat 65535 bytes back, 65536 and further all come back');
    cmp_ok($size{65536} - $size{65535}, '>', 80, 'the one 65535 back is found, the furthest a match reaches');
    cmp_ok($size{66100} - $size{65535}, '>', 80, 'and one byte further is not, nor any beyond');
}

# ---- a cap ------------------------------------------------------------- #

{
    my @wrong;
    for my $data ('', 'a', 'a' x 13, text(40), 'abc' x 100, noise(300)) {
        my $block = squeeze($data);
        for my $cap (0 .. length($block) + 2) {
            my $got = Picture::Lock::_lz4_compress_into($data, $cap);
            my $fits = $cap >= length $block;
            push @wrong, length($data) . " bytes into $cap" unless $fits ? defined $got && $got eq $block : !defined $got;
        }
    }
    is_deeply(\@wrong, [], 'a smaller buffer gives the same block or none, and none exactly when it does not fit');
}

# ---- every byte of a block, every value -------------------------------- #

{
    my @blocks = (
        [ pack('H*', '1361010050' . '6263646566'), 13 ],
        [ squeeze('hello ' x 5),                   30 ],
        [ squeeze(noise(20)),                      20 ],
        [ squeeze('ab' x 9 . 'cdefgh' . 'ab' x 6), 36 ],
    );
    my (@differ, $accepted, $refused);
    for my $case (@blocks) {
        my ($block, $length) = @$case;
        for my $at (0 .. length($block) - 1) {
            for my $value (0 .. 255) {
                my $changed = $block;
                substr($changed, $at, 1) = chr $value;
                my ($want) = $decode->($changed, $length);
                my $got = stretch($changed, $length);
                defined $got ? $accepted++ : $refused++;
                next if defined $want ? defined $got && $got eq $want : !defined $got;
                push @differ, unpack('H*', $changed) . " for $length";
            }
        }
    }
    is_deeply(\@differ, [], 'every byte of four blocks set to every value is judged as the reference judges it');
    cmp_ok($accepted, '>', 1000, "a good many of those are still blocks ($accepted)");
    cmp_ok($refused, '>', 1000, "and a good many are not ($refused), so both answers were tested");

    my @edges;
    for my $case (@blocks) {
        my ($block, $length) = @$case;
        push @edges, "one short of $length"   if defined stretch($block, $length - 1);
        push @edges, "one over $length"       if defined stretch($block, $length + 1);
        push @edges, "a byte after $length"   if defined stretch($block . "\0", $length);
        push @edges, "cut to $_ of $length"   for grep { defined stretch(substr($block, 0, $_), $length) } 0 .. length($block) - 1;
    }
    is_deeply(\@edges, [], 'a block decodes to its own length and no other, whole and not cut short or added to');
}

# ---- blocks made by chance ---------------------------------------------- #

{
    my @runs    = (0, 0, 1, 2, 5, 13, 14, 15, 16, 30);
    my @matches = (4, 4, 5, 6, 12, 17, 18, 19, 20, 40);
    my (@differ, $accepted, $refused);
    for my $round (1 .. 3000) {
        my ($made, @sequences) = (0);
        for (1 .. 1 + ord(noise(1)) % 4) {
            my ($run, $match, $how, $far) = unpack 'C4', noise(4);
            my $literals = noise($runs[ $run % @runs ]);
            $made += length $literals;
            my $offset = (1, 2, 8, $made, $made + 1, 1 + $far % ($made || 1), 0)[ $how % 7 ];
            push @sequences, { literals => $literals, offset => $offset % 65536, match => $matches[ $match % @matches ] };
            $made += $sequences[-1]{match};
        }
        my ($last, $change, $where, $what) = unpack 'C4', noise(4);
        push @sequences, { literals => noise((0, 3, 4, 5, 5, 6, 12, 13)[ $last % 8 ]) };
        $made += length $sequences[-1]{literals};

        my $block = $build->(@sequences);
        if ($change % 3 == 0) {
            if    ($where % 4 == 0) { $made += ($what % 5) - 2 }
            elsif ($where % 4 == 1) { $block = substr $block, 0, $what % length $block }
            elsif ($where % 4 == 2) { substr($block, $what % length $block, 1) = chr $last }
            else                    { $block .= chr $what }
        }
        $made = 0 if $made < 0;

        my ($want) = $decode->($block, $made);
        my $got = stretch($block, $made);
        defined $got ? $accepted++ : $refused++;
        next if defined $want ? defined $got && $got eq $want : !defined $got;
        push @differ, unpack('H*', $block) . " for $made";
    }
    is_deeply(\@differ, [], '3000 blocks built by chance from sequences near every edge are judged as the reference judges them');
    cmp_ok($accepted, '>', 200, "some of them are blocks ($accepted)");
    cmp_ok($refused, '>', 200, "and some are not ($refused)");
}

# ---- too big for the file ---------------------------------------------- #

{
    my $far   = noise(65535);
    my $block = $build->({ literals => $far, offset => 65535, match => 20 }, { literals => 'tail!' });
    my $want  = $far . substr($far, 0, 20) . 'tail!';
    is(stretch($block, length $want), $want, 'a match 65535 bytes back, the furthest there is');

    my $near = $build->({ literals => substr($far, 1), offset => 65535, match => 20 }, { literals => 'tail!' });
    is(stretch($near, length($want) - 1), undef, 'the same offset with one byte fewer before it reaches past the start');

    my $further = noise(1) . $far;
    my $beyond  = $build->({ literals => $further, offset => 65535, match => 8 }, { literals => 'tail!' });
    is(stretch($beyond, 65536 + 8 + 5), $further . substr($further, 1, 8) . 'tail!',
        'the same offset with one byte more before it starts from the second byte, not the first');

    my $half = noise(32768);
    my $mid  = $build->({ literals => $half, offset => 32768, match => 8 }, { literals => 'tail!' });
    is(stretch($mid, 32768 + 8 + 5), $half . substr($half, 0, 8) . 'tail!',
        'an offset of 32768, which a signed 16 bit number cannot hold');

    my $run = noise(70000);
    is(stretch($build->({ literals => $run }), 70000), $run, 'a run of 70000 literals in one sequence');

    my $long = $build->({ literals => 'ab', offset => 2, match => 300_000 }, { literals => 'tail!' });
    cmp_ok(length $long, '<', 1200, 'a match of 300000 bytes takes under 1200 to write');
    is(stretch($long, 300_007), 'ab' x 150_001 . 'tail!', 'and decodes, 255 bytes for nearly every byte of it');
    is(stretch($long, 300_006), undef, 'but not to one byte fewer');
    my ($judged) = $decode->($long, 300_007);
    ok(defined $judged && $judged eq 'ab' x 150_001 . 'tail!', 'the reference decoder agrees');

    my $deep = $build->({ literals => 'a', offset => 1, match => 4 + 15 + 255 * 4000 }, { literals => 'tail!' });
    is(stretch($deep, 1 + 19 + 255 * 4000 + 5), 'a' x (20 + 255 * 4000) . 'tail!',
        'the most a block can grow, a megabyte from four thousand bytes');
}

# ---- a length no block could reach ------------------------------------- #

ok(Picture::Lock::_lz4_plausible(1, 0),      'one byte may hold nothing');
ok(Picture::Lock::_lz4_plausible(1, 254),    'or as much as 254 bytes, as far as a first look can tell');
ok(!Picture::Lock::_lz4_plausible(1, 255),   'but never 255');
ok(!Picture::Lock::_lz4_plausible(0, 0),     'no bytes hold nothing at all');
ok(!Picture::Lock::_lz4_plausible(17, 0),    'seventeen bytes cannot hold nothing');
ok(Picture::Lock::_lz4_plausible(272, 255),  '272 bytes may hold 255');
ok(!Picture::Lock::_lz4_plausible(273, 255), '273 may not: that is past the bound');
ok(!Picture::Lock::_lz4_plausible(10, 0x7E000001), 'and nothing holds more than the longest input');
ok(Picture::Lock::_lz4_plausible(8289920, 0x7E000000) && !Picture::Lock::_lz4_plausible(8289920, 0x7E000001),
    'a block long enough for the longest input may hold it, and may not hold one byte more');
{
    my @pairs = ([0, 0], [1, 0], [16, 0], [17, 0], [1, 254], [1, 255], [2, 509], [2, 510], [17, 1], [18, 1],
        [272, 255], [273, 255], [8289919, 0x7E000000], [8289918, 0x7E000000],
        [2122219150, 0x7E000000], [2122219151, 0x7E000000], [5, 0x7E000001], [8289920, 0x7E000000], [8289920, 0x7E000001]);
    my @differ = grep { (Picture::Lock::_lz4_plausible(@$_) ? 1 : 0) != $reference->{plausible}->(@$_) } @pairs;
    is_deeply(\@differ, [], 'at every edge, what may be a block is what the reference says may be');
    @differ = grep { Picture::Lock::_lz4_bound($_) != $reference->{bound}->($_) } 0, 1, 254, 255, 256, 65536, 0x7E000000, 0x7E000001;
    is_deeply(\@differ, [], 'and the bound is the reference\'s bound');
}
is(stretch("\0", 0x7E000000), undef, 'a length a block could never reach is refused');
is(stretch("\0", 1e30), undef, 'and so is one past all counting');
is(stretch("\0", 9**9**9), undef, 'and one without end');
is(stretch("\0", 2113929217), undef, 'and the first one past the longest');

# ---- lengths that wrap at 32 bits --------------------------------------- #

{
    # Two blocks a decoder takes only if its lengths wrap at 32 bits. In the
    # first a literal length is carried past the top by 16843009 bytes of 255
    # and comes back as 14. In the second a match length comes back as 269.
    # Each is then a whole block for the length asked. Where a length is 64
    # bits wide neither can be mistaken, and where it is 32 these two are
    # what holds the decoder to refusing them.
    my ($carry, $rest) = (16843009, 66052);
    my $tail    = "\x01\x00" . ("\xFF" x $rest) . "\x00" . "\x50" . 'ttttt';
    my $literal = "\xFF" . ("\xFF" x $carry) . "\x00" . ('l' x 14) . $tail;
    my $match   = "\x1F" . 'l' . "\x01\x00" . ("\xFF" x $carry) . "\xFB" . "\x0F" . $tail;
    ok(Picture::Lock::_lz4_plausible(length $literal, 16843298) && Picture::Lock::_lz4_plausible(length $match, 16843554),
        'two blocks of 16 MiB are not turned away for their size');
    is(Picture::Lock::decompress($literal, 16843298), undef, 'a literal length carried past 32 bits is not taken for a small one');
    is(Picture::Lock::decompress($match, 16843554), undef, 'nor is a match length');
}

# ---- arguments ---------------------------------------------------------- #

is(stretch(squeeze('thirteen byte'), '13'), 'thirteen byte', 'a length given as a string of digits');
is(stretch(squeeze('thirteen byte'), 13.0), 'thirteen byte', 'a length given as a whole float');

my $block = squeeze('some bytes to hold');
my $need  = qr/\Adecompress needs the length the block decodes to at /;
my @refusals = (
    [ sub { stretch($block, undef) },        $need,                  'an undef length' ],
    [ sub { stretch($block, 'abc') },        $need,                  'a length that is not a number' ],
    [ sub { stretch($block, '') },           $need,                  'an empty length' ],
    [ sub { stretch($block, -1) },           $need,                  'a negative length' ],
    [ sub { stretch($block, 18.5) },         $need,                  'a length with a fraction' ],
    [ sub { stretch($block, 3000000000.5) }, $need,                  'a length with a fraction, past the longest' ],
    [ sub { stretch($block, 9**9**9 / 9**9**9) }, $need,             'a length that is not a number at all' ],
    [ sub { stretch($block, []) },           $need,                  'a reference for a length' ],
    [ sub { stretch("\x{263a}", 1) },        qr/\AWide character/,   'a wide character in a block' ],
    [ sub { squeeze("\x{263a}") },           qr/\AWide character/,   'a wide character to compress' ],
    [ sub { Picture::Lock::compress() },     qr/\AUsage: Picture::Lock::compress\(data\)/,             'compress with nothing' ],
    [ sub { Picture::Lock::decompress($block) }, qr/\AUsage: Picture::Lock::decompress\(data, length\)/, 'decompress with no length' ],
);
for my $case (@refusals) {
    my ($code, $pattern, $name) = @$case;
    my $lived = eval { $code->(); 1 };
    ok(!$lived, "$name is refused");
    like($@, $pattern, "$name says why");
}

done_testing;
