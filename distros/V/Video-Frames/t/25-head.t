#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl frames.pl meta-reference.pl mp4-build.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub made { my ($bytes) = @_; return Mp4Build::written(path('made.mp4'), $bytes) }

my $HEAD = 5;
my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
my %size = (width => 32, height => 16);

# The header's fields of a file as a hash, a time as seconds from 1904.
sub fields {
    my ($from) = @_;
    my ($code, $why, @items) = Video::Frames::_meta_items($from);
    return { map { $_->{name} => ($_->{type} == 21 ? $_->{number} : $_->{bytes}) } grep { $_->{kind} == $HEAD } @items };
}
sub written { my (@items) = @_; my @r = Video::Frames::_file_with(path('h.mp4'), \@some, \@items, %size); die "not written: @r" if $r[0]; return path('h.mp4') }

Video::Frames::_file(path('plain.mp4'), \@some, %size);
my $plain = Mp4Reference::head(path('plain.mp4'));
my $plain_bytes = Mp4Reference::slurp(path('plain.mp4'));
my $plain_frames = Mp4Reference::read_file(path('plain.mp4'))->{frames};
is_deeply(fields(path('plain.mp4')), {}, 'a file given none of the five fields says none of them');

# How many bytes of a file differ from the plain one, where both are of
# one length.
sub differing {
    my ($bytes) = @_;
    return -1 if length $bytes != length $plain_bytes;
    return scalar grep { substr($bytes, $_, 1) ne substr($plain_bytes, $_, 1) } 0 .. length($bytes) - 1;
}

# Each field alone.
{
    my $h = Mp4Reference::head(written(MetaReference::head(made => 3_000_000_001)));
    is_deeply([ @$h{qw(mvhd_made tkhd_made mdhd_made mvhd_changed tkhd_changed mdhd_changed mvhd_version)} ], [ (3_000_000_001) x 3, 0, 0, 0, 0 ],
              'made is the time of making of all three boxes, at version 0, and no time of change');
    is(differing(Mp4Reference::slurp(path('h.mp4'))), 12, 'and changes twelve bytes of the file and no other');
    is_deeply(fields(path('h.mp4')), { made => 3_000_000_001 }, 'and is read back');
    $h = Mp4Reference::head(written(MetaReference::head(changed => 77)));
    is_deeply([ @$h{qw(mvhd_made tkhd_made mdhd_made mvhd_changed tkhd_changed mdhd_changed)} ], [ 0, 0, 0, 77, 77, 77 ], 'changed is the time of change of all three');
    is_deeply(fields(path('h.mp4')), { changed => 77 }, 'and is read back');
    $h = Mp4Reference::head(written(MetaReference::head(language => 'eng')));
    is_deeply([ @$h{qw(language language_letters)} ], [ 0x15C7, 'eng' ], 'a language is packed into mdhd, five bits a letter');
    is(differing(Mp4Reference::slurp(path('h.mp4'))), 2, 'and changes two bytes of the file and no other');
    is_deeply(fields(path('h.mp4')), { language => 'eng' }, 'and is read back');
    is_deeply(fields(written(MetaReference::head(language => 'zzz'))), { language => 'zzz' }, 'the last language there could be');
    is_deeply(fields(written(MetaReference::head(language => 'aaa'))), { language => 'aaa' }, 'and the first');
    is_deeply(fields(written(MetaReference::head(language => 'und'))), {}, 'a language of und says nothing, and is read as none');
    $h = Mp4Reference::head(written(MetaReference::head(track_name => "Main picture, caf\xC3\xA9")));
    is($h->{handler_name}, "Main picture, caf\xC3\xA9\0", "a track's name is its bytes and a nought in hdlr");
    is(-s path('h.mp4'), length($plain_bytes) + 19, 'and makes the file longer by its length');
    is_deeply(fields(path('h.mp4')), { track_name => "Main picture, caf\xC3\xA9" }, 'and is read back');
    my $long = 'n' x 255;
    is_deeply(fields(written(MetaReference::head(track_name => $long))), { track_name => $long }, 'a name of 255 bytes');
}

# Rotation: the matrix of the contract, the same size, the same frames.
{
    my ($w, $h) = (32 << 16, 16 << 16);
    my ($one, $less, $w30) = (0x10000, 0xFFFF0000, 0x40000000);
    my %matrix = (0 => [ $one, 0, 0, 0, $one, 0, 0, 0, $w30 ], 90 => [ 0, $one, 0, $less, 0, 0, $h, 0, $w30 ],
                  180 => [ $less, 0, 0, 0, $less, 0, $w, $h, $w30 ], 270 => [ 0, $less, 0, $one, 0, 0, 0, $w, $w30 ]);
    for my $rotation (0, 90, 180, 270) {
        my $head = Mp4Reference::head(written(MetaReference::head(rotation => $rotation)));
        is_deeply($head->{matrix}, $matrix{$rotation}, "a rotation of $rotation is the matrix of the contract");
        is_deeply([ @$head{qw(shown_width shown_height)} ], [ 32, 16 ], 'with the width and the height as they were');
        is_deeply(Mp4Reference::read_file(path('h.mp4'))->{frames}, $plain_frames, 'and the frames as they were');
        is_deeply(fields(path('h.mp4')), $rotation ? { rotation => $rotation } : {}, 'read back from the file');
        is(Video::Frames::reader(path('h.mp4'))->info->{rotation}, $rotation, 'and said by the info of a reader');
    }
    is(differing(Mp4Reference::slurp(written(MetaReference::head(rotation => 0)))), 0, 'a rotation of 0 is the file with none');
}

