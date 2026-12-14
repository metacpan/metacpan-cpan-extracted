#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Errno ();
use Encode ();
use Math::BigInt ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl frames.pl meta-reference.pl mp4-build.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub made { my ($bytes) = @_; return Mp4Build::written(path('made.mp4'), $bytes) }

my $CHAPTER = 7;
my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
my %size = (width => 32, height => 16);
sub frames { my ($count) = @_; [ map { $some[ $_ % 4 ] } 0 .. $count - 1 ] }

# The chapters of a file: each its place, as a number over a number, and
# its title.
sub chapters_read {
    my ($from) = @_;
    my ($code, $why, @items) = Video::Frames::_meta_items($from);
    return ($code, [ map { [ @$_{qw(number second bytes type)} ] } grep { $_->{kind} == $CHAPTER } @items ]);
}

Video::Frames::_file(path('plain.mp4'), frames(60), %size);
my $plain = Mp4Reference::read_file(path('plain.mp4'));
is_deeply([ chapters_read(path('plain.mp4')) ], [ 0, [] ], 'a file given no chapters has none');

# One chapter, three, and 255, in both forms.
for my $case ([ 60, [ 0 ] ], [ 60, [ 45, 0, 20 ] ], [ 300, [ 0 .. 254 ] ]) {
    my ($count, $at) = @$case;
    my @chapters = map { MetaReference::chapter($_, "Chapter at $_, caf\xC3\xA9") } @$at;
    my @r = Video::Frames::_file_with(path('c.mp4'), frames($count), \@chapters, %size);
    my $many = scalar(@chapters) . (@chapters == 1 ? ' chapter' : ' chapters');
    is($r[0], 0, "a file with $many is written");
    my $c = Mp4Reference::chapters(path('c.mp4'));
    my ($list, $titles, $lasts) = MetaReference::chapters_of($count, 30, 1, @chapters);
    is_deeply($c->{top}, [qw(ftyp moov mdat mdat)], 'four boxes at the top: an mdat of titles lies before the mdat of frames');
    is_deeply($c->{moov}, [qw(mvhd trak trak udta)], 'moov holds a second track, and udta');
    is_deeply($c->{udta}, ['chpl'], 'udta holds the list of chapters and nothing else');
    is_deeply([ @{ $c->{chpl} }{qw(version_flags reserved count left)} ], [ 0x01000000, 0, scalar @chapters, 0 ], 'chpl: a byte of 1, noughts, and the count in one byte');
    is_deeply($c->{chpl}{list}, $list, 'each chapter of the list has its start in units of 100 nanoseconds, and its title');
    is_deeply($c->{video}, [qw(tkhd tref mdia)], 'the video track has a tref after its tkhd');
    is_deeply([ $c->{tref}, $c->{next_track} ], [ [ 'chap', 2 ], 3 ], 'which names track 2 as the track of its chapters, and mvhd says the next track is 3');
    my $t = $c->{track};
    is_deeply([ @$t{qw(flags id duration width height)} ], [ 2, 2, $count, 0, 0 ], 'track 2 is in the movie and not enabled, as long as the video, with no width and no height');
    is_deeply([ @$t{qw(timescale media_duration language handler handler_name)} ], [ 30, $count, 0x55C4, 'text', "\0" ], 'its mdhd has the video\'s timescale and duration, and its hdlr is text');
    is_deeply([ $t->{minf}, [ map { $_->[0] } @{ $t->{gmhd} } ], $t->{stbl} ], [ [qw(gmhd dinf stbl)], [qw(gmin text)], [qw(stsd stts stsc stsz stco)] ], 'minf holds gmhd, dinf and stbl, each with its boxes');
    is_deeply([ @$t{qw(stsd_count entry)}, length $t->{entry_bytes} ], [ 1, 'text', 51 ], 'stsd has the one text entry');
    is_deeply($t->{stts}, [ scalar(@chapters), map { (1, $_) } @$lasts ], 'stts has an entry a chapter, each lasting to the next, and the last to the end');
    is(eval { my $sum = 0; $sum += $_ for @$lasts; $sum }, $count, 'and together they last as long as the video');
    is_deeply($t->{stsc}, [ 1, 1, scalar(@chapters), 1 ], 'stsc puts every title in the one chunk');
    is_deeply([ $t->{one_size}, $t->{count}, $t->{sizes} ], [ 0, scalar(@chapters), [ map { 2 + length($_) + 12 } @$titles ] ], 'stsz has a length for each');
    is_deeply($t->{stco}, [ 1, $c->{text_mdat}[0] + 8 ], 'stco names the first byte after the head of the mdat of titles');
    is_deeply($t->{titles}, [ map { [ $_, pack 'N a4 N', 12, 'encd', 0x100 ] } @$titles ], 'each sample is its title behind its length, and the box that says UTF-8');
    is($t->{text_ends}, $c->{text_mdat}[0] + $c->{text_mdat}[1], 'and the last of them ends where their mdat does');
    my $f = Mp4Reference::read_file(path('c.mp4'));
    is_deeply($f->{stco}, [ 1, $f->{mdat_at} + 8 ], 'the frames begin after the head of their own mdat');
    is($f->{frames_end}, $f->{length}, 'and end where the file does');
    my ($code, $read) = chapters_read(path('c.mp4'));
    is_deeply([ $code, $read ], [ 0, [ map { [ $_, 30, "Chapter at $_, caf\xC3\xA9", 1 ] } sort { $a <=> $b } @$at ] ], 'and the chapters read back are the chapters given, in the order of their frames');
    is(Video::Frames::_added(\@chapters, %size, frames => $count), $f->{length} - (-s path('plain.mp4')) - ($count - 60) * 4 - ($f->{frames_end} - $f->{places}[0]) + ($plain->{frames_end} - $plain->{places}[0]),
       'the file is longer by what the list was said to add');
}

