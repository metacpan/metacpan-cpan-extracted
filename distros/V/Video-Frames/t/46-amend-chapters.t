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
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl frames.pl meta-reference.pl mp4-build.pl samples-reference.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub held { opendir my $d, $dir or die; return [ sort grep { !/^\.\.?$/ } readdir $d ] }
sub made { my ($bytes, $name) = @_; return Mp4Build::written(path($name // 'made.mp4'), $bytes) }
sub slurp { Mp4Reference::slurp(@_) }
my $outside = File::Spec->catfile($here, 'data', 'outside');

my ($CLEAR, $CHAPTER) = (1, 7);
my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
my %size = (width => 32, height => 16);
my @sixty = map { $some[ $_ % 4 ] } 0 .. 59;

sub amend { my ($from, $to, $items, $flags) = @_; return [ Video::Frames::_amend($from, $to, $items, $flags // 0) ] }
sub chapters_of { my ($file) = @_; my ($code, $why, @items) = Video::Frames::_meta_items($file); return [ map { [ @$_{qw(number second bytes)} ] } grep { $_->{kind} == $CHAPTER } @items ] }
sub moov_of { my ($file) = @_; return [ map { $_->[0] } SamplesReference::boxes(SamplesReference::inside(slurp($file), 'moov')) ] }
sub top_of { my ($file) = @_; return [ map { $_->[0] } SamplesReference::boxes(slurp($file)) ] }
sub samples_of { my ($file) = @_; return [ map { $_->{samples} } @{ SamplesReference::tracks($file) } ] }

Video::Frames::_file(path('plain.mp4'), \@sixty, %size);
my $plain = slurp(path('plain.mp4'));

# A file written with no chapters and amended with some is the file
# written with them.
for my $case ([ 'three chapters', MetaReference::chapter(0, 'Opening'), MetaReference::chapter(20, "Middle, caf\xC3\xA9"), MetaReference::chapter(45, 'Return') ],
              [ 'one chapter', MetaReference::chapter(0, 'All of it') ],
              [ 'chapters with a tag and a packet', MetaReference::chapter(30, 'b'), MetaReference::chapter(0, 'a'), MetaReference::text(title => 'Tulip'), MetaReference::xmp('<x/>') ],
              [ 'chapters with a time past 32 bits', MetaReference::chapter(0, 'a'), MetaReference::chapter(59, 'the last frame'), MetaReference::head(made => 9_000_000_000) ]) {
    my ($what, @items) = @$case;
    Video::Frames::_file_with(path('written.mp4'), \@sixty, \@items, %size);
    is_deeply(amend(path('plain.mp4'), path('amended.mp4'), \@items), [ 0, 0, 0, -s path('written.mp4') ], "$what: the plain file is amended");
    ok(slurp(path('amended.mp4')) eq slurp(path('written.mp4')), 'and is the file written with them, byte for byte');
}
{
    my @timed = (MetaReference::chapter(0, 'Opening', 600), MetaReference::chapter(400, "Middle, caf\xC3\xA9", 600), MetaReference::chapter(3, 'Return', 2));
    Video::Frames::_file_with(path('written.mp4'), \@sixty, [ MetaReference::chapter(0, 'Opening'), MetaReference::chapter(20, "Middle, caf\xC3\xA9"), MetaReference::chapter(45, 'Return') ], %size);
    amend(path('plain.mp4'), path('amended.mp4'), \@timed);
    ok(slurp(path('amended.mp4')) eq slurp(path('written.mp4')), 'chapters placed by their times are the file written with chapters at the frames of those times');
    is(slurp(path('plain.mp4')), $plain, 'and the plain file is as it was');
    unlink path('written.mp4'), path('amended.mp4');
}

# Chapters set in files of Apple's writing.
for my $name (qw(apple-front.m4v apple-itunes.m4v apple-keys.mov apple-head.mov)) {
    my $from = File::Spec->catfile($outside, $name);
    my $before = samples_of($from);
    my $top = top_of($from);
    my @chapters = (MetaReference::chapter(0, 'Opening'), MetaReference::chapter(2, "Second, caf\xC3\xA9"));
    is_deeply([ @{ amend($from, path('out.mp4'), \@chapters) }[ 0 .. 2 ] ], [ 0, 0, 0 ], "$name: two chapters are set at frames of Apple's file");
    my $after = samples_of(path('out.mp4'));
    is_deeply([ $after->[0] ], $before, 'every sample of the track that was there is the bytes it was');
    is_deeply($after->[1], [ map { Mp4Build::title($_->{bytes}) } @chapters ], 'and a second track holds the two titles');
    is_deeply([ map { [ $_->[0] * 30 / $_->[1], $_->[2] ] } @{ chapters_of(path('out.mp4')) } ], [ [ 0, 'Opening' ], [ 2, "Second, caf\xC3\xA9" ] ],
              'which are read back at the times of their frames, in the ticks of the video, whatever those are');
    my @want = map { $_ eq 'moov' ? ('moov', 'mdat') : $_ } @$top;
    is_deeply(top_of(path('out.mp4')), \@want, 'the mdat of titles follows moov, wherever moov is');
    my $c = Mp4Reference::chapters(path('out.mp4')) if $name !~ /mov\z/;
    is_deeply([ $c->{tref}, $c->{track}{id}, $c->{next_track}, [ map { $_->[1] } @{ $c->{chpl}{list} } ] ], [ [ 'chap', 2 ], 2, 3, [ 'Opening', "Second, caf\xC3\xA9" ] ],
              'the video names track 2, mvhd names track 3 as the next, and the list of udta has both titles') if $c;
}

# Replaced, and removed: nothing of the old titles is left.
my @samples = map { "sample $_ " x ($_ % 5 + 1) } 1 .. 30;
my @old = ('An OLD title that is to go', 'Another OLD title', 'The last OLD one');
sub with_chapters {
    my (%f) = @_;
    return Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [ 10, 10, 10 ], after_tkhd => Mp4Build::names_chapters($f{names} // 2), stts => pack('N N N N', 0, 1, 30, 20) },
                                         { kind => 'text', samples => [ map { Mp4Build::title($_) } @old ], chunks => [ 2, 1 ], stts => pack('N N N N', 0, 1, 3, 200), @{ $f{text} // [] } },
                                         @{ $f{more} // [] } ],
                             moov => [ Mp4Build::box('udta', Mp4Build::chapter_list([ 0, $old[0] ], [ 3_333_333, $old[1] ], [ 6_666_666, $old[2] ]), @{ $f{udta} // [] }) ], %{ $f{file} // {} });
}
{
    my $from = made(with_chapters(), 'old.mp4');
    is_deeply(chapters_of($from), [ [ 0, 600, $old[0] ], [ 200, 600, $old[1] ], [ 400, 600, $old[2] ] ], 'a file made by hand with a track of three chapters and a list of them');
    like(slurp($from), qr/OLD/, 'whose titles are in its bytes');
    my @new = (MetaReference::chapter(0, 'A new title'), MetaReference::chapter(15, 'And another'));
    is_deeply([ @{ amend($from, path('out.mp4'), \@new) }[ 0 .. 2 ] ], [ 0, 0, 0 ], 'is given two new chapters');
    is_deeply(chapters_of(path('out.mp4')), [ [ 0, 600, 'A new title' ], [ 300, 600, 'And another' ] ], 'which are read back, each at its frame of 20 ticks');
    unlike(slurp(path('out.mp4')), qr/OLD/, 'and no byte of an old title is anywhere in the file');
    is_deeply(samples_of(path('out.mp4')), [ \@samples, [ map { Mp4Build::title($_) } 'A new title', 'And another' ] ], 'the samples of the video are where its index says, and the new titles where theirs does');
    is_deeply([ moov_of(path('out.mp4')), top_of(path('out.mp4')) ], [ [qw(mvhd trak trak udta)], [qw(ftyp moov mdat mdat)] ], 'the old track is not written, and the new one is in its place among the boxes');
    is(length(slurp(path('out.mp4'))) - length(slurp($from)), 8 + length(join '', map { Mp4Build::title($_) } 'A new title', 'And another') + length(SamplesReference::inside(slurp(path('out.mp4')), 'moov')) - length(SamplesReference::inside(slurp($from), 'moov')),
       'the file is longer by the new titles and by what moov grew, the old titles being noughts where they were');
    is_deeply([ @{ amend($from, path('out.mp4'), [ MetaReference::none(MetaReference::chapter(0, '')) ]) }[ 0 .. 2 ] ], [ 0, 0, 0 ], 'its chapters are removed');
    my $bytes = slurp(path('out.mp4'));
    is_deeply([ chapters_of(path('out.mp4')), moov_of(path('out.mp4')), top_of(path('out.mp4')) ], [ [], [qw(mvhd trak)], [qw(ftyp moov mdat)] ], 'and then there is no track of chapters, no list and no udta');
    unlike($bytes, qr/OLD|tref|chap|chpl/, 'no byte of an old title, and no tref');
    is(unpack('N', substr SamplesReference::inside($bytes, qw(moov mvhd)), -4), 1, 'the next track that mvhd names is as it was');
    is_deeply(samples_of(path('out.mp4')), [ \@samples ], 'and every sample of the video is where its index says');
    is_deeply([ @{ amend($from, path('out.mp4'), [ MetaReference::text(title => 'T') ], $CLEAR) }[ 0 .. 2 ] ], [ 0, 0, 0 ], 'cleared and given a title');
    unlike(slurp(path('out.mp4')), qr/OLD|chap|chpl/, 'it has no chapters either, and no byte of them');
    is_deeply([ @{ amend($from, path('out.mp4'), [ MetaReference::text(title => 'T') ]) }[ 0 .. 2 ], chapters_of(path('out.mp4')), samples_of(path('out.mp4'))->[1] ],
              [ 0, 0, 0, [ [ 0, 600, $old[0] ], [ 200, 600, $old[1] ], [ 400, 600, $old[2] ] ], [ map { Mp4Build::title($_) } @old ] ],
              'given a title and asked nothing of its chapters, it keeps them: the track, the list, and the titles where the index says');
}

# What other files hold.
{
    # A sample of another track on the bytes of an old title.
    my $from = made(with_chapters(more => [ { kind => 'soun', shares => 1, samples => [ map { Mp4Build::title($_) } @old[ 0, 1 ] ], chunks => [2] } ]), 'shared.mp4');
    amend($from, path('out.mp4'), [ MetaReference::none(MetaReference::chapter(0, '')) ]);
    my $bytes = slurp(path('out.mp4'));
    is_deeply(samples_of(path('out.mp4')), [ \@samples, [ map { Mp4Build::title($_) } @old[ 0, 1 ] ] ], 'where another track has samples on the bytes of two old titles, those samples are the bytes they were');
    ok($bytes =~ /An OLD title/ && $bytes =~ /Another OLD/ && $bytes !~ /The last OLD/, 'the two titles they lie on are left, and the third, which no track has, is noughts');
    # Two tracks that name the track of chapters.
    $from = made(with_chapters(more => [ { kind => 'soun', samples => [ map { "s$_" } 1 .. 9 ], chunks => [9], after_tkhd => Mp4Build::box('tref', Mp4Build::box('sync', pack 'N', 1), Mp4Build::box('chap', pack 'N', 2)) } ]), 'two.mp4');
    amend($from, path('out.mp4'), [ MetaReference::none(MetaReference::chapter(0, '')) ]);
    $bytes = slurp(path('out.mp4'));
    ok($bytes !~ /chap/ && $bytes =~ /tref....sync/s, 'a second track that named the track of chapters no longer does, and keeps what else its tref named');
    amend($from, path('out.mp4'), [ MetaReference::chapter(0, 'new') ]);
    is(scalar(() = slurp(path('out.mp4')) =~ /chap/g), 1, 'with new chapters set, the video track names them and the other names none');
    is_deeply(chapters_of(path('out.mp4')), [ [ 0, 600, 'new' ] ], 'and they are read back');
    my $now = slurp(path('out.mp4'));
    is_deeply([ unpack('N', substr $now, index($now, 'chap') + 4, 4), unpack('N', substr SamplesReference::inside($now, qw(moov mvhd)), -4) ], [ 2, 4 ],
              'the new track takes the number of the one it takes the place of, and mvhd names the track after the highest of the three');
    # A track of chapters that lies about its samples, and one of too many.
    my $lying = with_chapters();
    my $at = index($lying, 'stco', index($lying, 'text'));
    substr($lying, $at + 12, 4) = pack 'N', 99_999_999;
    amend(made($lying, 'lies.mp4'), path('out.mp4'), [ MetaReference::chapter(0, 'new') ]);
    $bytes = slurp(path('out.mp4'));
    ok($bytes =~ /An OLD title/ && $bytes !~ /chpl.{20}An OLD/s, 'a track of chapters whose samples do not lie in the file is not written, and nothing is wiped by its word');
    is_deeply([ chapters_of(path('out.mp4')), samples_of(path('out.mp4'))->[0] ], [ [ [ 0, 600, 'new' ] ], \@samples ], 'the new chapters are read, and the video is as it was');
    # A track of chapters whose index says its titles lie in the box that
    # names the kind of file.
    my $aimed = with_chapters();
    $at = index($aimed, 'stco', index($aimed, 'text'));
    substr($aimed, $at + 12, 4) = pack 'N', 0;
    amend(made($aimed, 'aimed.mp4'), path('out.mp4'), [ MetaReference::none(MetaReference::chapter(0, '')) ]);
    $bytes = slurp(path('out.mp4'));
    is(substr($bytes, 0, length Mp4Build::ftyp()), Mp4Build::ftyp(), 'a track of chapters that says its titles lie at the start of the file has nothing wiped by its word: the file begins as it did');
    is_deeply([ samples_of(path('out.mp4'))->[0], scalar(() = $bytes =~ /OLD/g) ], [ \@samples, 2 ], 'the video is as it was. The two titles its index no longer names are left where they lay, and the third, which it does name, is noughts');
    my $many = Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [30], after_tkhd => Mp4Build::names_chapters(2) }, { kind => 'text', samples => [ map { Mp4Build::title("OLD $_") } 1 .. 4097 ], chunks => [4097] } ]);
    amend(made($many, 'many.mp4'), path('out.mp4'), [ MetaReference::none(MetaReference::chapter(0, '')) ]);
    $bytes = slurp(path('out.mp4'));
    ok($bytes =~ /OLD 4097/ && scalar(@{ samples_of(path('out.mp4')) }) == 1, 'a track of more samples than chapters are read for is not written, and its bytes are not wiped');
    # A tref that names no track, and one that names itself.
    for my $names (9, 1) {
        $from = made(with_chapters(names => $names), 'none.mp4');
        amend($from, path('out.mp4'), [ MetaReference::none(MetaReference::chapter(0, '')) ]);
        is_deeply([ moov_of(path('out.mp4')), scalar(@{ samples_of(path('out.mp4')) }) ], [ [qw(mvhd trak trak)], 2 ], "a tref that names track $names names no track of chapters: both tracks are kept, and the list goes");
    }
    # An mvhd that names no next track, or one in use.
    for my $next (0, 2) {
        my $mvhd = Mp4Build::mvhd();
        substr($mvhd, -4) = pack 'N', $next;
        $from = made(Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [30], id => 7 }, { kind => 'soun', samples => [ 's' ], chunks => [1], id => 2 } ], mvhd => $mvhd), 'next.mp4');
        amend($from, path('out.mp4'), [ MetaReference::chapter(0, 'new', 600) ]);
        my $c = slurp(path('out.mp4'));
        is_deeply([ unpack('N', substr SamplesReference::inside($c, qw(moov mvhd)), -4), unpack('N', substr $c, index($c, 'chap') + 4, 4) ], [ 9, 8 ],
                  "where mvhd names $next as the next track and the highest in use is 7, the new track is 8 and the next is 9");
    }
    unlink path($_) for grep { $_ ne 'plain.mp4' } @{ held() };
}

# What is refused.
{
    my $uneven = made(Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [30], stts => pack('N N N N N N', 0, 2, 10, 20, 20, 10) } ]), 'uneven.mp4');
    is_deeply(amend($uneven, path('out.mp4'), [ MetaReference::chapter(0, 'a') ]), [ 3, 0, 5, 0 ], 'a chapter placed by its frame, in a file whose frames do not all last the same, is refused for reason 5');
    is_deeply([ @{ amend($uneven, path('out.mp4'), [ MetaReference::chapter(0, 'a', 600), MetaReference::chapter(1, 'b', 2) ]) }[ 0 .. 2 ], chapters_of(path('out.mp4')) ], [ 0, 0, 0, [ [ 0, 600, 'a' ], [ 300, 600, 'b' ] ] ],
              'placed by their times, chapters are taken by the same file');
    unlink path('out.mp4');
    my $sound = made(Mp4Build::tracked(tracks => [ { kind => 'soun', samples => \@samples, chunks => [30] } ]), 'sound.mp4');
    is_deeply(amend($sound, path('out.mp4'), [ MetaReference::chapter(0, 'a', 600) ]), [ 3, 0, 5, 0 ], 'a file with no video track is refused chapters, for reason 5');
    is_deeply(amend($sound, path('out.mp4'), [ MetaReference::none(MetaReference::chapter(0, '')) ])->[0], 0, 'but not their removal');
    unlink path('out.mp4');
    my $none = made(Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [30], timescale => 0 } ]), 'none.mp4');
    is_deeply(amend(path('plain.mp4'), path('out.mp4'), [ MetaReference::chapter(0, 'a'), MetaReference::chapter(60, 'past the end') ]), [ 1, 0, 0, 0 ], 'a chapter at the frame after the last is the mistake of the one who gave it');
    is_deeply(amend(path('plain.mp4'), path('out.mp4'), [ MetaReference::chapter(0, 'a'), MetaReference::chapter(2, 'at the end', 1) ]), [ 1, 0, 0, 0 ], 'so is one at the time the video ends');
    is_deeply(amend(path('plain.mp4'), path('out.mp4'), [ MetaReference::chapter(0, 'a'), MetaReference::chapter(1, 'b', 3000), MetaReference::chapter(1, 'c', 2999) ]), [ 1, 0, 0, 0 ], 'and two that fall on one tick of the video');
    is_deeply(amend(path('plain.mp4'), path('out.mp4'), [ MetaReference::chapter(1, 'late', 30) ]), [ 1, 0, 0, 0 ], 'and chapters that begin after the video does');
    is_deeply(amend($none, path('out.mp4'), [ MetaReference::chapter(0, 'a', 600) ]), [ 3, 0, 5, 0 ], 'a video that counts in no ticks has nothing to place a chapter by');
    is_deeply(held(), [ sort qw(none.mp4 plain.mp4 sound.mp4 uneven.mp4) ], 'and nothing is written for any of them');
    unlink path($_) for qw(none.mp4 sound.mp4 uneven.mp4);
}

# A failing disk, and failing memory.
{
    my $from = made(with_chapters(), 'in.mp4');
    my $was = slurp($from);
    my @change = (MetaReference::chapter(0, 'A new title'), MetaReference::chapter(15, 'And another'));
    Video::Frames::_filing_hook(-1);
    my $good = amend($from, path('out.mp4'), \@change);
    my $calls = Video::Frames::_filing_restore();
    my $want = slurp(path('out.mp4'));
    unlink path('out.mp4');
    my ($wrong, $left, $changed) = (0, 0, 0);
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::ENOSPC);
        my $said = amend($from, path('out.mp4'), \@change);
        Video::Frames::_filing_restore();
        $wrong++ unless ($said->[0] == 4 || $said->[0] == 5) && $said->[1] == Errno::ENOSPC;
        $left++ if "@{ held() }" ne 'in.mp4 plain.mp4';
        $changed++ if slurp($from) ne $was;
    }
    is_deeply([ $good->[0], $wrong, $left, $changed ], [ 0, 0, 0, 0 ], "chapters replaced in $calls system calls: with each failing in turn the answer is the system's, the directory holds what it held and the old file is as it was");
    Video::Frames::_allocator_hook(-1);
    amend($from, path('out.mp4'), \@change);
    my $askings = Video::Frames::_allocator_calls();
    unlink path('out.mp4');
    my ($unsaid, $live) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        my $said = amend($from, path('out.mp4'), \@change);
        $unsaid++ unless $said->[0] == 2;
        $live++ if Video::Frames::_allocator_live();
        $left++ if "@{ held() }" ne 'in.mp4 plain.mp4';
    }
    Video::Frames::_allocator_restore();
    is($askings, 8, 'it asks for memory eight times: the six of any amending, the new titles, and where the old ones lie');
    is_deeply([ $unsaid, $live, $left ], [ 0, 0, 0 ], 'with each asking failing in turn there is no memory, nothing is held and nothing is written');
    is_deeply([ amend($from, path('out.mp4'), \@change)->[0], slurp(path('out.mp4')) eq $want ], [ 0, 1 ], 'and after all of that the chapters are replaced still, to the same bytes');
}

