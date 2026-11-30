#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Picture::Lock;
use Crypt::Symmetric::Primitives;

# The body of a locked file: a stream sealed in chunks, and opened again.
#
# The format is written out here a second time, by hand, on nothing of the
# engine's but its seal and its block codec, which earlier tests hold to
# outside tools. What the engine seals must be what this seals, byte for byte,
# and every stream the engine must refuse is built here and sealed rightly, so
# that it is the rule that refuses it and not the tag.

my $DAMAGED = 'damaged data';
my $NOT     = 'not a stream this version wrote';
my $key     = join '', map { chr } 1 .. 32;
my $prefix  = join '', map { chr(200 + $_) } 1 .. 19;
my $FULL    = 65536;
my $SEALED  = 65552;

# ---- the format, a second time -------------------------------------------- #

sub le64 { my ($n) = @_; return pack 'V V', $n % 4294967296, int($n / 4294967296) }

# A length rounded up to a multiple of 2 to the power E - S, where 2 to the E
# is the highest bit set in it and S is the number of bits in E.
sub padme {
    my ($length) = @_;
    return $length if $length < 2;
    my ($top, $bits) = (0, 0);
    $top++ while 2 ** ($top + 1) <= $length;
    for (my $left = $top; $left >= 1; $left = int($left / 2)) { $bits++ }
    my $step = 2 ** ($top - $bits);
    return $step * int(($length + $step - 1) / $step);
}

sub nonce { my ($pre, $number, $last) = @_; return $pre . pack('V', $number) . ($last ? "\1" : "\0") }

sub stored { my ($block) = @_; return 'S' . pack('v', length($block) - 1) . $block }