# With chapters and nothing else, the frames are as they were.
{
    Video::Frames::_file_with(path('c.mp4'), frames(60), [ MetaReference::chapter(0, 'a'), MetaReference::chapter(30, 'b') ], %size);
    is_deeply(Mp4Reference::read_file(path('c.mp4'))->{frames}, $plain->{frames}, 'a file with chapters has the frames of the file without, where its index says');
    is_deeply([ map { [ Video::Frames::_decode(path('c.mp4'), $_) ] } 0, 59 ], [ map { [ Video::Frames::_decode(path('plain.mp4'), $_) ] } 0, 59 ], 'and the reader of a video decodes them the same, passing the second track by');
    is(Video::Frames::reader(path('c.mp4'))->info->{frames}, 60, 'its count is the count of frames, and not of titles');
}

# With everything else.
{
    my @all = (MetaReference::chapter(0, 'a'), MetaReference::chapter(30, 'b'), MetaReference::xmp('<x/>'), MetaReference::text(title => 'Tulip'),
               MetaReference::key('org.example.seed', 'tulip'), MetaReference::head(made => 9_000_000_000), MetaReference::head(track_name => 'Tulips'));
    my @r = Video::Frames::_file_with(path('all.mp4'), frames(60), \@all, %size);
    my $c = Mp4Reference::chapters(path('all.mp4'));
    is_deeply([ $r[0], $c->{top}, $c->{moov}, $c->{udta} ], [ 0, [qw(ftyp moov uuid mdat mdat)], [qw(mvhd trak trak meta udta)], [qw(meta chpl)] ],
              'with everything given: the packet and then the titles lie between moov and the frames, and udta holds the tags and then the list');
    is_deeply([ @{ $c->{track} }{qw(made changed id duration timescale)} ], [ 9_000_000_000, 0, 2, 60, 30 ], 'the track of chapters has the time of the video\'s, at version 1');
    is_deeply($c->{track}{titles}, [ [ 'a', pack 'N a4 N', 12, 'encd', 0x100 ], [ 'b', pack 'N a4 N', 12, 'encd', 0x100 ] ], 'and its titles where its index says');
    my ($code, $why, @items) = Video::Frames::_meta_items(path('all.mp4'));
    is_deeply([ map { $_->{kind} } @items ], [ 1, 4, 5, 5, 6, 7, 7 ], 'and everything is read back, in the order of the contract');
    is_deeply(Mp4Reference::read_file(path('all.mp4'))->{frames}, $plain->{frames}, 'with the frames as they were');
}