# Titles that lie in an order that falls, titles that another track's
# samples lie on in a box of their own, and a title that lies across the
# end of a block of the copy.
{
    my @even = ('An OLD one', 'An OLD two', 'An OLD 3rd');
    my $falling = Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [ 10, 10, 10 ], after_tkhd => Mp4Build::names_chapters(2), stts => pack('N N N N', 0, 1, 30, 20) },
                                                { kind => 'text', samples => [ map { Mp4Build::title($_) } @even ], chunks => [ 1, 1, 1 ], stts => pack('N N N N', 0, 1, 3, 200) } ]);
    my $at = index($falling, 'stco', index($falling, 'text'));
    (substr($falling, $at + 12, 4), substr($falling, $at + 20, 4)) = (substr($falling, $at + 20, 4), substr($falling, $at + 12, 4));
    my $from = made($falling, 'falling.mp4');
    is_deeply(chapters_of($from), [ [ 0, 600, $even[2] ], [ 200, 600, $even[1] ], [ 400, 600, $even[0] ] ], 'a track of chapters whose last title lies first in the file');
    is_deeply([ @{ amend($from, path('out.mp4'), [ MetaReference::none(MetaReference::chapter(0, '')) ]) }[ 0 .. 2 ] ], [ 0, 0, 0 ], 'has its chapters removed');
    unlike(slurp(path('out.mp4')), qr/OLD/, 'and no byte of a title is left, wherever each lay');
    is_deeply(samples_of(path('out.mp4')), [ \@samples ], 'the samples of the video are where its index says');

    my $lain_on = Mp4Build::tracked(tracks => [ { samples => [ 'An', 'OL' ], chunks => [ 1, 1 ], shares => 1, after_tkhd => Mp4Build::names_chapters(2), stts => pack('N N N N', 0, 1, 2, 300) },
                                                { kind => 'text', samples => [ map { Mp4Build::title($_) } @even ], chunks => [ 2, 1 ], stts => pack('N N N N', 0, 1, 3, 200) } ]);
    $from = made($lain_on, 'lain.mp4');
    my $video = samples_of($from)->[0];
    is_deeply([ @{ amend($from, path('out.mp4'), [ MetaReference::none(MetaReference::chapter(0, '')) ]) }[ 0 .. 2 ] ], [ 0, 0, 0 ], 'a file whose frames lie on its titles, in a box that holds nothing else, has its chapters removed');
    is_deeply([ top_of(path('out.mp4')), samples_of(path('out.mp4')) ], [ [qw(ftyp moov mdat)], [$video] ], 'the box is kept, and the samples of the video are the bytes they were');

    my $long = 'v' x (65536 - 8 - 5);
    my $across = Mp4Build::tracked(tracks => [ { samples => [ $long, 'second' ], chunks => [ 1, 1 ], after_tkhd => Mp4Build::names_chapters(2), stts => pack('N N N N', 0, 1, 2, 300) },
                                               { kind => 'text', samples => [ Mp4Build::title('An OLD title across a block') ], chunks => [1], stts => pack('N N N N', 0, 1, 1, 600) } ]);
    $from = made($across, 'across.mp4');
    my $bytes = slurp($from);
    my $title = index($bytes, "\0\x1BAn OLD title") - (index($bytes, 'mdat') - 4);
    ok($title < 65536 && $title + 20 > 65536, 'a title that begins five bytes before the end of the first block of the copy');
    is_deeply([ @{ amend($from, path('out.mp4'), [ MetaReference::none(MetaReference::chapter(0, '')) ]) }[ 0 .. 2 ] ], [ 0, 0, 0 ], 'is removed with its chapter');
    $bytes = slurp(path('out.mp4'));
    ok($bytes !~ /OLD|title|across|block|encd/, 'no byte of it is left on either side of that end');
    is_deeply(samples_of(path('out.mp4')), [ [ $long, 'second' ] ], 'and the samples of the video on each side of it are the bytes they were');
    unlink path('falling.mp4'), path('lain.mp4'), path('across.mp4'), path('out.mp4');
}

done_testing;
