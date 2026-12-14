#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Errno ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl stream-reference.pl frames.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub held { opendir my $d, $dir or die; return [ sort grep { !/^\.\.?$/ } readdir $d ] }

my $OWN = StreamReference::own_id();
my $OTHER = join '', map { chr } 1 .. 16;
my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
my %size = (width => 32, height => 16);

is(unpack('H*', $OWN), 'c7e4f9e96938e0eff147c5ed5c705b5c', 'this module\'s own id is the MD5 of its text');

# The unit, at each length where its size is coded another way.
TestFrames::seeded(9);
for my $length (0, 1, 238, 239, 240, 493, 494, 495, 65_536) {
    my $data = join '', map { chr(TestFrames::drawn() % 256) } 1 .. $length;
    my ($code, $unit) = Video::Frames::_sei('', $data);
    is($code, 0, "data of $length bytes is made a unit");
    is($unit, StreamReference::sei($OWN, $data), 'which is the unit of the contract, behind this module\'s own id');
    is_deeply([ Video::Frames::_sei_find(pack('N', length $unit) . $unit) ], [ $OWN, $data ], 'and found again, it gives the id and the data');
}
is(unpack('H*', substr((Video::Frames::_sei('', 'x' x 239))[1], 1, 3)), '05ff00', 'at 239 bytes the size first takes two bytes, and the second is a nought');
is(unpack('H*', substr((Video::Frames::_sei('', 'x' x 494))[1], 1, 4)), '05ffff00', 'and at 494 three');

# Data that would make a start code, were it not guarded.
for my $case ([ 'noughts alone', "\0" x 40 ], [ 'a start code', "ab\0\0\1cd" ], [ 'a guarded pair', "ab\0\0\3cd" ], [ 'noughts at its end', "abc\0\0" ],
              [ 'every pair of bytes under four after two noughts', join '', map { "\0\0" . chr($_ >> 2) . chr($_ & 3) } 0 .. 15 ], [ 'bytes of 255', "\xFF" x 600 ]) {
    my ($what, $data) = @$case;
    my ($code, $unit) = Video::Frames::_sei($OTHER, $data);
    is($unit, StreamReference::sei($OTHER, $data), "$what: the unit of the contract");
    unlike($unit, qr/\0\0[\0\1\2]/, 'with no start code in it, and no three noughts');
    is_deeply([ Video::Frames::_sei_find(pack('N', length $unit) . $unit) ], [ $OTHER, $data ], 'and the data comes back as it was given, behind the id it was given');
}

# Room: the most a unit takes is what is asked for, and less is refused.
{
    my $worst = "\0" x 65_536;
    my ($code, $unit) = Video::Frames::_sei('', $worst);
    is($code, 0, 'the worst data there is, 65,536 noughts, fits the room that is asked for it');
    cmp_ok(length $unit, '<=', (65_536 + 280) / 2 * 3, 'which is half as much again as the data and 280 bytes');
    ($code, $unit) = Video::Frames::_sei('', 'x' x 100, 50);
    is($code, 2, 'a unit that does not fit its room is refused');
    like((eval { Video::Frames::_sei('short', 'x'); 1 } ? '' : $@), qr/\A_sei: an id is 16 bytes, or none/, 'the door says what an id is');
}

