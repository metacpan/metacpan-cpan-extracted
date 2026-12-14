#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Errno ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl frames.pl meta-reference.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub held { opendir my $d, $dir or die; return [ sort grep { !/^\.\.?$/ } readdir $d ] }

my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
my %size = (width => 32, height => 16);

# With no list a file is what it was, byte for byte.
for my $count (1, 2, 300) {
    my @frames = map { $some[ $_ % 4 ] } 0 .. $count - 1;
    my @plain = Video::Frames::_file(path('plain.mp4'), \@frames, %size);
    my @with  = Video::Frames::_file_with(path('with.mp4'), \@frames, [], %size);
    is_deeply(\@with, \@plain, "a file of $count frames begun with an empty list is written");
    is(Mp4Reference::slurp(path('with.mp4')), Mp4Reference::slurp(path('plain.mp4')), 'and is the bytes of the file begun with no list');
}
unlink path($_) for @{ held() };

# Every tag of both tables, own names, unknown codes and covers.
my @text = map { MetaReference::text($_->[0], "the $_->[0] of it, caf\xC3\xA9") } @MetaReference::TEXT;
my @all = (
    @text,
    MetaReference::number(season => 0xFFFFFFFF), MetaReference::number(episode => 7), MetaReference::number(tempo => 65535),
    MetaReference::number(compilation => 1), MetaReference::number(media_kind => 9),
    MetaReference::pair(track => 3, 12), MetaReference::pair(disc => 1, 65535),
    MetaReference::cover(MetaReference::png('one')), MetaReference::cover(MetaReference::jpeg('two')), MetaReference::cover(MetaReference::png('')),
    MetaReference::code("\xA9xyz", 1, '+51.5074-000.1278/'), MetaReference::code('abcd', 0, ''), MetaReference::code('rtng', 21, "\2"),
    MetaReference::own('com.apple.iTunes', 'SEED', 'tulip'), MetaReference::own('com.apple.iTunes', 'LOOK', ''), MetaReference::own('org.example', 'a', "\xE2\x82\xAC"),
);
{
    my @plain = Video::Frames::_file(path('plain.mp4'), \@some, %size);
    my @r = Video::Frames::_file_with(path('tags.mp4'), \@some, \@all, %size);
    is($r[0], 0, 'a file is written with every tag, covers, unknown codes and own names');
    my $m = Mp4Reference::meta(path('tags.mp4'));
    is_deeply($m->{top}, [qw(ftyp moov mdat)], 'three boxes at the top, as before');
    is_deeply($m->{moov}, [qw(mvhd trak udta)], 'udta is the last box of moov');
    is_deeply($m->{udta}, ['meta'], 'udta holds meta and nothing else');
    is($m->{meta_version_flags}, 0, 'meta begins with four bytes of nought');
    is_deeply($m->{meta}, [qw(hdlr ilst)], 'and holds hdlr and ilst');
    is($m->{hdlr}, pack('N N a4 a4 N N C', 0, 0, 'mdir', 'appl', 0, 0, 0), 'hdlr: mdir, appl, and noughts');
    is_deeply($m->{items}, [ MetaReference::ilst(@all) ], 'ilst holds every item as the contract gives it, in its order');
    is(scalar(grep { $_->{code} eq 'covr' } @{ $m->{items} }), 1, 'with the three covers in one box');
    my ($f, $p) = map { Mp4Reference::read_file(path($_)) } 'tags.mp4', 'plain.mp4';
    cmp_ok($f->{moov_ends}, '<=', $f->{places}[0], 'moov ends before the first frame begins');
    is($f->{frames_end}, $f->{length}, 'the last frame ends where the file does');
    is_deeply($f->{stco}, [ 1, $f->{mdat_at} + 8 ], 'the one chunk begins after the head of mdat');
    is_deeply($f->{frames}, $p->{frames}, 'and every frame is the bytes it is in the file with no tags');
    is($f->{level}, $r[4], 'the level in avcC is the level the file was ended with');
    is(ord(substr $f->{sps}, 3, 1), $r[4], 'and so is the level inside the sequence parameter set');
    is($f->{length} - $p->{length}, Video::Frames::_added(\@all, %size), 'the file is longer by what the list was said to add');
    is($r[2], $f->{length}, 'and is as long as it was said to be');
}

# The same list in two orders is the same file.
{
    Video::Frames::_file_with(path('back.mp4'), \@some, [ reverse @text ], %size);
    Video::Frames::_file_with(path('fore.mp4'), \@some, \@text, %size);
    is(Mp4Reference::slurp(path('back.mp4')), Mp4Reference::slurp(path('fore.mp4')), 'the same list given backwards is the same file');
    is_deeply([ map { $_->{code} } @{ Mp4Reference::meta(path('back.mp4'))->{items} } ], [ map { $_->[1] } @MetaReference::TEXT ], 'with its tags in the order of the table');
}

