#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels;

# The engine packs one thing: bytes into the zlib stream a PNG keeps its rows
# in (RFC 1950 round RFC 1951). Every stream written here is read back two
# ways, by the engine's own reader and, where it is at hand, by the common
# library. That says the bytes come back. It does not say they were packed
# as the rules say, so each stream is read a third time, by a reader written
# in this file from the two RFCs, which keeps what it finds: where each block
# begins, what kind it is, and the symbols it holds.
#
# With that, and with what the engine shows of each block as it writes it
# (how often it used each symbol), this file works out for itself what the
# block would have taken each of the three ways, and which lengths of codes
# the rule gives, by a second making of those lengths written here from the
# rule's words. A block that was not written the cheapest way, or whose
# codes are not the rule's, is seen.

eval { alarm 600 };

my %words     = Image::Pixels::_errors();
my $no_memory = $words{IMGPIX_E_MEMORY};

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

# How many bytes the common library packs these into when it tries hardest.
sub packed_elsewhere {
    my ($bytes) = @_;
    my ($writer, $status) = Compress::Raw::Zlib::Deflate->new(-Bufsize => 65536, -Level => 9);
    die 'the common library gave no writer' unless $writer;
    my ($in, $stream, $rest) = ($bytes, '', '');
    $writer->deflate($in, $stream) == Compress::Raw::Zlib::Z_OK() or die 'the common library would not pack it';
    $writer->flush($rest) == Compress::Raw::Zlib::Z_OK() or die 'the common library would not finish it';
    return length($stream) + length($rest);
}

# ---- the format's tables, spelt out a third time ----------------------------- #

my @LENGTH_FROM   = (3 .. 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258);
my @LENGTH_MORE   = ((0) x 8, (1) x 4, (2) x 4, (3) x 4, (4) x 4, (5) x 4, 0);
my @DISTANCE_FROM = (1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
                     1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577);
my @DISTANCE_MORE = map { $_ < 2 ? 0 : int($_ / 2) - 1 } 0 .. 29;
my @PACKER_ORDER  = (16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15);
my @PACKER_MORE   = ((0) x 16, 2, 3, 7);
my @FIXED         = ((8) x 144, (9) x 112, (7) x 24, (8) x 8);
my @KIND          = ('stored', 'in the fixed codes', 'in codes built for it');

is(scalar @LENGTH_FROM, 29, 'this file has 29 symbols for a length');
is(scalar @LENGTH_MORE, 29, 'each with the bits of the number that follows it');
is(scalar @FIXED, 288, 'and 288 lengths for the fixed codes');

# ---- the two sums, made a second way ----------------------------------------- #

my @CRC = map { my $c = $_; $c = $c & 1 ? 0xEDB88320 ^ ($c >> 1) : $c >> 1 for 1 .. 8; $c } 0 .. 255;

sub crc {
    my $c = 0xFFFFFFFF;
    $c = $CRC[ ($c ^ $_) & 0xFF ] ^ ($c >> 8) for unpack 'C*', $_[0];
    return $c ^ 0xFFFFFFFF;
}

sub adler {
    my ($low, $high) = (1, 0);
    for my $piece (unpack '(a5000)*', $_[0]) {
        for my $byte (unpack 'C*', $piece) {
            $low  += $byte;
            $high += $low;
        }
        $low  %= 65521;
        $high %= 65521;
    }
    return $high * 65536 + $low;
}

# ---- the rule of lengths, made a second way ---------------------------------- #

# How long the code of each symbol is, from how often each is used, with none
# longer than $limit. Written from the words of the rule in encode.h and from
# no line of the engine: rows of things, each a weight and the symbol of a
# leaf, or a weight alone for a package.
sub lengths_for {
    my ($counts, $limit) = @_;
    my @lengths = (0) x @$counts;
    my @used = grep { $counts->[$_] } 0 .. $#$counts;
    return \@lengths unless @used;
    if (@used == 1) {
        $lengths[ $used[0] ] = 1;
        return \@lengths;
    }
    my @leaves = sort { $counts->[$a] <=> $counts->[$b] || $b <=> $a } @used;
    my @rows = ([ map { [ $counts->[$_], $_ ] } @leaves ]);
    for (2 .. $limit) {
        my $before   = $rows[-1];
        my @packages = map { [ $before->[ 2 * $_ ][0] + $before->[ 2 * $_ + 1 ][0] ] } 0 .. int(@$before / 2) - 1;
        my @leaf     = map { [ $counts->[$_], $_ ] } @leaves;
        my @row;
        while (@leaf || @packages) {
            push @row, !@packages || (@leaf && $leaf[0][0] <= $packages[0][0]) ? shift @leaf : shift @packages;
        }
        push @rows, \@row;
    }
    my $take = 2 * @used - 2;
    for my $row (reverse @rows) {
        die "a row of " . scalar(@$row) . " things has not $take to take" if $take > @$row;
        my $packages = 0;
        for my $thing (@{$row}[ 0 .. $take - 1 ]) {
            if (@$thing == 2) { $lengths[ $thing->[1] ]++ }
            else              { $packages++ }
        }
        $take = 2 * $packages;
        last unless $take;
    }
    return \@lengths;
}