# All five together.
{
    my %all = (made => 3_880_000_000, changed => 3_880_000_060, language => 'fra', track_name => 'Tulips', rotation => 270);
    is_deeply(fields(written(map { MetaReference::head($_ => $all{$_}) } reverse sort keys %all)), \%all, 'all five given together are read back');
    is_deeply(fields(Video::Frames::reader(path('h.mp4'))), \%all, 'through a reader as well');
    is_deeply(Mp4Reference::read_file(path('h.mp4'))->{frames}, $plain_frames, 'and the frames are as they were');
}

# The last second that version 0 holds, and the one after it.
{
    my $last = 0xFFFFFFFF;
    my $h = Mp4Reference::head(written(MetaReference::head(made => $last)));
    is_deeply([ @$h{qw(mvhd_version tkhd_version mdhd_version mvhd_made mvhd_length tkhd_length mdhd_length)} ], [ 0, 0, 0, $last, 100, 84, 24 ],
              'the last second of 32 bits is written at version 0');
    is_deeply(fields(path('h.mp4')), { made => $last }, 'and read back to the second');
    $h = Mp4Reference::head(written(MetaReference::head(changed => $last + 1)));
    is_deeply([ @$h{qw(mvhd_version tkhd_version mdhd_version mvhd_changed tkhd_changed mdhd_changed mvhd_made mvhd_length tkhd_length mdhd_length)} ],
              [ 1, 1, 1, ($last + 1) x 3, 0, 112, 96, 36 ], 'the second after it makes all three boxes version 1, each twelve bytes longer');
    is_deeply([ @$h{qw(timescale duration tkhd_duration media_timescale media_duration tkhd_flags track next_track)} ], [ $plain->{timescale}, ($plain->{duration}) x 2, $plain->{media_timescale}, $plain->{media_duration}, 3, 1, 2 ],
              'with the same timescales and durations, and the track as it was');
    is_deeply([ @$h{qw(shown_width shown_height language handler_name)} ], [ 32, 16, 0x55C4, "\0" ], 'and the size, the language and the name');
    is_deeply(fields(path('h.mp4')), { changed => $last + 1 }, 'and it is read back to the second');
    is(-s path('h.mp4'), length($plain_bytes) + 36, 'the file is 36 bytes longer');
    my $f = Mp4Reference::read_file(path('h.mp4'));
    is_deeply($f->{frames}, $plain_frames, 'its frames are where its index says, and are the frames of the plain file');
    is_deeply([ $f->{level}, ord substr $f->{sps}, 3, 1 ], [ (Mp4Reference::read_file(path('plain.mp4'))->{level}) x 2 ], "and the level's two bytes were filled in where they now lie");
    my @index = Video::Frames::_index(path('h.mp4'));
    is_deeply([ @index[ 0, 2, 3, 6 ] ], [ 0, 32, 16, 4 ], 'the reader of a video opens it');
    is_deeply([ map { [ Video::Frames::_decode(path('h.mp4'), $_) ] } 0 .. 3 ], [ map { [ Video::Frames::_decode(path('plain.mp4'), $_) ] } 0 .. 3 ], 'and decodes every frame as it decodes the plain file\'s');
    my $far = 9_000_000_000_000;
    is_deeply(fields(written(MetaReference::head(made => $far), MetaReference::head(changed => 5))), { made => $far, changed => 5 }, 'a time far past 32 bits, beside a small one');
    is_deeply(fields(written(MetaReference::head(made => 1))), { made => 1 }, 'the first second after the start of 1904');
    is_deeply(fields(written(MetaReference::head(made => 2_082_844_799))), { made => 2_082_844_799 }, 'and the last second before the epoch');
}

# Memory: a name and three boxes of version 1 cost nothing but what a list costs.
{
    my @items = (MetaReference::head(track_name => 'n' x 255), MetaReference::head(made => 9_000_000_000));
    is(Video::Frames::_added(\@items, %size), 255 + 36, 'a name of 255 bytes and three boxes of version 1 add 291 bytes');
    Video::Frames::_allocator_hook(-1);
    my @r = Video::Frames::_file_with(path('m.mp4'), \@some, \@items, %size);
    my ($askings, $live) = (Video::Frames::_allocator_calls(), Video::Frames::_allocator_live());
    Video::Frames::_allocator_restore();
    is_deeply([ $r[0], $live ], [ 0, 0 ], 'and are written with nothing left held');
    Video::Frames::_allocator_hook(-1);
    Video::Frames::_file(path('m.mp4'), \@some, %size);
    is($askings - Video::Frames::_allocator_calls(), 1, 'in one asking more than a file with no list: the list in order, and nothing built beside the head');
    Video::Frames::_allocator_restore();
}

