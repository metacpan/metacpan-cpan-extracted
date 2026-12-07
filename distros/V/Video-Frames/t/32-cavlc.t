#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Frames;

require(File::Spec->catfile(File::Basename::dirname(File::Spec->rel2abs(__FILE__)), 'frames.pl'));

my $state = 9321;
sub drawn {
    $state = ((($state >> 16) * 1103515245 % 32768) * 65536 + ($state & 65535) * 1103515245 + 12345) % 2147483648;
    return $state >> 8;
}

# The rows of the tables, as the engine numbers them: five tables of
# coeff_token of 68 rows, fifteen of total_zeros of 16, three of the colour
# DC's of 4, seven of run_before of 15.
sub row_name {
    my ($row) = @_;
    if ($row < 340) {
        my ($table, $total, $ones) = (int($row / 68), int(($row % 68) / 4), $row % 4);
        return 'coeff_token, nC ' . ('0 to 1', '2 to 3', '4 to 7', '8 and more', '-1')[$table] . ": $total levels, $ones trailing ones";
    }
    $row -= 340;
    return 'total_zeros, ' . (int($row / 16) + 1) . ' levels: ' . ($row % 16) . ' noughts' if $row < 240;
    $row -= 240;
    return 'total_zeros of colour DC, ' . (int($row / 4) + 1) . ' levels: ' . ($row % 4) . ' noughts' if $row < 12;
    $row -= 12;
    return 'run_before, ' . (int($row / 15) < 6 ? int($row / 15) + 1 : 'more than 6') . ' noughts to come: a run of ' . ($row % 15);
}

Video::Frames::_rows(1);

# A block written by the encoder is read back by the decoder, which shares
# no code and no table with it: the same levels, from the same bits.
sub round_trip {
    my ($most, $nc, @levels) = @_;
    my ($said, $bytes, $bits, $read, $used, @back) = Video::Frames::_block($most, $nc, @levels);
    return "the encoder said $said" if $said < 0;
    return 'the count of levels is ' . $said . ' and not ' . scalar(grep { $_ } @levels) if $said != grep { $_ } @levels;
    return "the decoder said $read of a block of $said levels" if $read != $said;
    return "the decoder read $used bits of $bits" if $used != $bits;
    return "the levels came back as @back" if "@back" ne "@levels";
    return '';
}

{
    my ($wrong, $first, $tried) = (0, '', 0);
    for my $n (1 .. 10000) {
        my $most = (16, 16, 15, 4)[ $n % 4 ];
        my $nc = $most == 4 ? -1 : (0, 1, 2, 3, 4, 5, 7, 8, 12, 16)[ drawn() % 10 ];
        my $dense = drawn() % 8;
        my $size = (1, 1, 2, 3, 8, 40, 300, 2000)[ drawn() % 8 ];
        my @levels = map { drawn() % 8 < $dense ? (drawn() % (2 * $size + 1)) - $size : 0 } 1 .. $most;
        my $said = round_trip($most, $nc, @levels);
        $tried++;
        if ($said) {
            $wrong++;
            $first ||= "most $most, nC $nc, levels @levels: $said";
        }
    }
    is($wrong, 0, "$tried blocks from a written generator are read back as they were written") or diag($first);
}