# One tag alone, and each kind alone.
for my $case ([ 'one tag', MetaReference::text(title => 'Tulip') ], [ 'one cover', MetaReference::cover(MetaReference::jpeg()) ],
              [ 'one unknown code', MetaReference::code('abcd', 1, 'x') ], [ 'one own name', MetaReference::own('s', 'n', 'v') ]) {
    my ($what, $item) = @$case;
    my @r = Video::Frames::_file_with(path('one.mp4'), \@some, [$item], %size);
    is_deeply([ $r[0], Mp4Reference::meta(path('one.mp4'))->{items} ], [ 0, [ MetaReference::ilst($item) ] ], "$what alone is written");
}
unlink path($_) for @{ held() };

# Memory: what a list costs is asked for when the file is begun, and is
# the list's pointers and its built length with the 28 bytes beside it.
{
    my %asked;
    for my $list ([ none => [] ], [ tags => \@all ]) {
        Video::Frames::_allocator_hook(-1);
        my @r = Video::Frames::_file_with(path('m.mp4'), \@some, $list->[1], %size, plain => 1);
        $asked{ $list->[0] } = [ Video::Frames::_allocator_bytes(), Video::Frames::_allocator_calls(), Video::Frames::_allocator_live() ];
        Video::Frames::_allocator_restore();
        is($r[0], 0, "a file with $list->[0]");
    }
    is($asked{tags}[0] - $asked{none}[0], @all * $Config{ptrsize} + 28 + Video::Frames::_added(\@all, %size),
       'a list costs its pointers and its built length, with the 28 bytes that lie beside it');
    is($asked{tags}[1] - $asked{none}[1], 2, 'in two askings');
    is($asked{tags}[2], 0, 'and nothing is left held');
}

# A list that is not held, and one that would take a file past its bound.
{
    my @r = Video::Frames::_file_with(path('bad.mp4'), \@some, [ MetaReference::text(colour => 'red') ], %size);
    is($r[0], 1, 'a list that is not held is the mistake of the one who gave it');
    my $picture = MetaReference::png('x' x (4_194_304 - 8));
    my @covers = map { MetaReference::cover($picture) } 1 .. 16;
    is_deeply([ (Video::Frames::_items(\@covers))[ 0, 1 ] ], [ 0, 0 ], 'sixteen covers of 4 MiB are held as items');
    @r = Video::Frames::_file_with(path('bad.mp4'), \@some, \@covers, %size);
    is($r[0], 1, 'but built they pass 64 MiB, and the file is refused');
    is_deeply(held(), [ 'm.mp4' ], 'and no file is begun for either');
    pop @covers;
    @r = Video::Frames::_file_with(path('big.mp4'), \@some, \@covers, %size);
    is($r[0], 0, 'fifteen of them are written');
    is(scalar @{ Mp4Reference::meta(path('big.mp4'))->{items}[0]{data} }, 15, 'and are all there');
    Video::Frames::_file(path('small.mp4'), \@some, %size);
    is_deeply(Mp4Reference::read_file(path('big.mp4'))->{frames}, Mp4Reference::read_file(path('small.mp4'))->{frames}, 'with the frames after them as they are with no cover');
    unlink path($_) for @{ held() };
}

# A disk that fails at each system call in turn.
{
    Video::Frames::_filing_hook(-1);
    my @r = Video::Frames::_file_with(path('ok.mp4'), \@some, \@all, %size);
    my $calls = Video::Frames::_filing_restore();
    is($r[0], 0, 'through the seam a file with tags is written');
    unlink path('ok.mp4');
    my ($wrong, $left) = (0, 0);
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::ENOSPC);
        @r = Video::Frames::_file_with(path('ok.mp4'), \@some, \@all, %size);
        Video::Frames::_filing_restore();
        $wrong++ if $r[0] != 5 || $r[1] != Errno::ENOSPC;
        $left++ if @{ held() };
    }
    is($wrong, 0, "a disk that fails at each of its $calls calls in turn: the file could not be written, for the system's reason");
    is($left, 0, 'and the directory holds what it held before');
    is(Video::Frames::_allocator_live(), 0, 'with nothing left held');
}

# Memory that runs out at each asking.
{
    Video::Frames::_allocator_hook(-1);
    Video::Frames::_file_with(path('mem.mp4'), \@some, \@all, %size);
    my $askings = Video::Frames::_allocator_calls();
    my ($wrong, $live, $files) = (0, 0, 0);
    for my $n (0 .. $askings - 1) {
        unlink path('mem.mp4');
        Video::Frames::_allocator_hook($n);
        my @r = Video::Frames::_file_with(path('mem.mp4'), \@some, \@all, %size);
        $wrong++ if $r[0] != 2;
        $live++ if Video::Frames::_allocator_live();
        $files++ if @{ held() };
    }
    Video::Frames::_allocator_restore();
    is($wrong, 0, "memory that runs out at each of the $askings askings is an answer");
    is($live, 0, 'nothing is left held');
    is($files, 0, 'and no file is left');
}

is_deeply([ Video::Frames::_added([ MetaReference::text(colour => 'red') ], %size) ], [], 'a list that is not held adds nothing that can be said');

done_testing;
