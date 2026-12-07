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

my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);

# Every box, for files of 1, 2 and 300 frames.
for my $count (1, 2, 300) {
    my @frames = map { $some[ $_ % 4 ] } 0 .. $count - 1;
    my $path = path("f$count.mp4");
    my ($code, $why, $bytes, $taken, $level) = Video::Frames::_file($path, \@frames, width => 32, height => 16, rate => [ 30000, 1001 ]);
    is($code, 0, "a file of $count frames is written");
    my $f = Mp4Reference::read_file($path);
    is($bytes, -s $path, 'and is as long as it was said to be');
    is_deeply($f->{top}, [qw(ftyp moov mdat)], 'three boxes at the top: ftyp, moov, mdat');
    is_deeply([ @$f{qw(brand version brands)} ], [ 'isom', 512, 'isomiso2avc1mp41' ], 'ftyp is as the contract gives it');
    is_deeply($f->{moov}, [qw(mvhd trak)], 'moov holds mvhd and one trak');
    is_deeply([ @$f{qw(mvhd_version_flags mvhd_made mvhd_changed timescale duration rate volume next_track)} ],
              [ 0, 0, 0, 30000, $count * 1001, 0x10000, 0x100, 2 ], 'mvhd: no times, the timescale, the duration, rate and volume 1.0, next track 2');
    is_deeply($f->{matrix}, [ 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000 ], 'the unit matrix');
    is_deeply($f->{trak}, [qw(tkhd mdia)], 'trak holds tkhd and mdia');
    is_deeply([ @$f{qw(tkhd_version_flags tkhd_made tkhd_changed track tkhd_duration shown_width shown_height)} ],
              [ 3, 0, 0, 1, $count * 1001, 32, 16 ], 'tkhd: flags 3, track 1, the duration, the size shown');
    is_deeply($f->{mdia}, [qw(mdhd hdlr minf)], 'mdia holds mdhd, hdlr and minf');
    is_deeply([ @$f{qw(mdhd_version_flags mdhd_made mdhd_changed media_timescale media_duration language)} ],
              [ 0, 0, 0, 30000, $count * 1001, 0x55C4 ], 'mdhd: the same timescale and duration, language und');
    is_deeply([ @$f{qw(handler handler_name)} ], [ 'vide', "\0" ], 'hdlr: vide, and a name of one zero byte');
    is_deeply($f->{minf}, [qw(vmhd dinf stbl)], 'minf holds vmhd, dinf and stbl');
    is_deeply([ @$f{qw(vmhd_flags dref_count url url_flags)} ], [ 1, 1, 'url ', 1 ], 'vmhd flags 1, and one url that says the frames are in this file');
    is_deeply($f->{stbl}, [qw(stsd stts stsc stsz stco)], 'stbl holds five boxes and no other: no stss, no ctts');
    is_deeply([ @$f{qw(stsd_count entry data_reference width height horizontal vertical frame_count compressor depth)} ],
              [ 1, 'avc1', 1, 32, 16, 0x480000, 0x480000, 1, "\0" x 32, 24 ], 'one avc1 entry: the size shown, 72 dots an inch, a frame a sample, no compressor name, depth 24');
    is_deeply($f->{entry_holds}, [qw(avcC colr pasp)], 'which holds avcC, colr and pasp');
    is_deeply([ @$f{qw(avcc_version profile compatibility length_bytes sps_count pps_count)} ], [ 1, 66, 0xC0, 4, 1, 1 ],
              'avcC: version 1, profile 66, compatibility 0xC0, lengths of 4 bytes, one set of each kind');
    is($f->{level}, $level, 'the level in avcC is the level the file was ended with');
    is(ord(substr $f->{sps}, 3, 1), $level, 'and so is the level inside the sequence parameter set');
    is(StreamReference::sps($f->{sps})->{pic_width_in_mbs_minus1}, 1, 'whose fields are read');
    is(StreamReference::pps($f->{pps})->{pic_init_qp_minus26}, -4, 'and the picture parameter set');
    is_deeply([ @$f{qw(colour_kind primaries transfer matrix_coefficients full_range)} ], [ 'nclx', 1, 1, 1, 0 ], 'colr: nclx, 1, 1, 1 and not full range');
    is_deeply($f->{pasp}, [ 1, 1 ], 'pasp: 1 to 1');
    is_deeply($f->{stts}, [ 1, $count, 1001 ], 'stts: one entry, the count and the rate\'s lower number');
    is_deeply($f->{stsc}, [ 1, 1, $count, 1 ], 'stsc: one entry, chunk 1 holds the count');
    is_deeply([ @$f{qw(one_size count)} ], [ 0, $count ], 'stsz: no common size, the count');
    is(scalar @{ $f->{sizes} }, $count, 'and a length for each frame');
    is_deeply($f->{stco}, [ 1, $f->{mdat_at} + 8 ], 'stco: one entry, where the first frame begins');
    cmp_ok($f->{moov_ends}, '<=', $f->{places}[0], 'moov ends before the first frame begins');
    is($f->{frames_end}, $f->{length}, 'the last frame ends where the file does');
    is($f->{mdat_length}, $f->{length} - $f->{mdat_at}, 'mdat is as long as it says');
    my $wrong = 0;
    for my $n (0 .. $count - 1) {
        my ($length, $unit) = unpack 'N a*', $f->{frames}[$n];
        $wrong++ if $length != length $unit || (ord($unit) & 31) != 5;
    }
    is($wrong, 0, 'every frame is four bytes of length and one IDR slice, with no start code');
    is($taken, $count, 'the count is what was asked');
}