# A file where every third frame has data.
{
    my @frames = map { $some[ $_ % 4 ] } 0 .. 11;
    my @data = map { $_ % 3 == 0 ? "data of frame $_: \0\0\1 " . ('d' x ($_ * 20)) : '' } 0 .. 11;
    my @plain = Video::Frames::_file(path('plain.mp4'), \@frames, %size);
    my @r = Video::Frames::_file_data(path('data.mp4'), \@frames, \@data, %size, frame_data => 300);
    is($r[0], 0, 'a file where every third frame has data is written');
    my ($f, $p) = map { Mp4Reference::read_file(path($_)) } 'data.mp4', 'plain.mp4';
    my ($wrong_length, $wrong_slice, $wrong_unit) = (0, 0, 0);
    for my $n (0 .. 11) {
        my $unit = length $data[$n] ? StreamReference::sei($OWN, $data[$n]) : '';
        my $before = length $unit ? pack('N', length $unit) . $unit : '';
        $wrong_length++ if $f->{sizes}[$n] != length($before) + $p->{sizes}[$n];
        $wrong_unit++ if substr($f->{frames}[$n], 0, length $before) ne $before;
        $wrong_slice++ if substr($f->{frames}[$n], length $before) ne $p->{frames}[$n];
    }
    is($wrong_length, 0, 'the length of each frame in stsz is that of its unit of data and its slice together');
    is($wrong_unit, 0, 'a frame with data begins with the unit of the contract, behind its length');
    is($wrong_slice, 0, 'and every slice is the bytes it is in the file with no data, the frames with none being as they were');
    is_deeply([ @$f{qw(count top)} ], [ 12, [qw(ftyp moov mdat)] ], 'the count and the boxes at the top are as they were');
    is($f->{frames_end}, $f->{length}, 'and the last frame ends where the file does');
    is_deeply([ map { [ Video::Frames::_decode(path('data.mp4'), $_) ] } 0 .. 11 ], [ map { [ Video::Frames::_decode(path('plain.mp4'), $_) ] } 0 .. 11 ],
              'every frame decodes to the planes it decodes to with no data');
    my $wrong = 0;
    for my $n (0 .. 11) {
        my @got = Video::Frames::_data(path('data.mp4'), $n);
        $wrong++ unless length $data[$n] ? "@got" eq "0 0 $OWN $data[$n]" : "@got" eq '0 0';
    }
    is($wrong, 0, 'every frame\'s data is read back behind this module\'s id, and a frame with none gives none');
    is_deeply([ Video::Frames::_data(path('data.mp4'), 0, 1) ], [ 0, 0 ], 'asked for a second unit of a frame that has one, a reader gives none and answers well');
    is_deeply([ Video::Frames::_data(path('data.mp4'), 12) ], [ 1, 0 ], 'a frame past the last is the mistake of the one who asked');
    Video::Frames::_file_data(path('other.mp4'), \@frames, \@data, %size, frame_data => 300, data_id => $OTHER);
    is_deeply([ Video::Frames::_data(path('other.mp4'), 3) ], [ 0, 0, $OTHER, $data[3] ], 'a file begun with an id of the caller\'s has its data behind that id');
    Video::Frames::_file_data(path('none.mp4'), \@frames, [ ('') x 12 ], %size, frame_data => 300);
    is(Mp4Reference::slurp(path('none.mp4')), Mp4Reference::slurp(path('plain.mp4')), 'a file begun for data and given none is the bytes of the file begun for none');
    unlink path($_) for @{ held() };
}

# The level counts a frame's data.
{
    my @frames = (TestFrames::frame('flat-grey', 16, 16)) x 30;
    my @small = Video::Frames::_file(path('a.mp4'), \@frames, width => 16, height => 16);
    my @large = Video::Frames::_file_data(path('b.mp4'), \@frames, [ ('x' x 65_536) x 30 ], width => 16, height => 16, frame_data => 65_536);
    is($small[4], 10, 'thirty small frames of 16 by 16 are level 1');
    cmp_ok($large[4], '>', 10, "and with 65,536 bytes of data on each they are level $large[4], since a second of them is more bits than level 1 holds");
    is(Mp4Reference::read_file(path('b.mp4'))->{level}, $large[4], 'which is the level the file says');
    is_deeply([ Video::Frames::_data(path('b.mp4'), 29) ], [ 0, 0, $OWN, 'x' x 65_536 ], 'and the longest data there may be is read back');
    unlink path($_) for @{ held() };
}

# What is refused.
{
    my @r = Video::Frames::_file_data(path('no.mp4'), [ @some[ 0, 1 ] ], [ '', 'x' ], %size);
    is($r[0], 1, 'data offered to a file begun for none is the mistake of the one who offered it');
    is_deeply(held(), [], 'and the file is not made');
    @r = Video::Frames::_file_data(path('no.mp4'), [ @some[ 0, 1 ] ], [ 'x' x 8, 'x' x 9 ], %size, frame_data => 8);
    is($r[0], 1, 'so is data one byte longer than the file was begun for');
    is_deeply(held(), [], 'and the file is not made');
    @r = Video::Frames::_file_data(path('ok.mp4'), [ @some[ 0, 1 ] ], [ 'x' x 8, 'x' x 7 ], %size, frame_data => 8);
    is($r[0], 0, 'data of exactly that length is taken');
    like((eval { Video::Frames::_file_data(path('no.mp4'), [ @some[ 0, 1 ] ], ['x'], %size); 1 } ? '' : $@), qr/\A_file_data: data for each frame/, 'the door says what it needs');
    unlink path($_) for @{ held() };
}