# Blocks made by hand.
my @by_hand = (
    [ 'no levels', 16, 0, (0) x 16 ],
    [ 'no levels where the neighbours had many', 16, 9, (0) x 16 ],
    [ 'sixteen levels', 16, 0, map { $_ % 2 ? 3 : -4 } 1 .. 16 ],
    [ 'sixteen ones', 16, 2, (1) x 16 ],
    [ 'three trailing ones', 16, 0, 5, 0, -3, 0, 1, -1, 1, (0) x 9 ],
    [ 'a first level that is not a trailing one though it is 1', 16, 0, 4, 1, 1, -1, 1, (0) x 11 ],
    [ 'four ones, of which three trail', 16, 4, 1, 1, 1, 1, (0) x 12 ],
    [ 'two trailing ones and a level of 2 before them', 16, 0, 2, 1, -1, (0) x 13 ],
    [ 'a level that needs the escape from no suffix', 16, 0, 40, (0) x 15 ],
    [ 'and its negative', 16, 0, -40, (0) x 15 ],
    [ 'a level of 15, the last before the long code', 16, 0, 15, (0) x 15 ],
    [ 'a level of 16, the first in it', 16, 0, 16, (0) x 15 ],
    [ 'a suffix that has grown to its longest', 16, 0, 200, 190, 100, 49, 25, 13, 7, 4, 2, 1, (0) x 6 ],
    [ 'the escape with the longest suffix', 16, 0, 2000, 1500, 1000, 500, 250, 120, 60, 30, 15, 8, 4, (0) x 5 ],
    [ 'the largest level every code can say', 16, 0, 2064, (0) x 15 ],
    [ 'and the smallest', 16, 0, -2064, (0) x 15 ],
    [ 'more than ten levels, which begin with a suffix', 16, 0, (7) x 11, (0) x 5 ],
    [ 'fifteen levels of a block whose first travels apart', 15, 3, map { $_ - 8 || 1 } 1 .. 15 ],
    [ 'four DC levels of a colour plane', 4, -1, 3, -1, 0, 1 ],
    [ 'one DC level after three noughts', 4, -1, 0, 0, 0, -6 ],
);
push @by_hand, [ "one level after $_ noughts", 16, 0, (0) x $_, 9, (0) x (15 - $_) ] for 0 .. 15;
push @by_hand, [ "two levels with $_ noughts between them", 16, 1, 3, (0) x $_, -2, (0) x (14 - $_) ] for 0 .. 14;
push @by_hand, [ "three levels, a run of 1 and a run of $_", 16, 2, 2, 0, 5, (0) x $_, 1, (0) x (12 - $_) ] for 0 .. 12;
# A block for every count of levels with every count of trailing ones, at
# every kind of neighbour, and for every count of levels with every count
# of noughts before the last: so that each row of each table is written.
for my $nc (0, 2, 4, 8) {
    for my $total (1 .. 16) {
        for my $ones (0 .. ($total < 3 ? $total : 3)) {
            # Levels of 2 and then the ones. Where three ones trail, a
            # level before them may be anything.
            my @levels = ((2) x ($total - $ones), (1, -1, 1)[ 0 .. $ones - 1 ]);
            push @by_hand, [ "$total levels of which $ones trail as ones, nC $nc", 16, $nc, @levels, (0) x (16 - $total) ];
        }
    }
}
for my $total (1 .. 15) {
    for my $zeros (0 .. 16 - $total) {
        my @levels = ((0) x $zeros, map { $_ % 2 ? 5 : -3 } 1 .. $total);
        push @by_hand, [ "$total levels after $zeros noughts", 16, 0, @levels, (0) x (16 - $total - $zeros) ];
    }
}
for my $total (1 .. 3) {
    for my $zeros (0 .. 4 - $total) {
        push @by_hand, [ "$total colour DC levels after $zeros noughts", 4, -1, (0) x $zeros, (4) x $total, (0) x (4 - $total - $zeros) ];
    }
}
for my $total (0 .. 4) {
    for my $ones (0 .. ($total < 3 ? $total : 3)) {
        push @by_hand, [ "$total colour DC levels of which $ones trail as ones", 4, -1, (0) x (4 - $total), (3) x ($total - $ones), (1) x $ones ];
    }
}
for my $left (1 .. 14) {
    for my $run (0 .. $left) {
        # Two levels: the noughts before the last are `left`, of which
        # `run` lie between the two.
        push @by_hand, [ "a run of $run with $left noughts to come", 16, 0, (0) x ($left - $run), 6, (0) x $run, -6, (0) x (14 - $left) ];
    }
}

for my $case (@by_hand) {
    my ($what, @block) = @$case;
    is(round_trip(@block), '', "$what is read back as it was written");
}
is((Video::Frames::_block(16, 0, 2065, (0) x 15))[0], -2, 'a level one larger than any code can say is said to be so');
is((Video::Frames::_block(16, 0, -2065, (0) x 15))[0], -2, 'and so is its negative');
is((Video::Frames::_block(16, 0, 0, 0, 5000, (0) x 13))[0], -2, 'wherever it lies');