# What other writers leave: both versions, each form of a name, a track
# that is not video, and no track at all.
{
    my $less = 0xFFFF0000;
    my $file = sub { my (%f) = @_; made(Mp4Build::file(%f)) };
    is_deeply(fields($file->(mvhd => Mp4Build::mvhd_with(made => 5, changed => 6))), { made => 5, changed => 6 }, 'times of version 0 in a file with no track');
    is_deeply(fields($file->(mvhd => Mp4Build::mvhd_with(wide => 1, made => 9_000_000_000, changed => 7))), { made => 9_000_000_000, changed => 7 }, 'and of version 1');
    is_deeply(fields($file->(mvhd => Mp4Build::box('mvhd', 'short'))), {}, 'an mvhd too short for its times says nothing');
    is_deeply(fields($file->(mvhd => Mp4Build::box('mvhd', pack 'N x12', 0x01000000))), {}, 'nor does one of version 1 too short for them');
    is_deeply(fields($file->(mvhd => '', moov => [ Mp4Build::trak() ])), {}, 'nor a file with no mvhd');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(language => 0x15C7, name => "Main\0", matrix => [ 0, 0x10000, 0, $less, 0, 0, 48 << 16, 0, 0x40000000 ]) ])),
              { language => 'eng', track_name => 'Main', rotation => 90 }, 'a language, a name ended by a nought, and a matrix of a quarter turn');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(wide => 1, language => 0x1A41, name => "\x04Main", matrix => [ $less, 0, 0, 0, $less, 0, 0, 0, 0x40000000 ]) ])),
              { language => 'fra', track_name => 'Main', rotation => 180 }, 'the same at version 1, with a name behind a byte that counts it, and a half turn that is not brought into view');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(matrix => [ 0, $less, 0, 0x10000, 0, 0, 0, 0, 0x40000000 ]) ])), { rotation => 270 }, 'three quarters of a turn');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(matrix => [ $less, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000 ]) ])), {}, 'a matrix that is a mirror is no rotation');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(matrix => [ 0x8000, 0, 0, 0, 0x8000, 0, 0, 0, 0x40000000 ]) ])), {}, 'nor is one that makes the picture smaller');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(matrix => [ 0, 0x10000, 0, 0x10000, 0, 0, 0, 0, 0x40000000 ]) ])), {}, 'nor one that turns and mirrors');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(matrix => [ 0, $less, 0, $less, 0, 0, 0, 0, 0x40000000 ]) ])), {}, 'either way');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(matrix => [ $less, 0, 0, 0, 5, 0, 0, 0, 0x40000000 ]) ])), {}, 'nor a half turn that is not whole');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(tkhd => Mp4Build::box('tkhd', 'short')) ])), {}, 'a tkhd too short for its matrix says nothing');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(tkhd => '') ])), {}, 'nor a track with none');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(language => 0), Mp4Build::trak(language => 0x8000 | 0x15C7), Mp4Build::trak(language => 0x7FFF) ])), {}, 'a language that is no three letters says nothing');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(language => 0x55C4 + 1) ])), { language => 'une' }, 'and one next to und is its own letters');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(mdhd => Mp4Build::box('mdhd', 'short')) ])), {}, 'an mdhd too short for a language says nothing');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(name => '') ])), {}, 'nor a hdlr with no room for a name');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(name => "caf\xE9\0") ])), { track_name => "caf\xE9" }, 'a name that is not UTF-8 is its bytes');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(kind => 'soun', language => 0x15C7, name => "Sound\0"), Mp4Build::trak(language => 0x1A41, name => "Picture\0") ])),
              { language => 'fra', track_name => 'Picture' }, 'of a track of sound and one of video, the fields are those of the video');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(kind => 'soun', language => 0x15C7, name => "Sound\0"), Mp4Build::trak(kind => 'text', language => 0x1A41) ])),
              { language => 'eng', track_name => 'Sound' }, 'and where none is video, of the first');
    is_deeply(fields($file->(moov => [ Mp4Build::box('trak', Mp4Build::box('tkhd', 'short')) ])), {}, 'a track with no mdia says nothing');
    is_deeply(fields($file->(moov => [ Mp4Build::trak(mdhd => '', hdlr => '') ])), {}, 'nor one whose mdia is empty');
}

# A file of Apple's writing.
{
    my $h = fields(File::Spec->catfile($here, 'data', 'outside', 'apple-head.mov'));
    is_deeply([ @$h{qw(language rotation track_name)} ], [ 'fra', 90, 'Core Media Video' ], "Apple's writer was given a language and a quarter turn, and both are read, with the name it gave its track");
    cmp_ok($h->{made}, '>', 3_880_000_000, 'and the time it was made, which was in December 2026');
    is($h->{changed}, $h->{made}, 'which is also the time it was changed');
    is(Video::Frames::reader(File::Spec->catfile($here, 'data', 'outside', 'apple-head.mov'))->info->{rotation}, 90, 'a reader says the same rotation');
}

done_testing;