# Memory: the room of the unit is asked for when the file is begun.
{
    my %asked;
    for my $room (0, 100, 5000) {
        Video::Frames::_allocator_hook(-1);
        my @r = Video::Frames::_file_data(path('m.mp4'), \@some, [ ('x' x ($room > 99 ? 99 : 0)) x 4 ], %size, frame_data => $room);
        $asked{$room} = [ Video::Frames::_allocator_bytes(), Video::Frames::_allocator_calls(), Video::Frames::_allocator_live() ];
        Video::Frames::_allocator_restore();
    }
    is($asked{100}[0] - $asked{0}[0], (100 + 280) / 2 * 3, 'room for 100 bytes of data a frame costs 570 bytes');
    is($asked{5000}[0] - $asked{0}[0], (5000 + 280) / 2 * 3, 'and for 5,000 it costs 7,920');
    is_deeply([ $asked{100}[1] - $asked{0}[1], $asked{5000}[1] - $asked{0}[1], $asked{5000}[2] ], [ 1, 1, 0 ], 'in one asking, when the file is begun, with nothing left held');
    Video::Frames::_allocator_hook(-1);
    Video::Frames::_file_data(path('m.mp4'), \@some, [ ('x') x 4 ], %size, frame_data => 100);
    my $askings = Video::Frames::_allocator_calls();
    my ($wrong, $live, $files) = (0, 0, 0);
    for my $n (0 .. $askings - 1) {
        unlink path('m.mp4');
        Video::Frames::_allocator_hook($n);
        my @r = Video::Frames::_file_data(path('m.mp4'), \@some, [ ('x') x 4 ], %size, frame_data => 100);
        $wrong++ if $r[0] != 2;
        $live++ if Video::Frames::_allocator_live();
        $files++ if @{ held() };
    }
    Video::Frames::_allocator_restore();
    is_deeply([ $wrong, $live, $files ], [ 0, 0, 0 ], "memory that runs out at each of the $askings askings is an answer, with nothing held and no file left");
    unlink path($_) for @{ held() };
}

# A disk that fails while a file with data is written, and while its data
# is read.
{
    my @data = ('first', '', 'third', '');
    Video::Frames::_filing_hook(-1);
    my @r = Video::Frames::_file_data(path('d.mp4'), \@some, \@data, %size, frame_data => 16);
    my $calls = Video::Frames::_filing_restore();
    unlink path('d.mp4');
    my ($wrong, $left) = (0, 0);
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::ENOSPC);
        @r = Video::Frames::_file_data(path('d.mp4'), \@some, \@data, %size, frame_data => 16);
        Video::Frames::_filing_restore();
        $wrong++ if $r[0] != 5 || $r[1] != Errno::ENOSPC;
        $left++ if @{ held() };
    }
    is_deeply([ $wrong, $left ], [ 0, 0 ], "a disk that fails at each of the $calls calls of writing: the file could not be written, and the directory holds what it held");
    Video::Frames::_file_data(path('d.mp4'), \@some, \@data, %size, frame_data => 16);
    Video::Frames::_filing_hook(-1);
    Video::Frames::_data(path('d.mp4'), 2);
    $calls = Video::Frames::_filing_restore();
    $wrong = 0;
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::EIO);
        @r = Video::Frames::_data(path('d.mp4'), 2);
        Video::Frames::_filing_restore();
        $wrong++ unless @r == 2 && $r[0] == 4 && $r[1] == Errno::EIO;
    }
    is($wrong, 0, "and with each of the $calls calls of reading failing in turn, the data could not be read, for the system's reason");
    Video::Frames::_allocator_hook(-1);
    Video::Frames::_data(path('d.mp4'), 2);
    my $askings = Video::Frames::_allocator_calls();
    my ($unsaid, $live) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        @r = Video::Frames::_data(path('d.mp4'), 2);
        $unsaid++ unless @r == 2 && $r[0] == 2;
        $live++ if Video::Frames::_allocator_live();
    }
    Video::Frames::_allocator_restore();
    is_deeply([ $unsaid, $live ], [ 0, 0 ], "memory that runs out at each of the $askings askings of reading a frame's data is an answer, with nothing left held");
}