# The encoder's tables and the decoder's, row by row. The decoder's were
# written out of the text of the standard by a tool.
{
    my ($differ, $rows) = (0, 0);
    my %kind_of = (0 => [ 0, 68 ], 1 => [ 1, 16 ], 2 => [ 2, 4 ], 3 => [ 3, 15 ]);
    for my $row (0 .. 340 + 240 + 12 + 105 - 1) {
        my ($length, $bits) = Video::Frames::_row($row);
        next unless $length;
        my ($kind, $table, $value);
        if ($row < 340) {
            ($kind, $table, $value) = (0, int($row / 68), $row % 68);
            next if $table == 3;
        } elsif ($row < 580) {
            ($kind, $table, $value) = (1, int(($row - 340) / 16), ($row - 340) % 16);
        } elsif ($row < 592) {
            ($kind, $table, $value) = (2, int(($row - 580) / 4), ($row - 580) % 4);
        } else {
            ($kind, $table, $value) = (3, int(($row - 592) / 15), ($row - 592) % 15);
        }
        my ($their_length, $their_bits) = Video::Frames::_code($kind, $table, $value);
        $rows++;
        $differ++ if $their_length != $length || $their_bits != $bits;
    }
    is($differ, 0, "the encoder's $rows rows of codes are the decoder's, row by row");
    is($rows, 62 * 3 + 14 + 135 + 9 + 42, 'which is every row the standard has for this kind of video');
}

# Whole frames: the test frames at four qualities, so that the rows a real
# picture writes are counted with the rest.
{
    my $bytes = 0;
    for my $quality (1, 40, 70, 100) {
        for my $name (TestFrames::names()) {
            my @coded = Video::Frames::_coded(TestFrames::frame($name, 48, 32), width => 48, height => 32, quality => $quality);
            $bytes += $coded[3];
        }
    }
    cmp_ok($bytes, '>', 0, "the test frames at four qualities are $bytes bytes");
}

# The list: every row of every table, with how many times these tests
# wrote it. A row never written is named.
{
    my %written = Video::Frames::_rows();
    my @never = grep { !$written{$_} } sort { $a <=> $b } keys %written;
    is(scalar keys %written, 62 * 4 + 14 + 135 + 9 + 42, 'the tables have 448 rows');
    my $least = (sort { $a <=> $b } values %written)[0];
    diag(scalar(keys %written) . ' rows, each written at least ' . $least . ' times');
    diag('never written: ' . row_name($_)) for @never;
    is(scalar @never, 0, 'and no row of any table was never written');
}

# Noise at quality 100 is more than a macroblock may take, and is written
# as plain samples.
{
    my $frame = TestFrames::frame('noise-255', 32, 32);
    my @coded = Video::Frames::_coded($frame, width => 32, height => 32, quality => 100);
    my @plain = Video::Frames::_coded($frame, width => 32, height => 32, plain => 1);
    cmp_ok($coded[3], '>=', 4 * 384, 'noise at quality 100 takes at least the bytes of four macroblocks of plain samples');
    cmp_ok($coded[3], '<=', 4 * 400 + 16, 'and no more than 3,200 bits a macroblock');
    is($coded[4], 0, 'which rebuild to exactly the frame that went in');
    is($plain[4], 0, 'as a frame written all in plain samples does');
}

# A frame depends on its own pixels only: whatever came before it, it is
# coded to the same bytes. Two frames in a row differ in one number of
# their heads, which is 0 for the even and 1 for the odd, so the same frame
# is compared at two odd places and at two even ones.
{
    my @frames = map { TestFrames::frame($_, 32, 32) } qw(discs bars blend edges noise-8 slope chequer ramp-down noise-24 bars discs);
    my @alone = Video::Frames::_coded($frames[10], width => 32, height => 32);
    my @stream = split /\0\0\0\x01/, Video::Frames::_stream(\@frames, width => 32, height => 32);
    my @one = split /\0\0\0\x01/, Video::Frames::_stream([ $frames[10] ], width => 32, height => 32);
    is(scalar @stream, 14, 'a stream of eleven frames is two parameter sets and eleven slices, after the nothing before its first start code');
    is($stream[13], $one[3], 'a frame coded as the eleventh of a stream is the bytes it is coded to alone');
    is($stream[3], $stream[13], 'and the bytes it was coded to as the first');
    is($stream[4], $stream[12], 'the same frame as the second and as the tenth is the same bytes');
    isnt($stream[4], $stream[5], 'and two frames that differ are not');
    is(length $stream[13], $alone[3], 'as long as the frame is said to be');
}

done_testing;