# Memory is fixed when a file is begun: four bytes a frame.
{
    my $frame = $some[0];
    my %asked;
    for my $count (30, 3000) {
        Video::Frames::_allocator_hook(-1);
        my @r = Video::Frames::_file(path('m.mp4'), [ ($frame) x $count ], width => 32, height => 16, plain => 1);
        $asked{$count} = [ Video::Frames::_allocator_bytes(), Video::Frames::_allocator_calls(), Video::Frames::_allocator_live() ];
        Video::Frames::_allocator_restore();
        is($r[0], 0, "a file of $count frames");
    }
    is($asked{3000}[0] - $asked{30}[0], 4 * (3000 - 30), 'the bytes asked for 30 frames and for 3,000 differ by exactly four a frame');
    is($asked{3000}[1], $asked{30}[1], 'in the same number of askings, none of them after the file is begun');
    is($asked{3000}[2], 0, 'and nothing is left held');
}

# The same frames give the same bytes, whatever the day.
{
    my @r = Video::Frames::_file(path('a.mp4'), \@some, width => 32, height => 16);
    sleep 1;
    Video::Frames::_file(path('b.mp4'), \@some, width => 32, height => 16);
    is(Mp4Reference::slurp(path('a.mp4')), Mp4Reference::slurp(path('b.mp4')), 'two files of the same frames written a second apart are the same bytes');
    unlike(Mp4Reference::slurp(path('a.mp4')), qr/Video|Frames|Lavf|udta/, 'and no tool is named in them');
}
unlink path($_) for @{ held() };

# A disk that fails at each system call in turn.
{
    Video::Frames::_filing_hook(-1);
    my @r = Video::Frames::_file(path('ok.mp4'), \@some, width => 32, height => 16);
    my $calls = Video::Frames::_filing_restore();
    is($r[0], 0, 'through the seam a file is written');
    cmp_ok($calls, '>=', 14, "in $calls system calls");
    unlink path('ok.mp4');
    open my $keep, '>', path('kept.txt') or die;
    print {$keep} 'as it was';
    close $keep;
    my ($wrong_answer, $wrong_number, $left) = (0, 0, 0);
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::ENOSPC);
        @r = Video::Frames::_file(path('ok.mp4'), \@some, width => 32, height => 16);
        Video::Frames::_filing_restore();
        $wrong_answer++ if $r[0] != 5;
        $wrong_number++ if $r[1] != Errno::ENOSPC;
        $left++ if "@{ held() }" ne 'kept.txt';
    }
    is($wrong_answer, 0, 'a disk that fails at each of them in turn: the answer is that the file could not be written');
    is($wrong_number, 0, 'why is the system\'s number');
    is($left, 0, 'and the directory holds what it held before');
    is(Video::Frames::_allocator_live(), 0, 'with nothing left held');
    unlink path('kept.txt');
}