# Each rate: a start is the Perl reference's, made with numbers of any size.
for my $rate ([ 30, 1 ], [ 25, 1 ], [ 24000, 1001 ], [ 1, 2 ], [ 0x7FFFFFFF, 1 ], [ 3, 7 ]) {
    my ($upper, $lower) = @$rate;
    my @chapters = map { MetaReference::chapter($_, "c$_") } 0, 1, 7, 33, 59;
    Video::Frames::_file_with(path('r.mp4'), frames(60), \@chapters, %size, rate => $rate);
    my $c = Mp4Reference::chapters(path('r.mp4'));
    my ($list, $titles, $lasts) = MetaReference::chapters_of(60, $upper, $lower, @chapters);
    is_deeply($c->{chpl}{list}, $list, "at $upper over $lower: each start of the list is the frame's time in units of 100 nanoseconds, rounded down");
    is_deeply([ $c->{track}{timescale}, $c->{track}{stts} ], [ $upper, [ 5, map { (1, $_) } @$lasts ] ], 'and the track counts in the ticks of the rate');
    is_deeply((chapters_read(path('r.mp4')))[1], [ map { [ $_ * $lower, $upper, "c$_", 1 ] } 0, 1, 7, 33, 59 ], 'the chapters read back are at their frames');
}

# A start is made with no product past 64 bits.
{
    my $ten = Math::BigInt->new(10_000_000);
    my $wrong = 0;
    my @cases = ([ 0xFFFFFFFF, 1 ], [ 0xFFFFFFFF, 0xFFFFFFFF ], [ '18446744073709551615', 0xFFFFFFFF ], [ '18446744073709551615', 1 ], [ '1844674407370', 1 ], [ '1844674407371', 1 ],
                 [ '9223372036854775808', 3 ], [ 0, 7 ], [ 1, 0xFFFFFFFF ]);
    for my $case (@cases) {
        my ($ticks, $scale) = @$case;
        my $want = Math::BigInt->new($ticks)->bmul($ten)->bdiv($scale);
        $want = Math::BigInt->new('18446744073709551615') if Math::BigInt->new($ticks)->bdiv($scale) > Math::BigInt->new('18446744073709551615')->bsub($ten)->bdiv($ten);
        my $chpl = Video::Frames::_chpl([ MetaReference::chapter(0, 't') ], [ Math::BigInt->new($ticks)->numify ], $scale);
        my ($high, $low) = unpack 'x17 N N', $chpl;
        # A number of 64 bits is given to the door as the nearest double.
        my $given = Math::BigInt->new(sprintf '%.0f', Math::BigInt->new($ticks)->numify);
        $want = $given->copy->bmul($ten)->bdiv($scale);
        $want = Math::BigInt->new('18446744073709551615') if $given->copy->bdiv($scale) > Math::BigInt->new('18446744073709551615')->bsub($ten)->bdiv($ten);
        $wrong++ unless Math::BigInt->new($high)->bmul(2**32)->badd($low) == $want;
    }
    is($wrong, 0, scalar(@cases) . ' starts of up to 64 bits, over timescales of up to 32, are each the whole number that long arithmetic gives, and the last that 64 bits hold where they are past it');
    like((eval { Video::Frames::_chpl([ MetaReference::chapter(0, 't') ], [], 30); 1 } ? '' : $@), qr/\A_chpl: a start for each chapter, and a timescale/, 'the door says what it needs');
    is(Video::Frames::_chpl([], [], 30), '', 'no chapters are no list');
}