sub packed {
    my ($block, %says) = @_;
    my $lz4 = $says{lz4} // Picture::Lock::compress($block);
    return 'C' . pack('v v', ($says{raw} // length $block) - 1, ($says{stored} // length $lz4) - 1) . $lz4;
}

sub ended {
    my ($frames, $pad) = @_;
    my $whole = length($frames) + 9;
    $pad //= padme($whole) - $whole;
    return $frames . 'E' . le64($pad) . ("\0" x $pad);
}

# The stream inside for some bytes, as a writer makes it: a block of 65536 at
# a time, compressed when that is at least 3 bytes shorter.
sub inside {
    my ($plain) = @_;
    my $frames = '';
    for (my $at = 0; $at < length $plain; $at += $FULL) {
        my $block = substr $plain, $at, $FULL;
        my $lz4   = Picture::Lock::compress($block);
        $frames .= length($lz4) + 3 <= length($block) ? packed($block, lz4 => $lz4) : stored($block);
    }
    return ended($frames);
}

# A stream inside, cut and sealed by hand.
sub chunks {
    my ($stream, %with) = @_;
    my ($k, $p, $number) = ($with{key} // $key, $with{prefix} // $prefix, $with{first} // 0);
    my $sealed = '';
    while (length($stream) >= $FULL) {
        $sealed .= Crypt::Symmetric::Primitives::seal($k, nonce($p, $number++, 0), substr $stream, 0, $FULL, '');
    }
    return $sealed . Crypt::Symmetric::Primitives::seal($k, nonce($p, $number, 1), $stream);
}

# Sealed bytes cut where their length says the chunks are.
sub cut {
    my ($sealed) = @_;
    my @chunks;
    push @chunks, substr $sealed, 0, $SEALED, '' while length($sealed) >= $SEALED;
    return (@chunks, $sealed);
}

# Chunks opened by hand, each with the nonce of its place: the stream inside,
# or the number of the chunk that would not open.
sub opened {
    my ($sealed, %with) = @_;
    my ($k, $p, $number) = ($with{key} // $key, $with{prefix} // $prefix, $with{first} // 0);
    my @chunks = cut($sealed);
    my $last   = pop @chunks;
    my $stream = '';
    for my $chunk (@chunks) {
        my $plain = Crypt::Symmetric::Primitives::open_sealed($k, nonce($p, $number, 0), $chunk) // return "chunk $number";
        $stream .= $plain;
        $number++;
    }
    return "chunk $number" if length($last) < 16;
    my $plain = Crypt::Symmetric::Primitives::open_sealed($k, nonce($p, $number, 1), $last) // return "chunk $number";
    return \($stream . $plain);
}

# A stream inside read by hand: its blocks put together, and how each was
# kept. Dies of anything that is not as the contract has it.
sub blocks {
    my ($stream) = @_;
    my ($at, $plain, $short, @kinds) = (0, '', 0);
    while (1) {
        my $kind = substr $stream, $at, 1;
        if ($kind eq 'E') {
            my ($low, $high) = unpack 'V V', substr $stream, $at + 1, 8;
            my $pad = $low + 4294967296 * $high;
            die "the padding is $pad\n" unless $pad == padme($at + 9) - ($at + 9);
            die "the padding is not zeros to the end\n" unless substr($stream, $at + 9) eq "\0" x $pad;
            return ($plain, @kinds);
        }
        die "a block after a short block\n" if $short;
        my $raw = 1 + unpack 'v', substr $stream, $at + 1, 2;
        if ($kind eq 'S') {
            $plain .= substr $stream, $at + 3, $raw;
            $at += 3 + $raw;
        }
        elsif ($kind eq 'C') {
            my $kept = 1 + unpack 'v', substr $stream, $at + 3, 2;
            die "a block that did not shrink\n" unless $kept < $raw;
            $plain .= Picture::Lock::decompress(substr($stream, $at + 5, $kept), $raw);
            $at += 5 + $kept;
        }
        else {
            die sprintf "a frame of kind %s\n", unpack 'H2', $kind;
        }
        $short = $raw < $FULL;
        push @kinds, "$kind$raw";
    }
}

# What a reader has handed on when it has read only this much of a stream
# inside: every byte that came of a block kept as it was, and every whole
# block that was compressed.
sub handed_on {
    my ($stream) = @_;
    my ($at, $plain) = (0, '');
    while ($at + 3 <= length $stream) {
        my $kind = substr $stream, $at, 1;
        my $raw  = 1 + unpack 'v', substr $stream, $at + 1, 2;
        if ($kind eq 'S') {
            $plain .= substr $stream, $at + 3, $raw;
            $at += 3 + $raw;
        }
        elsif ($kind eq 'C' && $at + 5 <= length $stream) {
            my $kept = 1 + unpack 'v', substr $stream, $at + 3, 2;
            last if $at + 5 + $kept > length $stream;
            $plain .= Picture::Lock::decompress(substr($stream, $at + 5, $kept), $raw);
            $at += 5 + $kept;
        }
        else {
            last;
        }
    }
    return $plain;
}

# Bytes that no codec makes shorter, the same at every run.
my $state = 20261128;
sub noise {
    my ($count) = @_;
    my $out = '';
    while (length($out) < $count) {
        # The product is past what a perl whose integers are 32 bits holds whole,
        # so it is made in two halves. The numbers are the same on every perl.
        my ($high, $low) = ($state >> 16, $state & 0xFFFF);
        $state = (($high * 1103515245 % 32768) * 65536 + $low * 1103515245 + 12345) % 2147483648;
        $out .= pack 'n', $state >> 15;
    }
    return substr $out, 0, $count;
}
sub text { my ($count) = @_; my $out = join '', map { "line $_ of a text that says the same thing over and over\n" } 1 .. 1 + int($count / 50); return substr $out, 0, $count }

# What the engine says of sealed bytes, in one line.
sub said {
    my ($sealed, @with) = @_;
    my ($answer, $released, $chunk) = Picture::Lock::_stream_open($key, $prefix, $sealed, @with);
    return "$answer at $chunk, " . length($released) . ' handed on';
}

# ---- the padding ----------------------------------------------------------- #

{
    my %known = (9 => 10, 100 => 104, 1000 => 1024, 100000 => 100352, 1048576 => 1048576, 1048577 => 1081344);
    is_deeply({ map { $_ => Picture::Lock::_padme($_) } keys %known }, \%known, 'the padded lengths the contract works out are the engine\'s');
    is_deeply([ map { Picture::Lock::_padme($_) } 0 .. 8 ], [ 0, 1, 2, 3, 4, 5, 6, 7, 8 ], 'a length under 9 is left as it is');

    my (@differ, @less, @over, @moved, @back, $most, $at);
    my @lengths = (2 .. 70000);
    for my $power (17 .. 47) {
        push @lengths, 2 ** $power + $_ for -2, -1, 0, 1, 2;
        push @lengths, int(2 ** $power * (1 + ($_ * 37 % 100) / 100)) for 1 .. 20;
    }
    $most = 0;
    my $before = 0;
    for my $length (sort { $a <=> $b } @lengths) {
        my $padded = Picture::Lock::_padme($length);
        push @differ, $length if $padded != padme($length);
        push @less,   $length if $padded < $length;
        push @moved,  $length if Picture::Lock::_padme($padded) != $padded;
        push @back,   $length if $padded < $before;
        $before = $padded;
        next if $length < 9;
        push @over, $length if ($padded - $length) * 100 >= 12 * $length;
        ($most, $at) = (($padded - $length) / $length, $length) if ($padded - $length) / $length > $most;
    }
    is_deeply(\@differ, [], 'the engine pads ' . @lengths . ' lengths, to 2 to the 47, as the rule written out here does');
    is_deeply(\@less, [], 'never to less than the length');
    is_deeply(\@over, [], sprintf 'never by 12 percent or more: the most is %.2f percent, at %d', 100 * $most, $at);
    is_deeply(\@moved, [], 'a padded length is padded to itself');
    is_deeply(\@back, [], 'and a longer length is never padded to less than a shorter one');

    # What it is for: lengths that say little. Of the 65536 lengths from 2 to
    # the 16 to 2 to the 17, only this many are ever seen.
    my %seen = map { Picture::Lock::_padme($_) => 1 } 65536 .. 131071;
    is(scalar keys %seen, 33, 'the 65536 lengths from 64 KiB to 128 KiB are padded to 33 lengths');
    ok(!eval { Picture::Lock::_padme(-1); 1 } && !eval { Picture::Lock::_padme('1.5'); 1 }, 'a length is a whole number that is not negative');
}

# ---- the small tree in a file, as the format is described ----------------- #

{
    my $tree = pack 'H*', join '', qw(
        504943545245450144120000000000ed01000000ca9a3b000000000000000046
        1f0000000500612e747874a401000000ca9a3b000000000065cd1d0600000000
        00000068656c6c6f0a44150000000300737562c001000001ca9a3b0000000000
        0000004c1e00000006007375622f757008002e2e2f612e74787402ca9a3b0000
        0000000000004530000000040000000000000006000000000000001e619b5215
        4aab6fce3f85f9039bca9e5b931b76b4f0f3d9ce80836d1d2c7630
    );
    my $within = join '', qw(
        43ba009400b05049435452454501441200010080ed01000000ca9a3b0c000004
        00d8461f0000000500612e747874a41c004065cd1d062100f70900000068656c
        6c6f0a44150000000300737562c0010000014400604c1e000000061a00812f75
        7008002e2e2f4f0017022300634530000000045000045800f0111e619b52154a
        ab6fce3f85f9039bca9e5b931b76b4f0f3d9ce80836d1d2c7630450d00000000
        00000000000000000000000000000000
    );
    my $chunk = join '', qw(
        4350c61fcd30636217176d88b45942305bef25e3713fe478108a8c92a72cad1e
        3a03befc3b56b206be2b445eba53adbed871ca138d1777a9116a5f509ed39493
        a20dad8cdb519eac43c920b9120e1241e783f335b3bfd26e9f2dfe648755dfc2
        96963ad608c6a89c69a7900a3d320ed4c86b26fcdb16fa89f4755877f3a492eb
        e3b7f8bc841c6cc9b40d5acab5d622a9c7b30c1be71d3ec2857b4a5fde810f96
        4c57021e2acd22bba79b36119c90ee7d7617646ce26824f8f0ca663a0d3e1dbf
    );
    my $ks  = Picture::Lock::_stream_key(pack 'C*', 0x80 .. 0x9f);
    my $pre = pack 'C*', 0x30 .. 0x42;
    is(unpack('H*', $ks), 'a5ad35c6df44a1f0f03875f26bf014ccfb6a45f472803efe92a998bd786dc339', 'the stream key of the worked example');
    is(unpack('H*', inside($tree)), $within, 'the small tree of the description is that stream inside, written out here by hand');
    is(unpack('H*', nonce($pre, 0, 1)), '303132333435363738393a3b3c3d3e3f4041420000000001', 'its one chunk has that nonce');
    is(unpack('H*', (Picture::Lock::_stream_seal($ks, $pre, $tree))[1] // ''), $chunk, 'and the engine seals it as the chunk the description gives');
    my ($answer, $released) = Picture::Lock::_stream_open($ks, $pre, pack 'H*', $chunk);
    ok($answer eq 'ok' && $released eq $tree, 'which opens to the tree');
    is((Picture::Lock::_tree_list($released))[0], 'ok', 'and the tree is one');
}

# ---- round trips ------------------------------------------------------------ #

my %plain = (
    'nothing'                         => '',
    'one byte'                        => 'x',
    '64 KiB less one of text'         => text($FULL - 1),
    '64 KiB of text'                  => text($FULL),
    '64 KiB and one of text'          => text($FULL + 1),
    '64 KiB less one of noise'        => noise($FULL - 1),
    '64 KiB of noise'                 => noise($FULL),
    '64 KiB and one of noise'         => noise($FULL + 1),
    '65000 bytes of noise'            => noise(65000),
    '130000 bytes of noise'           => noise(130000),
    '1 MiB of text'                   => text(1048576),
    '1 MiB of noise'                  => noise(1048576),
    'noise, text and noise again'     => noise(70000) . text(200000) . noise(12345),
);
my %sealed;
for my $name (sort keys %plain) {
    my $bytes = $plain{$name};
    my ($answer, $sealed) = Picture::Lock::_stream_seal($key, $prefix, $bytes);
    $sealed{$name} = $sealed // '';
    my $by_hand = chunks(inside($bytes));
    my ($back, $released, $chunk) = Picture::Lock::_stream_open($key, $prefix, $sealed{$name});
    my $read = opened($sealed{$name});
    my ($held, @kinds) = ref $read ? eval { blocks($$read) } : ();
    my $ok = is($answer, 'ok', "$name: sealed");
    $ok &&= ok($sealed{$name} eq $by_hand, 'what the engine seals is what is sealed here by hand, byte for byte');
    $ok &&= ok($back eq 'ok' && $released eq $bytes, 'the engine opens it and gives the bytes back');
    $ok &&= ok(ref $read && defined $held && $held eq $bytes, 'it opens by hand, chunk by chunk, to frames that hold the same bytes')
        or diag(ref $read ? $@ : $read);
    my @cut = cut($sealed{$name});
    $ok &&= is($chunk, $#cut, 'and the reader stopped at its last chunk');
    diag("$name: " . length($sealed{$name}) . ' sealed bytes, frames ' . join(' ', @kinds)) unless $ok;
}

{
    # The edges the lengths above were chosen for.
    my @shape = map { join ' ', map { length } cut($sealed{$_}) } '65000 bytes of noise', '130000 bytes of noise', 'nothing', 'one byte';
    is($shape[0], '65552 16', 'a stream that fills its chunk exactly has one more chunk, which is empty');
    is($shape[1], '65552 65552 16', 'and so has one that fills two');
    is($shape[2], '26', 'a stream of nothing is one chunk of ten bytes and a tag: an end and a byte of padding');
    is($shape[3], '30', 'and a stream of one byte is one of fourteen');
    my (undef, @text)  = blocks(${ opened($sealed{'1 MiB of text'}) });
    my (undef, @noise) = blocks(${ opened($sealed{'1 MiB of noise'}) });
    my (undef, @mixed) = blocks(${ opened($sealed{'noise, text and noise again'}) });
    is(join(' ', @text), join(' ', ("C$FULL") x 16), 'a megabyte of text is sixteen blocks, each compressed');
    is(join(' ', @noise), join(' ', ("S$FULL") x 16), 'a megabyte of noise is sixteen blocks, each as it was');
    is(join(' ', @mixed), "S$FULL C$FULL C$FULL C$FULL C20201", 'and each block of a stream is judged alone');
    cmp_ok(length $sealed{'1 MiB of text'}, '<', 200000, 'the megabyte of text is sealed in under 200000 bytes');
}

{
    # In pieces of every awkward size, both ways.
    my $bytes = $plain{'noise, text and noise again'};
    my $whole = $sealed{'noise, text and noise again'};
    my (@sealed_other, @opened_other);
    for my $piece (7, 4096, $FULL - 1, $FULL, $FULL + 1, $SEALED - 1, $SEALED, $SEALED + 1, 200000) {
        my (undef, $again) = Picture::Lock::_stream_seal($key, $prefix, $bytes, piece => $piece);
        push @sealed_other, $piece unless defined $again && $again eq $whole;
    }
    for my $piece (1, 7, 15, 16, 17, 4096, $FULL - 1, $FULL, $FULL + 1, $SEALED - 1, $SEALED, $SEALED + 1, 200000) {
        my ($answer, $released) = Picture::Lock::_stream_open($key, $prefix, $whole, piece => $piece);
        push @opened_other, $piece unless $answer eq 'ok' && $released eq $bytes;
    }
    is_deeply(\@sealed_other, [], 'a stream given to the writer in pieces of nine sizes is sealed as the same bytes');
    is_deeply(\@opened_other, [], 'and sealed bytes given to the reader in pieces of thirteen sizes, from one byte up, open the same');
    my $small = $plain{'one byte'} . text(300);
    my @small = grep { (Picture::Lock::_stream_seal($key, $prefix, $small, piece => $_))[1] ne (Picture::Lock::_stream_seal($key, $prefix, $small))[1] } 1, 2, 3, 5;
    is_deeply(\@small, [], 'a small stream a byte at a time is sealed the same too');
}

# ---- when a block is compressed -------------------------------------------- #

{
    # Blocks that the codec makes shorter by exactly one, two, three and four
    # bytes: some literals, a match of that length and four, more literals.
    my %by;
    for my $match (4 .. 12) {
        for my $lead (12 .. 14) {
            my $block = join('', map { chr(65 + $_) } 0 .. $lead - 1) . join('', map { chr(65 + $_) } 0 .. $match - 1)
                . join('', map { chr(97 + $_) } 0 .. 12);
            my $saved = length($block) - length Picture::Lock::compress($block);
            $by{$saved} //= $block;
        }
    }
    ok(4 == grep({ defined $by{$_} } 1 .. 4), 'the test has blocks the codec makes shorter by one, two, three and four bytes')
        or diag('it has: ' . join ' ', sort { $a <=> $b } keys %by);
    my %kind = map {
        my $read = opened((Picture::Lock::_stream_seal($key, $prefix, $by{$_} // 'x'))[1]);
        $_ => substr $$read, 0, 1;
    } 1 .. 4;
    is(join('', map { $kind{$_} } 1 .. 4), 'SSCC', 'a block is compressed when that is three bytes shorter or more, and kept as it is when it is one or two');
    # A reader takes a block that another writer compressed for one byte.
    my $one = ended(packed($by{1} // 'x' x 40));
    is(said(chunks($one)), 'ok at 0, ' . length($by{1} // '') . ' handed on', 'a reader takes a block that was compressed to save a single byte');
    is(said(chunks(ended(stored(text(500))))), 'ok at 0, 500 handed on', 'and one that was not compressed though it could have been');
    is(said(chunks(ended(stored(text($FULL)) . stored(text($FULL)) . packed(text(900))))), 'ok at 2, 131972 handed on',
        'and blocks kept and compressed, cut into chunks wherever 65536 bytes are up');
}

# ---- sealed rightly, and not a stream --------------------------------------- #

{
    my $short = stored('a block of 21 bytes..');
    my $whole = length($short) + 9;
    my $pad   = padme($whole) - $whole;
    is($pad, 3, 'the short stream the next checks use has three bytes of padding');
    my $two   = stored(noise($FULL)) . stored(noise($FULL));
    my $lz4   = Picture::Lock::compress(text(900));
    # A block whose LZ4 block is exactly as long as it is, and decodes: it
    # is the length alone that such a frame is refused for.
    my ($even) = grep { length(Picture::Lock::compress($_)) == length } map {
        join('', map { chr(65 + $_) } 0 .. 11) . join('', map { chr(65 + $_) } 0 .. $_ - 1) . 'mnopqrstuvwxy'
    } 4 .. 8;
    ok(defined $even, 'the test has a block that the codec leaves exactly as long as it was');
    $even //= 'no such block';
    is(length Picture::Lock::compress('abc'), 4, 'and one of three bytes that it makes four');
    my @not = (
        [ 'T1 a frame of a kind there is not',          ended('X' . pack('v', 20) . 'a block of 21 bytes..'), 0, 0 ],
        [ 'T1 a frame of kind zero',                    "\0" . ended(''), 0, 0 ],
        [ 'T1 a frame of a small letter',               ended('s' . pack('v', 0) . 'x'), 0, 0 ],
        [ 'T1 an unknown kind after two blocks',        ended($two . 'Q' . pack('v', 0) . 'x'), 2, 2 * $FULL ],
        [ 'T2 a compressed block as long as its block', ended(packed(text(900), raw => length $lz4)), 0, 0 ],
        [ 'T2 a compressed block longer than its block', ended(packed(text(900), raw => length($lz4) - 1)), 0, 0 ],
        [ 'T2 a block that compresses to its own length, and would decode', ended(packed($even)), 0, 0 ],
        [ 'T2 a block of three bytes compressed to four, which would decode', ended(packed('abc')), 0, 0 ],
        [ 'T3 a compressed block that is noise',        ended(packed(text(900), lz4 => noise(length $lz4))), 0, 0 ],
        [ 'T3 a compressed block for a byte more',      ended(packed(text(900), raw => 901)), 0, 0 ],
        [ 'T3 a compressed block for a byte less',      ended(packed(text(900), raw => 899)), 0, 0 ],
        [ 'T3 a compressed block cut short',            ended(packed(text(900), lz4 => substr($lz4, 0, -1))), 0, 0 ],
        [ 'T3 a compressed block with a byte added',    ended(packed(text(900), lz4 => $lz4 . "\0")), 0, 0 ],
        [ 'T4 a block after a short block',             ended($short . $short), 0, 21 ],
        [ 'T4 a compressed block after a short block',  ended($short . packed(text(900))), 0, 21 ],
        [ 'T4 a full block after a short block',        ended($short . stored(noise($FULL))), 0, 21 ],
        [ 'T4 a block after a block one byte short of full', ended(stored(noise($FULL - 1)) . $short), 1, $FULL - 1 ],
        [ 'T5 a byte too much padding',                 ended($short, $pad + 1), 0, 21 ],
        [ 'T5 a byte too little padding',               ended($short, $pad - 1), 0, 21 ],
        [ 'T5 no padding where three are due',          ended($short, 0), 0, 21 ],
        [ 'T5 padding to the next length but one',      ended($short, $pad + 4), 0, 21 ],
        [ 'T5 more padding than there are bytes',       $short . 'E' . le64(2 ** 40), 0, 21 ],
        [ 'T6 a first byte of padding that is not zero', $short . 'E' . le64($pad) . "\1\0\0", 0, 21 ],
        [ 'T6 a last byte of padding that is not zero', $short . 'E' . le64($pad) . "\0\0\x80", 0, 21 ],
        [ 'T7 a zero byte after the padding',           ended($short) . "\0", 0, 21 ],
        [ 'T7 a frame after the end',                   ended($short) . $short, 0, 21 ],
        [ 'T7 a second end',                            ended($short) . ended(''), 0, 21 ],
        [ 'T8 no end at all',                           $short, 0, 21 ],
        [ 'T8 nothing at all',                          '', 0, 0 ],
        [ 'T8 an end cut after its first byte',         $short . 'E', 0, 21 ],
        [ 'T8 an end cut in its number',                $short . 'E' . substr(le64($pad), 0, 7), 0, 21 ],
        [ 'T8 padding a byte short',                    substr(ended($short), 0, -1), 0, 21 ],
        [ 'T8 a block cut short',                       substr($short, 0, -1), 0, 20 ],
        [ 'T8 a block with only its kind',              'S', 0, 0 ],
        [ 'T8 a compressed block cut short',            substr(packed(text(900)), 0, -1), 0, 0 ],
        [ 'T8 three blocks and no end, on a chunk edge', $two . stored(noise($FULL - 9)), 3, 3 * $FULL - 9 ],
    );
    for my $case (@not) {
        my ($what, $stream, $chunk, $handed) = @$case;
        is(said(chunks($stream)), "$NOT at $chunk, $handed handed on", "refused: $what");
    }
    is(length($two . stored(noise($FULL - 9))) % $FULL, 0, 'the last of those ended exactly where a chunk does, so its last chunk held nothing');
    is(said(chunks(ended($short))), 'ok at 0, 21 handed on', 'and the stream they were all made from is one the engine opens');
    is(said(chunks(ended($two))), 'ok at 2, 131072 handed on', 'as is the one of two blocks');
}

# ---- three chunks, and everything done to them ------------------------------ #

# Noise, text, noise and a little text: a block kept, a block compressed, a
# block kept and cut by the edge of a chunk, and a short block compressed.
my $three   = noise($FULL) . text($FULL) . noise($FULL) . text(5000);
my $whole   = (Picture::Lock::_stream_seal($key, $prefix, $three))[1];
my @three   = cut($whole);
my $longer  = (Picture::Lock::_stream_seal($key, $prefix, noise(400000)))[1];
my @longer  = cut($longer);
my $stream3 = ${ opened($whole) };

ok(@three == 3 && length($three[0]) == $SEALED && length($three[1]) == $SEALED && length($three[2]) < $SEALED,
    'a stream of four blocks is sealed here as two full chunks and a last one') or diag(join ' ', map { length } @three);
is(join(' ', (blocks($stream3))[ 1 .. 4 ]), "S$FULL C$FULL S$FULL C5000", 'its blocks are kept, compressed, kept and compressed');
is(said($whole), 'ok at 2, ' . length($three) . ' handed on', 'and it opens');
{
    # What a reader may have handed on when chunk N would not open: all that
    # the chunks before it held, and no more.
    my @before = map { length handed_on(substr $stream3, 0, $FULL * $_) } 0 .. 2;
    ok($before[0] == 0 && $before[1] == $FULL - 3 && $before[2] > 2 * $FULL && $before[2] < 3 * $FULL,
        "before each chunk a reader has this much of the stream to hand on: @before");
    my @done = (
        [ 'the first two chunks changed places',    $three[1] . $three[0] . $three[2], 0 ],
        [ 'the middle chunk taken out',             $three[0] . $three[2], 1 ],
        [ 'the last chunk taken off',               $three[0] . $three[1], 2 ],
        [ 'the first chunk twice',                  $three[0] . $three[0] . $three[1] . $three[2], 1 ],
        [ 'the last chunk twice',                   $whole . $three[2], 2 ],
        [ 'a byte added',                           $whole . "\0", 2 ],
        [ 'a byte cut off',                         substr($whole, 0, -1), 2 ],
        [ 'all of the last chunk but its tag',      $three[0] . $three[1] . substr($three[2], -16), 2 ],
        [ 'cut where the second chunk ends',        $three[0] . $three[1], 2 ],
        [ 'cut where the first chunk ends',         $three[0], 1 ],
        [ 'cut to nothing',                         '', 0 ],
        [ 'cut to fifteen bytes',                   substr($whole, 0, 15), 0 ],
        [ 'cut inside the first chunk',             substr($whole, 0, 30000), 0 ],
        [ 'cut inside the second chunk',            substr($whole, 0, $SEALED + 30000), 1 ],
        [ 'the first byte taken away',              substr($whole, 1), 0 ],
        [ 'a byte put in at the start',             "\0" . $whole, 0 ],
        [ 'a whole chunk added from a longer stream of the same key', $whole . $longer[3], 2 ],
    );
    for my $case (@done) {
        my ($what, $sealed, $chunk) = @$case;
        is(said($sealed), "$DAMAGED at $chunk, $before[$chunk] handed on", "refused: $what");
    }

    # The last chunk of this stream after the first two of the longer one is
    # sealed for that place, as the last, under the same key and prefix. So
    # it opens: the seal cannot tell the chunks of two streams apart when one
    # pair sealed both, which is why one pair seals one stream. It is what
    # the chunks hold that does not join up.
    my $both = opened($longer[0] . $longer[1] . $three[2]);
    ok(ref $both && !eval { blocks($$both); 1 }, 'chunks of two streams under one key and prefix open as one stream by hand, and what they hold is no stream');
    is(said($longer[0] . $longer[1] . $three[2]), "$NOT at 2, " . length(handed_on(ref $both ? $$both : '')) . ' handed on',
        'the engine says the same: sealed rightly, and not a stream');

    # Every bit of the last chunk, and of the tag and both ends of a full one.
    my (@wrong, $tried);
    my $try = sub {
        my ($chunk, $bit) = @_;
        my @mine = @three;
        vec($mine[$chunk], $bit, 1) ^= 1;
        $tried++;
        my $got = said(join '', @mine);
        push @wrong, "chunk $chunk bit $bit: $got" unless $got eq "$DAMAGED at $chunk, $before[$chunk] handed on";
    };
    my $last_bits = 8 * length $three[2];
    $try->(2, $_) for grep { $_ < 1024 || $_ >= $last_bits - 1024 || $_ % 97 == 0 } 0 .. $last_bits - 1;
    for my $chunk (0, 1) {
        $try->($chunk, $_) for grep { $_ < 256 || $_ >= 8 * $SEALED - 256 || $_ % 9973 == 0 } 0 .. 8 * $SEALED - 1;
    }
    is_deeply(\@wrong, [], "with any one of $tried bits changed, in any of the three chunks, it is damaged at that chunk and nothing of the chunk is handed on");
}

{
    # A small stream, and every bit of it.
    my $small = (Picture::Lock::_stream_seal($key, $prefix, 'a small stream'))[1];
    my @taken = grep { my $changed = $small; vec($changed, $_, 1) ^= 1; said($changed) ne "$DAMAGED at 0, 0 handed on" } 0 .. 8 * length($small) - 1;
    is_deeply(\@taken, [], 'a stream of one chunk with any one of its ' . 8 * length($small) . ' bits changed is damaged at chunk 0');
    my @cuts = grep { said(substr $small, 0, $_) ne "$DAMAGED at 0, 0 handed on" } 0 .. length($small) - 1;
    is_deeply(\@cuts, [], 'and so it is cut at any of its ' . length($small) . ' bytes');
    is(said($small, piece => 1), 'ok at 0, 14 handed on', 'whole, it opens');
    is((Picture::Lock::_stream_open(scalar reverse($key), $prefix, $small))[0], $DAMAGED, 'under another key it is damaged');
    is((Picture::Lock::_stream_open($key, scalar reverse($prefix), $small))[0], $DAMAGED, 'and under another prefix');
}

# ---- one key, and what must differ ------------------------------------------ #

{
    my $other  = join '', map { chr(100 + $_) } 1 .. 19;
    my $first  = (Picture::Lock::_stream_seal($key, $prefix, $three))[1];
    my $again  = (Picture::Lock::_stream_seal($key, $prefix, $three))[1];
    my $second = (Picture::Lock::_stream_seal($key, $other, $three))[1];
    ok($first eq $again, 'the same stream under the same key and prefix is the same bytes: nothing here is drawn at random');
    is(length $second, length $first, 'under another prefix it is as long');
    my %had = map { $_ => 1 } unpack '(a16)*', $first;
    is(scalar(grep { $had{$_} } unpack '(a16)*', $second), 0, 'and no sixteen bytes of it are the same');
    is(said($second), "$DAMAGED at 0, 0 handed on", 'nor does it open under the first prefix');

    # Two headers made for the same picture and clicks.
    my $png    = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and the rest';
    my @clicks = ([412, 96], [1310, 540], [88, 901], [960, 333], [1702, 77]);
    my @secret = (image_hash => Picture::Lock::_image_hash($png), clicks => \@clicks);
    my @limits = (limits => [ 8, 64, 1, 3, 1, 2, 16 ]);
    my @made   = map { [ Picture::Lock::_header_make(@secret, radius => 13, width => 1920, height => 1080, memory => 16, passes => 1, lanes => 1, @limits) ] } 1, 2;
    SKIP: {
        skip 'a header could not be made: ' . ($made[0][0] // 'undef'), 9 unless @{ $made[0] } >= 2 && length($made[0][0] // '') == 307;
        my @file;
        for my $one (@made) {
            my ($header, $master) = @$one;
            my $pre = substr $header, 176, 19;
            push @file, $header . (Picture::Lock::_stream_seal(Picture::Lock::_stream_key($master), $pre, $three))[1];
        }
        isnt(substr($file[0], 176, 19), substr($file[1], 176, 19), 'two headers for one picture and one set of clicks have two prefixes');
        is(length $file[0], length $file[1], 'the two files are as long as each other');
        my %in = map { $_ => 1 } unpack '(a16)*', substr $file[0], 307;
        is(scalar(grep { $in{$_} } unpack '(a16)*', substr $file[1], 307), 0, 'and share no sixteen bytes after their headers');

        # The whole file: a header, and what it opens.
        my ($master, $pre) = Picture::Lock::_header_open(substr($file[0], 0, 307), @secret, longer => 1920, @limits);
        is(length($master // ''), 32, 'the header of a file opens to a master key');
        is($pre, substr($file[0], 176, 19), 'and to the prefix that is in it');
        my ($answer, $released) = Picture::Lock::_stream_open(Picture::Lock::_stream_key($master), $pre, substr $file[0], 307);
        ok($answer eq 'ok' && $released eq $three, 'which open the rest of the file');
        is((Picture::Lock::_stream_open(Picture::Lock::_stream_key($master), $pre, substr $file[1], 307))[0], $DAMAGED,
            'and not the rest of the other file');

        # A new header for the same file: other clicks, the same master key
        # and the same prefix, and not a chunk rewritten.
        my @other = (image_hash => Picture::Lock::_image_hash($png), clicks => [ reverse @clicks ]);
        my $rekeyed = Picture::Lock::_header_rekey(substr($file[0], 0, 307), @secret, longer => 1920, @limits,
            new_image_hash => Picture::Lock::_image_hash($png), new_clicks => [ reverse @clicks ],
            radius => 13, width => 1920, height => 1080, memory => 16, passes => 1, lanes => 1);
        my ($same, $kept) = Picture::Lock::_header_open($rekeyed, @other, longer => 1920, @limits);
        ok(defined $same && $same eq $master && $kept eq $pre, 'a header rekeyed for other clicks gives the same master key and prefix');
        ($answer, $released) = Picture::Lock::_stream_open(Picture::Lock::_stream_key($same), $kept, substr $file[0], 307);
        ok($answer eq 'ok' && $released eq $three, 'so it opens the chunks that were there, untouched');
    }
}

# ---- the length of a file --------------------------------------------------- #

{
    # What a length gives away: only which padded length the stream inside
    # came to. The lengths below are every one from 0 to 3000 and then steps
    # to a megabyte, of noise, whose frames are of a known length.
    my $source = noise(1048576);
    my (@wrong, %lengths, $count);
    for my $size (0 .. 3000, map { 3001 + 4099 * $_ } 0 .. 254) {
        last if $size > length $source;
        my $sealed = (Picture::Lock::_stream_seal($key, $prefix, substr $source, 0, $size))[1];
        my $blocks = int(($size + $FULL - 1) / $FULL);
        my $inside = padme($size + 3 * $blocks + 9);
        my $want   = $inside + 16 * (int($inside / $FULL) + 1);
        push @wrong, "$size: " . length($sealed) . " and not $want" unless length($sealed) == $want;
        $lengths{ length $sealed }++;
        $count++;
    }
    is_deeply(\@wrong, [], "the sealed length of $count streams of noise, of every length to 3000 and on to a megabyte, is the padded length and a tag for each chunk");
    cmp_ok(scalar keys %lengths, '<', $count / 4, "those $count streams have " . keys(%lengths) . ' lengths between them');
    my @text = grep {
        my $sealed = (Picture::Lock::_stream_seal($key, $prefix, text($_)))[1];
        my $chunks = int(length($sealed) / $SEALED) + 1;
        my $inside = length($sealed) - 16 * $chunks;
        padme($inside) != $inside || length($sealed) % $SEALED < 16;
    } map { 1 + 4099 * $_ } 0 .. 255;
    is_deeply(\@text, [], 'and 256 streams of text, which shrink by amounts nobody chose, are all a padded length inside');
}

# ---- the last numbers a chunk can have -------------------------------------- #

{
    my $TOP  = 4294967295;
    my $one  = noise(1000);
    my $two  = noise(70000);
    my $more = noise(140000);
    my ($answer, $sealed) = Picture::Lock::_stream_seal($key, $prefix, $one, first => $TOP);
    is($answer, 'ok', 'a stream of one chunk can be sealed in the last place there is');
    ok($sealed eq chunks(inside($one), first => $TOP), 'and is what is sealed by hand for that place');
    is(said($sealed, first => $TOP), "ok at $TOP, 1000 handed on", 'it opens there');
    is(said($sealed), "$DAMAGED at 0, 0 handed on", 'and nowhere else');
    is((Picture::Lock::_stream_seal($key, $prefix, $two, first => $TOP))[0], 'invalid argument', 'a stream of two chunks cannot begin in the last place');
    ok(!defined((Picture::Lock::_stream_seal($key, $prefix, $two, first => $TOP))[1]), 'and nothing is given for it');
    ($answer, $sealed) = Picture::Lock::_stream_seal($key, $prefix, $two, first => $TOP - 1);
    is($answer, 'ok', 'it can begin in the place before');
    is(said($sealed, first => $TOP - 1), "ok at $TOP, 70000 handed on", 'and opens there');
    is((Picture::Lock::_stream_seal($key, $prefix, $more, first => $TOP - 1))[0], 'invalid argument', 'where a stream of three cannot');
    is((Picture::Lock::_stream_seal($key, $prefix, noise(65000), first => $TOP))[0], 'invalid argument',
        'nor can a stream that fills the last place exactly: its empty last chunk would have no number');

    # A full chunk in the last place, sealed rightly as one that is not the
    # last, and a last chunk after it whose number has gone round to nothing.
    my $stream = inside($two);
    my $forged = Crypt::Symmetric::Primitives::seal($key, nonce($prefix, $TOP, 0), substr $stream, 0, $FULL)
        . Crypt::Symmetric::Primitives::seal($key, nonce($prefix, 0, 1), substr $stream, $FULL);
    is(said($forged, first => $TOP), "$DAMAGED at $TOP, 0 handed on", 'a full chunk in the last place is refused, though it is sealed for it, and nothing in it is handed on');
}

# ---- what the doors will not take ------------------------------------------- #

{
    my @wrong = (
        [ 'a key of 31 bytes',     sub { Picture::Lock::_stream_seal(substr($key, 1), $prefix, 'x') },  qr/\A_stream_seal: the key is 32 bytes/ ],
        [ 'a prefix of 20 bytes',  sub { Picture::Lock::_stream_seal($key, $prefix . 'x', 'x') },       qr/\A_stream_seal: the prefix is 19 bytes/ ],
        [ 'a key of 33 to open',   sub { Picture::Lock::_stream_open($key . 'x', $prefix, 'x') },       qr/\A_stream_open: the key is 32 bytes/ ],
        [ 'a prefix of 18 to open', sub { Picture::Lock::_stream_open($key, substr($prefix, 1), 'x') }, qr/\A_stream_open: the prefix is 19 bytes/ ],
        [ 'a piece of no bytes',   sub { Picture::Lock::_stream_seal($key, $prefix, 'x', piece => 0) }, qr/\A_stream_seal: the size of a piece is a whole number from 1 / ],
        [ 'a first chunk past the last', sub { Picture::Lock::_stream_open($key, $prefix, 'x', first => 4294967296) }, qr/\A_stream_open: the number of the first chunk is a whole number/ ],
        [ 'a name it does not know', sub { Picture::Lock::_stream_seal($key, $prefix, 'x', pieces => 4) }, qr/\A_stream_seal does not know 'pieces'/ ],
        [ 'a wide character',      sub { Picture::Lock::_stream_seal($key, $prefix, "\x{263a}") },      qr/Wide character/ ],
    );
    for my $case (@wrong) {
        my ($what, $code, $message) = @$case;
        ok(!eval { $code->(); 1 } && $@ =~ $message, "the doors do not take $what") or diag($@);
    }
}

done_testing;