# The codes that go with lengths, as text of noughts and ones, each naming
# its symbol: in order of length, and in order of symbol within a length.
sub codes_for {
    my ($lengths) = @_;
    my (@count, @next, %symbol);
    $count[$_]++ for grep { $_ } @$lengths;
    my $code = 0;
    for my $bits (1 .. 15) {
        $code = ($code + ($count[ $bits - 1 ] // 0)) << 1;
        $next[$bits] = $code;
    }
    for my $s (0 .. $#$lengths) {
        my $len = $lengths->[$s] or next;
        $symbol{ sprintf '%0*b', $len, $next[$len]++ } = $s;
    }
    return \%symbol;
}

# ---- what a block takes, each of the three ways ------------------------------ #

sub more_bits {
    my ($lengths, $distances) = @_;
    my $bits = 0;
    $bits += $lengths->[ 257 + $_ ] * $LENGTH_MORE[$_] for 0 .. 28;
    $bits += $distances->[$_] * $DISTANCE_MORE[$_] for 0 .. 29;
    return $bits;
}

# Three bits, noughts to the end of the byte, the length twice, the bytes.
sub stored_cost {
    my ($bytes, $held) = @_;
    return 3 + (-($held + 3) % 8) + 32 + 8 * $bytes;
}

sub fixed_cost {
    my ($lengths, $distances) = @_;
    my $bits = 3 + more_bits($lengths, $distances);
    $bits += $lengths->[$_] * $FIXED[$_] for 0 .. 285;
    $bits += 5 * $_ for @$distances;
    return $bits;
}

# Codes built for a block: their lengths, how the lengths are written down,
# and what all of it takes with the symbols.
sub built_plan {
    my ($lengths, $distances) = @_;
    my $length_bits   = lengths_for($lengths, 15);
    my $distance_bits = lengths_for($distances, 15);
    my ($hlit, $hdist) = (286, 30);
    $hlit--  while !$length_bits->[ $hlit - 1 ];
    $hdist-- while $hdist > 1 && !$distance_bits->[ $hdist - 1 ];
    my @listed = (@{$length_bits}[ 0 .. $hlit - 1 ], @{$distance_bits}[ 0 .. $hdist - 1 ]);

    my @packed;
    my $i = 0;
    while ($i < @listed) {
        my $value = $listed[$i];
        my $run   = 1;
        $run++ while $i + $run < @listed && $listed[ $i + $run ] == $value;
        $i += $run;
        if (!$value) {
            while ($run >= 11) {
                push @packed, 18;
                $run -= $run > 138 ? 138 : $run;
            }
            if ($run >= 3) {
                push @packed, 17;
                $run = 0;
            }
        }
        else {
            push @packed, $value;
            $run--;
            while ($run >= 3) {
                push @packed, 16;
                $run -= $run > 6 ? 6 : $run;
            }
        }
        push @packed, ($value) x $run;
    }
    my @uses = (0) x 19;
    $uses[$_]++ for @packed;
    my $packer_bits = lengths_for(\@uses, 7);
    my $hclen = 19;
    $hclen-- while $hclen > 4 && !$packer_bits->[ $PACKER_ORDER[ $hclen - 1 ] ];

    my $bits = 3 + 5 + 5 + 4 + 3 * $hclen + more_bits($lengths, $distances);
    $bits += $packer_bits->[$_] + $PACKER_MORE[$_] for @packed;
    $bits += $lengths->[$_] * $length_bits->[$_] for 0 .. 285;
    $bits += $distances->[$_] * $distance_bits->[$_] for 0 .. 29;
    return {
        bits => $bits, hlit => $hlit, hdist => $hdist, hclen => $hclen, packed => \@packed, packer_bits => $packer_bits,
        length_bits => [ @{$length_bits}[ 0 .. $hlit - 1 ] ], distance_bits => [ @{$distance_bits}[ 0 .. $hdist - 1 ] ],
    };
}

# ---- a stream read by this file ---------------------------------------------- #

# The bits of a stream as text, the lowest bit of each byte first, which is
# the order they are read in.
my ($bits, $at);

sub number {
    my ($n) = @_;
    die "the stream ends inside a number at bit $at" if $at + $n > length $bits;
    my $value = $n ? oct('0b' . scalar reverse substr $bits, $at, $n) : 0;
    $at += $n;
    return $value;
}

sub symbol {
    my ($codes) = @_;
    for my $len (1 .. 15) {
        my $s = $codes->{ substr $bits, $at, $len };
        next unless defined $s;
        $at += $len;
        return $s;
    }
    die "no code at bit $at";
}

# Every block of a stream, and the sum that ends it. Dies on what is not one.
sub parsed {
    my ($stream) = @_;
    $bits = unpack 'b*', $stream;
    $at   = 16;
    my (@blocks, $last);
    my $written = 0;
    do {
        my %b = (at => $at, held => $at % 8, bytes => 0, furthest => 0, longest => 0, far_threes => 0, lengths => [ (0) x 286 ], distances => [ (0) x 30 ]);
        $last = number(1);
        $b{kind} = number(2);
        die "a block of no kind at bit $b{at}" if $b{kind} == 3;
        if ($b{kind} == 0) {
            $at += -$at % 8;
            my ($n, $turned) = (number(16), number(16));
            die 'the two lengths of a stored block do not agree' unless ($n ^ $turned) == 0xFFFF;
            die 'a stored block runs past the stream' if $at + 8 * $n > length $bits;
            $b{bytes} = $n;
            $at += 8 * $n;
        }
        else {
            my ($length_bits, $distance_bits) = (\@FIXED, [ (5) x 30 ]);
            if ($b{kind} == 2) {
                my ($hlit, $hdist, $hclen) = (number(5) + 257, number(5) + 1, number(4) + 4);
                die "tables of $hlit and $hdist codes" if $hlit > 286 || $hdist > 30;
                my @packer_bits = (0) x 19;
                $packer_bits[ $PACKER_ORDER[$_] ] = number(3) for 0 .. $hclen - 1;
                my $packers = codes_for(\@packer_bits);
                my (@listed, @packed);
                while (@listed < $hlit + $hdist) {
                    my $s = symbol($packers);
                    push @packed, $s;
                    if ($s < 16) { push @listed, $s }
                    elsif ($s == 16) {
                        die 'the same again, with nothing before it' unless @listed;
                        push @listed, ($listed[-1]) x (3 + number(2));
                    }
                    elsif ($s == 17) { push @listed, (0) x (3 + number(3)) }
                    else             { push @listed, (0) x (11 + number(7)) }
                }
                die 'the lengths run past their two tables' if @listed != $hlit + $hdist;
                $length_bits   = [ @listed[ 0 .. $hlit - 1 ] ];
                $distance_bits = [ @listed[ $hlit .. $#listed ] ];
                @b{qw(hlit hdist hclen packer_bits packed length_bits distance_bits)}
                    = ($hlit, $hdist, $hclen, \@packer_bits, \@packed, $length_bits, $distance_bits);
            }
            my ($lengths, $distances) = (codes_for($length_bits), codes_for($distance_bits));
            for (;;) {
                my $s = symbol($lengths);
                die "symbol $s, which no block may hold" if $s > 285;
                $b{lengths}[$s]++;
                last if $s == 256;
                if ($s < 256) {
                    $b{bytes}++;
                    next;
                }
                my $len  = $LENGTH_FROM[ $s - 257 ] + number($LENGTH_MORE[ $s - 257 ]);
                my $d    = symbol($distances);
                die "distance symbol $d, which no block may hold" if $d > 29;
                my $back = $DISTANCE_FROM[$d] + number($DISTANCE_MORE[$d]);
                die "a match from $back back with only " . ($written + $b{bytes}) . ' bytes written' if $back > $written + $b{bytes};
                $b{distances}[$d]++;
                $b{furthest} = $back if $back > $b{furthest};
                $b{longest}  = $len  if $len > $b{longest};
                $b{far_threes}++ if $len == 3 && $back > 4096;
                $b{bytes} += $len;
            }
        }
        $b{bits} = $at - $b{at};
        $written += $b{bytes};
        push @blocks, \%b;
    } until $last;
    $at += -$at % 8;
    die 'the stream does not end with its sum and nothing else' unless $at + 32 == length $bits;
    return (\@blocks, unpack 'N', substr $stream, -4);
}

# What the engine showed of each block as it wrote it.
sub records {
    my ($shown) = @_;
    return map {
        my @n = unpack 'N319', $_;
        { kind => $n[0], bytes => $n[1] * 4294967296 + $n[2], lengths => [ @n[ 3 .. 288 ] ], distances => [ @n[ 289 .. 318 ] ] };
    } unpack '(a1276)*', $shown;
}

# ---- everything that is held for one input ----------------------------------- #

my (%won, %seen, @sizes, %read, %shown);
my ($blocks_held, $ties, $built_held) = (0, 0, 0);

sub complaints {
    my ($name, $in, $quiet) = @_;
    my @got = Image::Pixels::_deflate($in);
    return ('the door answered ' . scalar(@got) . ' things, the first of them ' . ($got[0] // 'undef'))
        unless @got == 6 && $got[0] eq 'ok' && !grep { !defined } @got;
    my (undef, $stream, $stored, $fixed, $built, $shown) = @got;
    my @wrong;

    push @wrong, 'the stream is not plain bytes' if utf8::is_utf8($stream) || utf8::is_utf8($shown);
    my @back = Image::Pixels::_inflate($stream, length $in);
    push @wrong, 'the engine does not unpack it to what went in' unless @back == 2 && $back[0] eq 'ok' && $back[1] eq $in;
    if ($zlib) {
        my $there = elsewhere($stream);
        push @wrong, 'the common library does not unpack it to what went in' unless defined $there && $there eq $in;
    }
    my @again = Image::Pixels::_deflate($in);
    push @wrong, 'packed a second time it is other bytes' unless @again == 6 && $again[1] eq $stream && $again[5] eq $shown;
    push @wrong, 'it does not begin with 78 9C' unless substr($stream, 0, 2) eq "\x78\x9C";

    # Never longer than what went in would be stored: itself, five bytes for
    # each 65,535 of it or part of that, and six. No bytes are one block.
    my $pieces = length($in) ? int((length($in) + 65534) / 65535) : 1;
    my $bound  = length($in) + 5 * $pieces + 6;
    push @wrong, sprintf('it is %d bytes, and what went in would be %d stored', length $stream, $bound) if length($stream) > $bound;

    my ($blocks, $sum) = eval { parsed($stream) };
    return (@wrong, "this file's reader could not read it: $@") unless $blocks;
    push @wrong, 'the sum that ends it is not the Adler-32 of what went in' unless $sum == adler($in);
    my @records = records($shown);
    push @wrong, sprintf('it has %d blocks, and %d were shown as they were written', scalar @$blocks, scalar @records) unless @$blocks == @records;
    push @wrong, sprintf('it has %d blocks, and what went in is %d pieces of 65,535', scalar @$blocks, $pieces) unless @$blocks == $pieces;
    my @kinds = (0, 0, 0);
    $kinds[ $_->{kind} ]++ for @$blocks;
    push @wrong, "its blocks are @kinds of each kind and the engine counted $stored $fixed $built" unless "@kinds" eq "$stored $fixed $built";

    my $held = 0;
    for my $i (0 .. $#$blocks) {
        my ($block, $record) = ($blocks->[$i], $records[$i]);
        last unless $record;
        my $what = 'block ' . ($i + 1);
        push @wrong, "$what is $KIND[$block->{kind}], and was shown as kind $record->{kind}" unless $block->{kind} == $record->{kind};
        push @wrong, "$what holds $block->{bytes} bytes, and was shown as $record->{bytes}" unless $block->{bytes} == $record->{bytes};
        push @wrong, "$what holds $record->{bytes} bytes and is not the last" if $i < $#$blocks && $record->{bytes} != 65535;
        push @wrong, "$what is shown with its end used $record->{lengths}[256] times" unless $record->{lengths}[256] == 1;
        push @wrong, "$what holds $block->{far_threes} matches of three bytes from more than 4,096 back" if $block->{far_threes};
        if ($block->{kind}) {
            push @wrong, "$what holds other symbols than were shown" unless "@{ $block->{lengths} }" eq "@{ $record->{lengths} }";
            push @wrong, "$what holds other distances than were shown" unless "@{ $block->{distances} }" eq "@{ $record->{distances} }";
        }
        $held += $record->{bytes};

        # What it would take each way, and the cheapest, the earlier of two
        # that take the same.
        my $plan = built_plan($record->{lengths}, $record->{distances});
        my @cost = (stored_cost($record->{bytes}, $block->{held}), fixed_cost($record->{lengths}, $record->{distances}), $plan->{bits});
        my ($cheapest) = sort { $cost[$a] <=> $cost[$b] || $a <=> $b } 0 .. 2;
        push @wrong, "$what is $KIND[$block->{kind}], and the three ways take @cost bits" unless $block->{kind} == $cheapest;
        push @wrong, "$what takes $block->{bits} bits, and this file makes that way $cost[$block->{kind}]" unless $block->{bits} == $cost[ $block->{kind} ];
        $won{ $block->{kind} }++;
        $blocks_held++;
        $ties++ if 1 < grep { $_ == $cost[$cheapest] } @cost;

        # Codes built for it are the rule's, written down as the rule says.
        next unless $block->{kind} == 2;
        $built_held++;
        for my $part (qw(hlit hdist hclen)) {
            push @wrong, "$what has $part of $block->{$part}, and by the rule it is $plan->{$part}" unless $block->{$part} == $plan->{$part};
        }
        for my $part (qw(length_bits distance_bits packer_bits packed)) {
            push @wrong, "$what: $part is not the rule's" unless "@{ $block->{$part} }" eq "@{ $plan->{$part} }";
        }
    }
    push @wrong, "its blocks hold $held bytes of the " . length($in) . ' that went in' unless $held == length $in;

    $seen{stored} += $stored;
    $seen{fixed}  += $fixed;
    $seen{built}  += $built;
    $read{$name}  = $blocks;
    $shown{$name} = \@records;
    push @sizes, [ $name, length $in, length $stream, $zlib ? packed_elsewhere($in) : undef ] unless $quiet;
    return @wrong;
}

sub held {
    my ($name, $in) = @_;
    my @wrong = complaints($name, $in);
    my $stream_len = @sizes && $sizes[-1][0] eq $name ? $sizes[-1][2] : '?';
    return is_deeply(\@wrong, [], sprintf('%s, %d bytes into %s: read back alike, the same twice, no longer than stored, each block the cheapest way and its codes the rule\'s',
        $name, length $in, $stream_len));
}

# ---- what goes in ------------------------------------------------------------ #

# Numbers in no order, the same on every machine.
my $state = 0x9E3779B9;
sub another {
    $state ^= ($state << 13) & 0xFFFFFFFF;
    $state ^= $state >> 17;
    $state ^= ($state << 5) & 0xFFFFFFFF;
    return $state;
}

# Bytes that nothing can pack.
sub noise { my ($n) = @_; return pack 'C*', map { (another() >> 11) & 0xFF } 1 .. $n }

# Twenty letters in no order: no long run comes twice, and some letters come
# far more often than others, which is what codes built for a block are for.
sub letters {
    my ($n) = @_;
    my @of = split //, "eeeetttaaooinshrdlu \n";
    return join '', map { $of[ (another() >> 9) % @of ] } 1 .. $n;
}

my @WORDS = qw(the of and a to in is you that it he was for on are as with his they at be this have from or one had by word
    but not what all were we when your can said there use an each which she do how their if will up other about out many then
    them these so some her would make like him into time has look two more write go see number no way could people my than
    first water been call who oil its now find long down day did get come made may part picture pixel row stream);

sub words {
    my ($n) = @_;
    my $text = '';
    while (length($text) < $n) {
        $text .= $WORDS[ (another() >> 7) % @WORDS ];
        $text .= (another() >> 5) % 11 ? ' ' : (another() >> 5) % 3 ? ', ' : ".\n";
    }
    return substr $text, 0, $n;
}

# Bytes in which no three come twice, so that no match can be found among
# them, of eight letters used unequally, so that codes are worth building.
my $unrepeated = do {
    my @of = split //, 'aaaaaabbbbbccccdddeefgh';
    my ($text, %had) = ('ab');
    my $stuck = 0;
    while (length($text) < 400 && $stuck < 400) {
        my $next = $of[ (another() >> 9) % @of ];
        my $three = substr($text, -2) . $next;
        if ($had{$three}++) { $stuck++; next }
        $text .= $next;
        $stuck = 0;
    }
    $text;
};

my $letters = letters(65_537);
my $twice   = noise(1000);
my @inputs  = (
    [ 'a byte three times'                  => 'a' x 3 ],
    [ 'a byte 258 times'                    => "\0" x 258 ],
    [ 'a byte 259 times'                    => "\0" x 259 ],
    [ 'a byte 100,000 times'                => 'z' x 100_000 ],
    [ 'words'                               => words(20_000) ],
    [ 'words, five blocks of them'          => words(300_000) ],
    [ '65,535 letters'                      => substr($letters, 0, 65_535) ],
    [ '65,536 letters'                      => substr($letters, 0, 65_536) ],
    [ '65,537 letters'                      => $letters ],
    [ 'bytes that nothing can pack'         => noise(70_000) ],
    [ 'every byte once'                     => join('', map { chr } 0 .. 255) ],
    [ 'the same 1,000 bytes 32,768 apart'   => $twice . noise(31_768) . $twice ],
    [ 'the same 1,000 bytes 32,769 apart'   => $twice . noise(31_769) . $twice ],
    [ 'no three bytes twice'                => $unrepeated ],
    [ 'words, then bytes that nothing can pack, then words' => words(65_535) . noise(65_535) . words(40_000) ],
);

# The rows of ten pictures as they are drawn, large and small.
{
    my $dir = 't/data/pictures';
    my @drawn;
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^#/;
        my ($file, $kind, $verdict, $width, $height) = split ' ', $line;
        push @drawn, [ $file, $width * $height ] if $verdict eq 'drawn';
    }
    close $list;
    @drawn = sort { $b->[1] <=> $a->[1] || $a->[0] cmp $b->[0] } @drawn;
    cmp_ok(scalar @drawn, '>=', 100, 'there are pictures to take rows from');
    for my $pick (map { $drawn[ int($_ * $#drawn / 9) ] } 0 .. 9) {
        my $picture = Image::Pixels::decode_file("$dir/$pick->[0]") or die "$pick->[0] is not drawn";
        push @inputs, [ "the rows of $pick->[0]" => $picture->{rgba} ];
    }
}

# ---- nothing, and one byte ---------------------------------------------------- #

{
    my @got = Image::Pixels::_deflate('');
    is(unpack('H*', $got[1] // ''), '789c030000000001', 'no bytes at all are the two bytes that begin a stream, one block that holds only its end, and the sum of nothing');
    is("@got[2 .. 4]", '0 1 0', 'and that block is in the fixed codes');
    is_deeply([ complaints('nothing', '') ], [], 'which is read back alike, is the same twice, and is the cheapest of the three ways');
}

{
    my (@wrong, %kind, %length);
    for my $byte (0 .. 255) {
        my $name = "the byte $byte";
        push @wrong, map { "$name: $_" } complaints($name, chr $byte, 1);
        $kind{ $read{$name} ? join(' ', map { $_->{kind} } @{ $read{$name} }) : 'unread' }++;
    }
    is_deeply(\@wrong, [], 'each of the 256 bytes by itself is read back alike, the same twice, and the cheapest of the three ways');
    is_deeply(\%kind, { 1 => 256 }, 'and each is one block in the fixed codes');
}

# ---- the set ------------------------------------------------------------------ #

held(@$_) for @inputs;

cmp_ok($seen{stored}, '>', 0, "blocks that are stored were written: $seen{stored}");
cmp_ok($seen{fixed},  '>', 0, "and blocks in the fixed codes: $seen{fixed}");
cmp_ok($seen{built},  '>', 0, "and blocks in codes built for them: $seen{built}");
is(($won{0} // 0) + ($won{1} // 0) + ($won{2} // 0), $blocks_held, "$blocks_held blocks in all were each costed three ways by this file, and each was written the cheapest");
cmp_ok($built_held, '>=', 10, "$built_held of them have codes built for them, each the lengths the rule gives and written down as it says");
note("$ties of those blocks had two ways that take the same bits. Blocks that do are made further down");

# ---- matches ------------------------------------------------------------------ #

{
    my $near = $read{'the same 1,000 bytes 32,768 apart'}[0];
    is($near->{kind}, 2, 'bytes that come again 32,768 on are in one block with codes built for it');
    is($near->{furthest}, 32_768, 'which holds a match from 32,768 back, the furthest the format has');
    is($near->{longest}, 258, 'of 258 bytes, the longest it has');

    my $far = $shown{'the same 1,000 bytes 32,769 apart'}[0];
    my $long = 0;
    $long += $far->{lengths}[$_] for 259 .. 285;
    is($long, 0, 'bytes that come again 32,769 on are past it: no match of five bytes or more was found among them');
    is($read{'the same 1,000 bytes 32,769 apart'}[0]{kind}, 0, 'and that block is stored');
}

{
    # A block with no match in it still names one distance, with a code of
    # no bits. Both readers took it above. This is that it was such a block.
    my ($block)  = @{ $read{'no three bytes twice'} };
    my ($record) = @{ $shown{'no three bytes twice'} };
    cmp_ok(length $unrepeated, q{>=}, 150, 'there are ' . length($unrepeated) . ' bytes in which no three come twice');
    is($block->{kind}, 2, 'they are written with codes built for them');
    is(join(' ', grep { $_ } @{ $record->{distances} }), '', 'with no match among them');
    is("$block->{hdist} @{ $block->{distance_bits} }", '1 0', 'and the block names one distance, whose code has no bits');

    # And one with matches that are all the same distance back names that
    # one, in a code of one bit.
    my ($run) = @{ $read{'a byte 100,000 times'} };
    is($run->{kind}, 2, 'a byte many times over is written with codes built for it');
    is(join(' ', grep { $_ } @{ $run->{distance_bits} }), '1', 'whose one distance has a code of one bit');
    is($run->{furthest}, 1, 'and that distance is one byte back');
}

# ---- the blocks of a long input ------------------------------------------------ #

{
    my @blocks = @{ $shown{'words, five blocks of them'} };
    is(join(' ', map { $_->{bytes} } @blocks), '65535 65535 65535 65535 37860', 'a long input is cut every 65,535 bytes, and no match runs past a cut');
    my @mixed = map { $_->{kind} } @{ $read{'words, then bytes that nothing can pack, then words'} };
    is("@mixed", '2 0 2', 'and each block is written its own way: words with codes, bytes that nothing can pack stored, words with codes again');
}

# ---- two ways that take the same ---------------------------------------------- #

# No block of the set above has two ways that take the same bits, so the
# rule for that would go unheld. These three were found by trying small
# inputs until each pair of ways came out level and cheapest: bytes of 128
# and over in no order, the first 37 of them and all 217, and thirty letters.
{
    my $high = pack 'H*', 'b08efbc9a9ecdd85ddb4f4cb9ed4c985f3f5d6bbf4fef4d58bf981e2ed85e4d8879afbe0c9'
        . 'f388d4b2d6f8e1f1cededef9d7a49aa091d2a0d9c4dcd99cf788b981ccdfaebfc5aea4e3b385d5cae0b0ea99b6b7c2e58ea9f7deaf86f5c3aa89f0eea9b1bd8eae90bb'
        . '8ed4cad194b2f0dce3e5edb39afac0d8bc96d4a5df859ed0dd99a3b1e0c0bbd4beb481a5fd92eeb7d0edceb1fcf495a8abaaa18feefdb0ec91c981c5c4dbfeb697c3a1'
        . 'e190d2d9fda1bca0fda3f7aae5dbbda6a79faebdc8bda18ccab4b2c5e0b0adf89c81d8bcaca28fa9e1e7d3e2f9f2';
    is(length $high, 217, 'there are 217 bytes of 128 and over to make level costs of');
    my $before = $ties;
    for my $tie ([ 0, 1, substr($high, 0, 37) ], [ 0, 2, $high ], [ 1, 2, ' ereeste oeadttionttoaredto os' ]) {
        my ($first, $second, $in) = @$tie;
        my $name = "level: $KIND[$first] and $KIND[$second]";
        is_deeply([ complaints($name, $in, 1) ], [], length($in) . ' bytes that cost the same two ways are read back alike and written the cheapest way');
        my ($block)  = @{ $read{$name} };
        my ($record) = @{ $shown{$name} };
        my @cost = (stored_cost($record->{bytes}, 0), fixed_cost($record->{lengths}, $record->{distances}),
                    built_plan($record->{lengths}, $record->{distances})->{bits});
        my ($least) = sort { $a <=> $b } @cost;
        ok($cost[$first] == $least && $cost[$second] == $least, "$KIND[$first] and $KIND[$second] they take $least bits each, and no way takes fewer (@cost)");
        is($block->{kind}, $first, "and they are written $KIND[$first], which is the earlier of the two");
    }
    is($ties - $before, 3, 'so three blocks with two level ways were written, each the earlier way');
}

# ---- sizes beside the common library ------------------------------------------- #

SKIP: {
    skip 'the common library is not here', 2 unless $zlib;
    my ($ours, $theirs) = (0, 0);
    note(sprintf '%-52s %9s %9s %9s', 'what went in', 'bytes', 'here', 'zlib -9');
    for my $size (@sizes) {
        note(sprintf '%-52s %9d %9d %9d', @$size);
        $ours   += $size->[2];
        $theirs += $size->[3];
    }
    note(sprintf '%-52s %9s %9d %9d', 'in all', '', $ours, $theirs);
    cmp_ok($theirs, '>', 100_000, "the common library packs the set into $theirs bytes when it tries hardest");
    # Set from what was measured, with room. It is here to catch a packer
    # that has stopped finding matches, and for nothing else.
    cmp_ok($ours, '<=', int($theirs * 1.15), "and this packs it into $ours, which is no more than 15 parts in 100 over that");
}

# ---- the two sums -------------------------------------------------------------- #

{
    is(sprintf('%08x', Image::Pixels::_crc32('123456789')), 'cbf43926', 'the CRC-32 of the nine digits is the one every table of them gives');
    is(sprintf('%08x', Image::Pixels::_adler32('Wikipedia')), '11e60398', 'and the Adler-32 of a well known word is the well known sum');
    is(Image::Pixels::_crc32(''), 0, 'the CRC-32 of no bytes is 0');
    is(Image::Pixels::_adler32(''), 1, 'and the Adler-32 of none is 1');

    my (@crc_wrong, @adler_wrong, @library_wrong);
    for my $input ([ nothing => '' ], @inputs) {
        my ($name, $in) = @$input;
        push @crc_wrong,   $name unless Image::Pixels::_crc32($in) == crc($in);
        push @adler_wrong, $name unless Image::Pixels::_adler32($in) == adler($in);
        next unless $zlib;
        push @library_wrong, $name
            unless Image::Pixels::_crc32($in) == Compress::Raw::Zlib::crc32($in) && Image::Pixels::_adler32($in) == Compress::Raw::Zlib::adler32($in);
    }
    is_deeply(\@crc_wrong, [], 'the CRC-32 of every input is what a second making of it in this file gives');
    is_deeply(\@adler_wrong, [], 'and so is the Adler-32');
  SKIP: {
        skip 'the common library is not here', 1 unless $zlib;
        is_deeply(\@library_wrong, [], 'and the common library gives both as well');
    }

    # Each goes on from where it left off: a short input cut in two at every
    # place, and a long one cut at places on both sides of where the sums
    # are brought back under their limit.
    my $short = substr words(400), 0, 300;
    my @cut;
    for my $at (0 .. length $short) {
        my ($head, $tail) = (substr($short, 0, $at), substr($short, $at));
        push @cut, "the CRC-32 at $at" unless Image::Pixels::_crc32($tail, Image::Pixels::_crc32($head)) == crc($short);
        push @cut, "the Adler-32 at $at" unless Image::Pixels::_adler32($tail, Image::Pixels::_adler32($head)) == adler($short);
    }
    is_deeply(\@cut, [], 'a sum of 300 bytes taken in two pieces is the sum of the whole, wherever the cut is');
    my $long = "\xFF" x 20_000;
    my @long_cut;
    for my $at (1, 5551, 5552, 5553, 11_104, 19_999) {
        push @long_cut, "at $at" unless Image::Pixels::_adler32(substr($long, $at), Image::Pixels::_adler32(substr $long, 0, $at)) == adler($long)
            && Image::Pixels::_crc32(substr($long, $at), Image::Pixels::_crc32(substr $long, 0, $at)) == crc($long);
    }
    is_deeply(\@long_cut, [], 'and so are the sums of 20,000 bytes of 255, which are the bytes that fill a sum fastest');
}

# ---- memory that runs out ------------------------------------------------------ #

for my $case ([ 'words and bytes that nothing can pack' => words(9000) . noise(3000) ], [ 'three blocks' => words(70_000) . ('q' x 70_000) ]) {
    my ($name, $in) = @$case;
    my @plain = Image::Pixels::_deflate($in);

    # The allocator a test puts in hands out memory full of a pattern, where
    # the system's own is mostly noughts.
    Image::Pixels::_allocator_hook(-1);
    my @whole = Image::Pixels::_deflate($in);
    my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
    Image::Pixels::_allocator_restore();
    ok(@whole == 6 && $whole[1] eq $plain[1], "$name: packed from memory that came full of a pattern, the stream is the same");
    is($live, 0, "and all that was asked for is given back, in $calls askings");

    my (@wrong, @kept);
    for my $room (0 .. $calls - 1) {
        Image::Pixels::_allocator_hook($room);
        my @got  = Image::Pixels::_deflate($in);
        my $left = Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        push @wrong, "after $room: " . scalar(@got) . ' things, the first ' . ($got[0] // 'undef') unless @got == 1 && $got[0] eq $no_memory;
        push @kept, "after $room: $left" if $left;
    }
    is_deeply(\@wrong, [], "with memory for fewer than its $calls askings the answer is that there was none, and no stream");
    is_deeply(\@kept, [], 'and each time nothing is left held');
}
is(Image::Pixels::_allocator_live(), 0, 'and afterwards no allocator is left in the place of the system\'s');

done_testing;