# A title of 255 bytes outside ASCII, and one of none.
{
    my $long = "\xE2\x82\xAC" x 85;
    Video::Frames::_file_with(path('t.mp4'), frames(60), [ MetaReference::chapter(0, $long), MetaReference::chapter(9, '') ], %size);
    my $c = Mp4Reference::chapters(path('t.mp4'));
    is_deeply([ map { $_->[0] } @{ $c->{track}{titles} } ], [ $long, '' ], 'a title of 255 bytes of text outside ASCII, and a title of none, are each a sample');
    is_deeply([ map { $_->[1] } @{ $c->{chpl}{list} } ], [ $long, '' ], 'and each in the list');
    is_deeply((chapters_read(path('t.mp4')))[1], [ [ 0, 30, $long, 1 ], [ 9, 30, '', 1 ] ], 'and both are read back');
}

# Files made by hand: a track alone, a list alone, and what other writers
# leave.
my $ftyp = Mp4Build::ftyp();
sub chaptered {
    my (%c) = @_;
    my @samples = @{ $c{samples} // [ map { pack('n', length $_) . $_ . ($c{after} // '') } @{ $c{titles} } ] };
    my @lasts = @{ $c{lasts} // [ (100) x @samples ] };
    my $at = length($ftyp) + 8;
    my @places = $c{chunks} ? @{ $c{chunks} } : ($at);
    my $stbl = Mp4Build::box('stbl', Mp4Build::box('stsd', pack('N N', 0, 1), Mp4Build::box('text', "\0" x 8)),
                             ($c{no_stts} ? '' : Mp4Build::box('stts', $c{stts} // (pack('N N', 0, scalar @lasts) . join '', map { pack 'N N', 1, $_ } @lasts))),
                             Mp4Build::box('stsc', pack('N N', 0, 1), pack('N N N', 1, $c{each} // scalar @samples, 1)),
                             Mp4Build::box('stsz', pack('N N N', 0, 0, scalar @samples), map { pack 'N', $c{sizes} ? $c{sizes}[$_] : length $samples[$_] } 0 .. $#samples),
                             ($c{wide} ? Mp4Build::box('co64', pack('N N', 0, scalar @places), map { Mp4Build::q64($_) } @places) : Mp4Build::box('stco', pack('N N', 0, scalar @places), map { pack 'N', $_ } @places)));
    my $text = Mp4Build::trak(id => $c{id} // 2, kind => $c{kind} // 'text', timescale => $c{timescale} // 600, wide => $c{wide_times}, ($c{no_minf} ? () : (minf => [$stbl])), %{ $c{text} // {} });
    my $video = Mp4Build::trak(id => 1, after_tkhd => ($c{tref} // Mp4Build::box('tref', Mp4Build::box('chap', pack 'N', $c{names} // 2))));
    return $ftyp . Mp4Build::box('mdat', @samples) . Mp4Build::box('moov', Mp4Build::mvhd(), ($c{text_first} ? ($text, $video) : ($video, $text)), @{ $c{moov} // [] });
}
sub chpl { my ($count, @list) = @_; Mp4Build::box('udta', Mp4Build::box('chpl', pack('N N C', 0x01000000, 0, $count), map { Mp4Build::q64($_->[0]) . pack('C', length $_->[1]) . $_->[1] } @list)) }
{
    my @titles = ('Opening', "Middle, caf\xC3\xA9", 'Return');
    my $want = [ [ 0, 600, 'Opening', 1 ], [ 100, 600, "Middle, caf\xC3\xA9", 1 ], [ 200, 600, 'Return', 1 ] ];
    my $read = sub { (chapters_read(made(chaptered(@_))))[1] };
    is_deeply($read->(titles => \@titles), $want, 'a track of chapters alone, with no list, is read');
    is_deeply($read->(titles => \@titles, after => pack('N a4 N', 12, 'encd', 0x100)), $want, 'with the box that says UTF-8 after each title');
    is_deeply($read->(titles => \@titles, wide => 1, wide_times => 1), $want, 'with a place of 64 bits, and boxes of times at version 1');
    is_deeply($read->(titles => \@titles, text_first => 1), $want, 'with the track of chapters before the track that names it');
    is_deeply($read->(titles => \@titles, kind => 'sbtl', id => 77, names => 77), $want, 'with another number and another kind of handler');
    is_deeply($read->(titles => \@titles, lasts => [ 50, 1, 7 ], timescale => 90000), [ [ 0, 90000, 'Opening', 1 ], [ 50, 90000, "Middle, caf\xC3\xA9", 1 ], [ 51, 90000, 'Return', 1 ] ],
              'each chapter begins where the lengths of those before it end, in the ticks of its own track');
    is_deeply($read->(titles => \@titles, stts => pack('N N N N', 0, 1, 3, 40)), [ [ 0, 600, 'Opening', 1 ], [ 40, 600, "Middle, caf\xC3\xA9", 1 ], [ 80, 600, 'Return', 1 ] ], 'one entry of times for all of them');
    is_deeply($read->(titles => \@titles, stts => pack('N N N N', 0, 1, 2, 40)), [ [ 0, 600, 'Opening', 1 ], [ 40, 600, "Middle, caf\xC3\xA9", 1 ], [ 80, 600, 'Return', 1 ] ], 'a table of times one sample short');
    is_deeply($read->(titles => \@titles, stts => pack('N N', 0, 9)), [ [ 0, 600, 'Opening', 1 ], [ 0, 600, "Middle, caf\xC3\xA9", 1 ], [ 0, 600, 'Return', 1 ] ], 'and one that lies about its entries, which gives every chapter the start');
    is_deeply($read->(samples => [ "\0\4\xFE\xFF\0A", "\0\6\xFF\xFE" . Encode::encode('UTF-16LE', "\x{20AC}!"), "\0\3caf\xE9", "\0\5cut\0!", 'x', '' . "\0\x09short" ]),
              [ [ 0, 600, 'A', 1 ], [ 100, 600, "\xE2\x82\xAC!", 1 ], [ 200, 600, "caf", 1 ], [ 300, 600, 'cut', 1 ], [ 400, 600, '', 1 ], [ 500, 600, 'short', 1 ] ],
              'titles in UTF-16 of both orders, one cut at a nought, a sample of one byte, and a title that says it is longer than its sample');
    is_deeply($read->(samples => [ "\0\4caf\xE9" ]), [ [ 0, 600, "caf\xE9", 0 ] ], 'a title that is not UTF-8 is its bytes');
    is_deeply((chapters_read(made(Mp4Build::file(moov => [ chpl(2, [ 0, 'Opening' ], [ 15_000_000, "Middle, caf\xC3\xA9" ]) ]))))[1],
              [ [ 0, 10_000_000, 'Opening', 1 ], [ 15_000_000, 10_000_000, "Middle, caf\xC3\xA9", 1 ] ], 'a list alone, with no track, is read: its starts are over ten million');
    is_deeply((chapters_read(made(Mp4Build::file(moov => [ Mp4Build::box('udta', Mp4Build::box('chpl', pack('N C', 0, 1), Mp4Build::q64(70) . pack('C', 3) . 'old')) ]))))[1],
              [ [ 70, 10_000_000, 'old', 1 ] ], 'and so is a list of the older version, which has four bytes fewer before its count');
    is_deeply($read->(titles => \@titles, moov => [ chpl(1, [ 0, 'from the list' ]) ]), $want, 'where a file has both, the track is the one given');
}

# Lies.
{
    my @titles = ('Opening', 'Return');
    my $list = chpl(1, [ 0, 'from the list' ]);
    my $fallen = [ [ 0, 10_000_000, 'from the list', 1 ] ];
    my $read = sub { (chapters_read(made(chaptered(titles => \@titles, moov => [$list], @_))))[1] };
    is_deeply($read->(names => 9), $fallen, 'a tref that names no track: the list is given');
    is_deeply($read->(names => 1), $fallen, 'one that names the track it is in');
    is_deeply($read->(tref => Mp4Build::box('tref', Mp4Build::box('chap', 'ab'))), $fallen, 'one too short to name a track');
    is_deeply($read->(tref => Mp4Build::box('tref', Mp4Build::box('sync', pack 'N', 2))), $fallen, 'and a tref that names no track of chapters');
    is_deeply($read->(chunks => [ 1_000_000 ]), $fallen, 'a sample that lies past the end of the file');
    is_deeply($read->(sizes => [ 9, 1_000_000 ]), $fallen, 'a sample longer than the file');
    is_deeply($read->(each => 1), $fallen, 'a chunk that holds fewer samples than there are');
    is_deeply($read->(timescale => 0), $fallen, 'a track that counts in no ticks');
    is_deeply($read->(no_minf => 1), $fallen, 'a track with no tables');
    is_deeply($read->(no_stts => 1), $fallen, 'a track with no table of times');
    is_deeply($read->(text => { tkhd => Mp4Build::box('tkhd', 'short') }), $fallen, 'a track whose tkhd is too short to say its number');
    is_deeply($read->(text => { tkhd => '' }), $fallen, 'a track with no tkhd');
    is_deeply($read->(text => { mdhd => Mp4Build::box('mdhd', 'short') }), $fallen, 'a track whose mdhd is too short to say its ticks');
    is_deeply($read->(text => { mdhd => '' }), $fallen, 'a track with no mdhd');
    is_deeply((chapters_read(made(chaptered(samples => [ map { "\0\1x" } 1 .. 4097 ], moov => [$list]))))[1], $fallen, 'and a track of more samples than chapters are read for');
    is_deeply((chapters_read(made(Mp4Build::file(moov => [ chpl(5, [ 0, 'one' ], [ 9, 'two' ]) ]))))[1], [ [ 0, 10_000_000, 'one', 1 ], [ 9, 10_000_000, 'two', 1 ] ], 'a list whose count passes its box gives the chapters it has');
    is_deeply((chapters_read(made(Mp4Build::file(moov => [ Mp4Build::box('udta', Mp4Build::box('chpl', pack('N N C', 0x01000000, 0, 2), Mp4Build::q64(0) . pack('C', 3) . 'one' . Mp4Build::q64(5) . pack('C', 200) . 'cut')) ]))))[1],
              [ [ 0, 10_000_000, 'one', 1 ] ], 'a title longer than what is left of its list ends it');
    is_deeply((chapters_read(made(Mp4Build::file(moov => [ Mp4Build::box('udta', Mp4Build::box('chpl', pack('N', 0x01000000))) ]))))[1], [], 'and a list too short for its count has none');
}

# Each call of reading failed in turn, and memory at each asking.
{
    my $file = made(chaptered(samples => [ "\0\4\xFE\xFF\0A", "\0\1b" ]));
    Video::Frames::_filing_hook(-1);
    chapters_read($file);
    my $calls = Video::Frames::_filing_restore();
    my $wrong = 0;
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::EIO);
        my ($code, $why, @items) = Video::Frames::_meta_items($file);
        Video::Frames::_filing_restore();
        $wrong++ unless $code == 4 && $why == Errno::EIO && !@items;
    }
    cmp_ok($calls, '>=', 8, "a file with a track of two chapters is read in $calls system calls");
    is($wrong, 0, 'with each failing in turn the file could not be read, for the system\'s reason');
    Video::Frames::_allocator_hook(-1);
    chapters_read($file);
    my $askings = Video::Frames::_allocator_calls();
    my ($unsaid, $live) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        my ($code, $why, @items) = Video::Frames::_meta_items($file);
        $unsaid++ unless $code == 2 && !@items;
        $live++ if Video::Frames::_allocator_live();
    }
    Video::Frames::_allocator_restore();
    is($askings, 7, 'and in seven askings for memory: the handle, moov, the places, the chapters, their titles, the items and one title that is turned');
    is($unsaid, 0, 'with each failing in turn there is no memory, and that is the answer');
    is($live, 0, 'and nothing is left held');
}

done_testing;