# Units as other writers leave them, and units that lie.
{
    my $unit = sub { my ($bytes) = @_; pack('N', length $bytes) . $bytes };
    my $message = sub { my ($type, $payload) = @_; my $size = length $payload; ("\xFF" x int($type / 255)) . chr($type % 255) . ("\xFF" x int($size / 255)) . chr($size % 255) . $payload };
    my $sei = sub { "\x06" . StreamReference::guarded(join('', @_) . "\x80") };
    my $slice = $unit->("\x65\x88\x80");
    my $data = $message->(5, $OTHER . 'the data');
    is_deeply([ Video::Frames::_sei_find($unit->($sei->($message->(1, 'timing'), $data)) . $slice) ], [ $OTHER, 'the data' ], 'user data after another message in its unit is found');
    is_deeply([ Video::Frames::_sei_find($unit->($sei->($message->(300, 'a message of a kind coded in two bytes'), $data)) . $slice) ], [ $OTHER, 'the data' ], 'and after one whose kind is coded in two bytes');
    is_deeply([ Video::Frames::_sei_find($unit->("\x09\xF0") . $unit->($sei->($message->(6, 'recovery'))) . $unit->($sei->($data)) . $slice) ], [ $OTHER, 'the data' ],
              'and in a second unit of kind 6, after a unit of another kind');
    my $two = $unit->($sei->($message->(5, $OWN . 'first'), $message->(5, $OTHER . 'second'))) . $slice;
    is_deeply([ Video::Frames::_sei_find($two, 0) ], [ $OWN, 'first' ], 'of two in one unit, the first');
    is_deeply([ Video::Frames::_sei_find($two, 1) ], [ $OTHER, 'second' ], 'and the second');
    is_deeply([ Video::Frames::_sei_find($two, 2) ], [], 'and no third');
    is_deeply([ Video::Frames::_sei_find($unit->($sei->($message->(5, $OWN))) . $slice) ], [ $OWN, '' ], 'user data of an id and nothing more is data of no bytes');
    is_deeply([ Video::Frames::_sei_find($unit->($sei->($message->(5, 'fifteen bytes..'))) . $slice) ], [], 'user data too short for an id is not given');
    is_deeply([ Video::Frames::_sei_find($slice) ], [], 'a frame with no unit of data has none');
    is_deeply([ Video::Frames::_sei_find('') ], [], 'nor has no frame at all');
    is_deeply([ Video::Frames::_sei_find(substr($unit->($sei->($data)), 2), 0, 2) ], [ $OTHER, 'the data' ], 'a unit behind a length of two bytes');
    is_deeply([ Video::Frames::_sei_find($unit->($sei->($data)), 0, 5) ], [], 'a length of five bytes is no length');
    is_deeply([ Video::Frames::_sei_find($unit->($sei->($data)), 0, 0) ], [], 'nor is one of none');
    # Lies.
    is_deeply([ Video::Frames::_sei_find($unit->("\x06\x05\x40" . $OTHER . "short\x80") . $unit->($sei->($data)) . $slice) ], [], 'a size that passes its unit is not given, and the units after it are not looked for');
    is_deeply([ Video::Frames::_sei_find($unit->("\x06") . $unit->($sei->($data)) . $slice) ], [ $OTHER, 'the data' ], 'a unit of kind 6 of one byte is passed over');
    is_deeply([ Video::Frames::_sei_find($unit->("\x06" . ("\xFF" x 300)) . $slice) ], [], 'a message whose kind is 300 bytes of 255 and nothing more is not given');
    is_deeply([ Video::Frames::_sei_find($unit->("\x06\x05" . ("\xFF" x 30)) . $slice) ], [], 'nor one whose size runs to the end of its unit');
    is_deeply([ Video::Frames::_sei_find(pack('N', 500) . 'a unit longer than its frame') ], [], 'a unit longer than the frame it is in ends the looking');
    is_deeply([ Video::Frames::_sei_find(pack('N', 0) . $unit->($sei->($data))) ], [ $OTHER, 'the data' ], 'and a unit of no bytes is passed over');
}

# A file of another encoder's.
{
    my $outside = File::Spec->catfile($here, 'data', 'outside', 'apple-64x48.mp4');
    my @found = grep { @$_ > 2 } map { [ Video::Frames::_data($outside, $_) ] } 0 .. 14;
    is(scalar(grep { $_->[0] } map { [ Video::Frames::_data($outside, $_) ] } 0 .. 14), 0, "every frame of a file of Apple's encoder is asked for its data with no complaint");
    note(scalar(@found) . ' of its 15 frames have user data');
    is_deeply([ Video::Frames::_data($outside, 0, 99) ], [ 0, 0 ], 'and past the last unit of a frame there is none');
}

done_testing;