# What is at the path is replaced. A link there is replaced and not followed.
{
    my $path = path('there.mp4');
    open my $out, '>', $path or die;
    print {$out} 'what was here';
    close $out;
    my @r = Video::Frames::_file($path, \@some, width => 32, height => 16);
    is($r[0], 0, 'a file at the path');
    is(Mp4Reference::read_file($path)->{count}, 4, 'is replaced');
    SKIP: {
        my $target = path('target.txt');
        open $out, '>', $target or die;
        print {$out} 'not to be touched';
        close $out;
        unlink $path;
        skip 'no links here', 3 unless eval { symlink $target, $path };
        @r = Video::Frames::_file($path, \@some, width => 32, height => 16);
        is($r[0], 0, 'a link at the path');
        ok(!-l $path, 'is replaced');
        is(Mp4Reference::slurp($target), 'not to be touched', 'and not followed');
    }
    unlink path($_) for @{ held() };
}

# PATH.writing already there.
{
    my $path = path('w.mp4');
    for my $taken ("$path.writing", "$path.writing.1") {
        open my $out, '>', $taken or die;
        print {$out} 'another writer';
        close $out;
    }
    my @r = Video::Frames::_file($path, \@some, width => 32, height => 16);
    is($r[0], 0, 'where PATH.writing and PATH.writing.1 are taken the next name is used');
    is(Mp4Reference::slurp("$path.writing"), 'another writer', 'and the other files are as they were');
    is_deeply(held(), [ 'w.mp4', 'w.mp4.writing', 'w.mp4.writing.1' ], 'with nothing else left behind');
    for my $n (2 .. 99) {
        open my $out, '>', "$path.writing.$n" or die;
        close $out;
    }
    @r = Video::Frames::_file($path, \@some, width => 32, height => 16, quality => 20);
    is($r[0], 5, 'where every one of the hundred names is taken the file cannot be written');
    is($r[1], Errno::EEXIST, 'for the system\'s reason');
    unlink path($_) for @{ held() };
}

# The count is a promise.
{
    my @r = Video::Frames::_file(path('short.mp4'), [ @some[ 0 .. 2 ] ], width => 32, height => 16, frames => 4);
    is($r[0], 1, 'a file ended one frame short is refused');
    is_deeply(held(), [], 'and no file is left');
    @r = Video::Frames::_file(path('over.mp4'), [ @some, $some[0] ], width => 32, height => 16, frames => 4);
    is($r[0], 1, 'a frame past the count is refused');
    is_deeply(held(), [], 'and no file is left');
    @r = Video::Frames::_file(path('no', 'such', 'place.mp4'), \@some, width => 32, height => 16);
    is($r[0], 5, 'a path in no directory cannot be written');
    is($r[1], Errno::ENOENT, 'for the system\'s reason');
}

# Memory that runs out at each asking.
{
    Video::Frames::_allocator_hook(-1);
    Video::Frames::_file(path('mem.mp4'), \@some, width => 32, height => 16);
    my $askings = Video::Frames::_allocator_calls();
    my ($wrong, $held, $files) = (0, 0, 0);
    for my $n (0 .. $askings - 1) {
        unlink path('mem.mp4');
        Video::Frames::_allocator_hook($n);
        my @r = Video::Frames::_file(path('mem.mp4'), \@some, width => 32, height => 16);
        $wrong++ if $r[0] != 2;
        $held++ if Video::Frames::_allocator_live();
        $files++ if @{ held() };
    }
    Video::Frames::_allocator_restore();
    is($wrong, 0, "memory that runs out at each of the $askings askings is an answer");
    is($held, 0, 'nothing is left held');
    is($files, 0, 'and no file is left');
}

done_testing;
