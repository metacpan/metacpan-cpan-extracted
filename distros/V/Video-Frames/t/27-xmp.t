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
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl frames.pl meta-reference.pl mp4-build.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub made { my ($bytes) = @_; return Mp4Build::written(path('made.mp4'), $bytes) }

my $XMP = 6;
my $ID = 'be7acfcb97a942e89c71999491e3afac';
my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
my %size = (width => 32, height => 16);

# The packets of a file, which is one or none.
sub xmp_read {
    my ($from) = @_;
    my ($code, $why, @items) = Video::Frames::_meta_items($from);
    return ($code, [ map { $_->{bytes} } grep { $_->{kind} == $XMP } @items ]);
}

Video::Frames::_file(path('plain.mp4'), \@some, %size);
my $plain = Mp4Reference::read_file(path('plain.mp4'));
is_deeply([ xmp_read(path('plain.mp4')) ], [ 0, [] ], 'a file given no packet has none');

my $packet = qq{<?xpacket begin="\xEF\xBB\xBF" id="W5M0MpCehiHzreSzNTczkc9d"?>\n<x:xmpmeta xmlns:x="adobe:ns:meta/">\n<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\n}
           . qq{<rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title><rdf:Alt><rdf:li xml:lang="x-default">Tulip</rdf:li></rdf:Alt></dc:title></rdf:Description>\n}
           . qq{</rdf:RDF>\n</x:xmpmeta>\n} . (' ' x 2000) . qq{\n<?xpacket end="w"?>};

# A packet of one byte, of a few thousand and of a million.
TestFrames::seeded(7);
for my $case ([ 'one byte', 'x' ], [ 'a packet with the padding an editor leaves', $packet ], [ 'a million bytes that are no XML and no UTF-8', join '', map { chr(TestFrames::drawn() % 256) } 1 .. 1_000_000 ]) {
    my ($what, $bytes) = @$case;
    my @r = Video::Frames::_file_with(path('x.mp4'), \@some, [ MetaReference::xmp($bytes) ], %size);
    is($r[0], 0, "$what is written");
    my $m = Mp4Reference::meta(path('x.mp4'));
    is_deeply($m->{top}, [qw(ftyp moov uuid mdat)], 'in a box of its own between moov and the frames');
    is_deeply($m->{moov}, [qw(mvhd trak)], 'with nothing added to moov');
    ok(@{ $m->{uuid} } == 1 && $m->{uuid}[0][0] eq $ID && $m->{uuid}[0][1] eq $bytes, 'behind the 16 bytes that say it is XMP, as it was given');
    my $f = Mp4Reference::read_file(path('x.mp4'));
    cmp_ok($f->{moov_ends}, '<=', $m->{uuid}[0][2], 'moov ends before it');
    is_deeply($f->{stco}, [ 1, $f->{mdat_at} + 8 ], 'the one chunk begins after the head of mdat, which lies after it');
    is_deeply($f->{frames}, $plain->{frames}, 'and every frame is where the index says, and is as it was');
    is(-s path('x.mp4'), $plain->{length} + 24 + length $bytes, 'the file is longer by the packet and 24 bytes');
    my ($code, $read) = xmp_read(path('x.mp4'));
    ok($code == 0 && @$read == 1 && $read->[0] eq $bytes, 'and the packet is read back as it was given');
}

# With everything else.
{
    my @all = (MetaReference::xmp($packet), MetaReference::text(title => 'Tulip'), MetaReference::key('org.example.seed', 'tulip'), MetaReference::head(language => 'eng'));
    Video::Frames::_file_with(path('all.mp4'), \@some, \@all, %size);
    my $m = Mp4Reference::meta(path('all.mp4'));
    is_deeply([ $m->{top}, $m->{moov} ], [ [qw(ftyp moov uuid mdat)], [qw(mvhd trak meta udta)] ], 'with a tag and a key beside it, the packet still lies after the whole of moov');
    my ($code, $why, @items) = Video::Frames::_meta_items(path('all.mp4'));
    is_deeply([ map { $_->{kind} } @items ], [ 1, 4, 5, 6 ], 'and all four are read back, in the order of the contract');
    is_deeply(Mp4Reference::read_file(path('all.mp4'))->{frames}, $plain->{frames}, 'with the frames as they were');
}

# Files made by hand.
{
    my $uuid = sub { my ($id, $bytes) = @_; Mp4Build::box('uuid', pack('H*', $id), $bytes) };
    my $read = sub { my (%f) = @_; (xmp_read(made(Mp4Build::file(%f))))[1] };
    is_deeply($read->(after => $uuid->($ID, 'after the frames')), ['after the frames'], 'a packet in a box after the frames is read');
    is_deeply($read->(moov_last => 1, after => $uuid->($ID, 'after moov')), ['after moov'], 'and one after a moov that is itself after the frames');
    is_deeply($read->(moov => [ Mp4Build::box('udta', Mp4Build::box('XMP_', 'in udta')) ]), ['in udta'], 'and one in udta, as a .mov has it');
    is_deeply($read->(moov => [ Mp4Build::box('udta', Mp4Build::box('XMP_', 'in udta')) ], after => $uuid->($ID, 'at the top')), ['at the top'], 'where a file has both, the one at the top is given');
    is_deeply($read->(after => $uuid->($ID, 'first') . $uuid->($ID, 'second')), ['first'], 'and of two at the top, the first');
    is_deeply($read->(after => $uuid->('00112233445566778899aabbccddeeff', 'another kind')), [], 'a uuid box of another kind is not XMP');
    is_deeply($read->(after => Mp4Build::box('uuid', 'too short') . $uuid->($ID, '')), [], 'a uuid box shorter than its 16 bytes is passed over, and so is XMP of no bytes');
    is_deeply($read->(moov => [ Mp4Build::box('udta', Mp4Build::box('XMP_', '')) ]), [], 'and so is an empty one in udta');
    is_deeply($read->(moov => [ Mp4Build::box('udta', Mp4Build::box('free', 'x')) ]), [], 'a udta with no packet has none');
    is_deeply($read->(after => Mp4Build::wide('uuid', pack('H*', $ID), 'a long box')), ['a long box'], 'a packet in a box whose length is 64 bits');
}

# Each call of reading failed in turn, and memory at each asking.
{
    my $file = made(Mp4Build::file(after => Mp4Build::box('uuid', pack('H*', $ID), 'a packet')));
    Video::Frames::_filing_hook(-1);
    xmp_read($file);
    my $calls = Video::Frames::_filing_restore();
    my $wrong = 0;
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::EIO);
        my ($code, $why, @items) = Video::Frames::_meta_items($file);
        Video::Frames::_filing_restore();
        $wrong++ unless $code == 4 && $why == Errno::EIO && !@items;
    }
    cmp_ok($calls, '>=', 9, "a file with a packet at its top is read in $calls system calls");
    is($wrong, 0, 'with each failing in turn the file could not be read, for the system\'s reason');
    Video::Frames::_allocator_hook(-1);
    xmp_read($file);
    my $askings = Video::Frames::_allocator_calls();
    my ($unsaid, $live) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        my ($code, $why, @items) = Video::Frames::_meta_items($file);
        $unsaid++ unless $code == 2 && !@items;
        $live++ if Video::Frames::_allocator_live();
    }
    Video::Frames::_allocator_restore();
    is($askings, 4, 'and in four askings for memory: the handle, the packet, moov and the items');
    is($unsaid, 0, 'with each failing in turn there is no memory, and that is the answer');
    is($live, 0, 'and nothing is left held');
}

done_testing;
