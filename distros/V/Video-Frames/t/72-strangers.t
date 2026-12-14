#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames qw(writer meta);

# Files that lie. Every file here was a whole MP4 until one byte of its
# index was changed, or it was cut short. What reads the metadata of any
# MP4 and what amends one are each handed every one of them: each answers
# or refuses, and what the amender writes is itself a file that is read.

eval { alarm 600 };

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(frames.pl meta-reference.pl mp4-build.pl samples-reference.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub slurp { my ($p) = @_; open my $in, '<:raw', $p or die "cannot read $p: $!"; local $/; return scalar <$in> }

# The whole files: one of this module's with everything, those Apple's
# writer made, and one made by hand in the older forms.
my @some = map { TestFrames::frame($_, 16, 16) } qw(discs bars noise-24 blend);
my %whole;
{
    my $video = writer(path('own.mp4'), width => 16, height => 16, frames => 8, frame_data => 8, meta => {
        title => 'Tulip', artist => "Caf\x{E9}", season => 3, track => [ 3, 12 ], cover => [ MetaReference::png('one'), MetaReference::jpeg('two') ],
        own => { 'com.apple.iTunes' => { SEED => 'tulip' } }, unknown => [ { code => "\xA9xyz", type => 1, value => '+51/' } ],
        keys => { 'org.example.seed' => 'tulip', 'org.example.ratio' => { type => 23, value => "\x3F\xC0\0\0" } },
        made => 9_000_000_000, language => 'fra', track_name => 'Tulips', rotation => 90, xmp => '<x:xmpmeta/>',
        chapters => [ { frame => 0, title => 'Opening' }, { frame => 4, title => 'Return' } ] });
    $video->frame($some[ $_ % 4 ], "data $_") for 0 .. 7;
    $video->end;
    $whole{'own.mp4'} = slurp(path('own.mp4'));
    $whole{$_} = slurp(File::Spec->catfile($here, 'data', 'outside', $_)) for qw(apple-itunes.m4v apple-front.m4v apple-keys.mov apple-udta.mov apple-3gpp.mp4 apple-head.mov);
    my @samples = map { "sample $_ " x 2 } 1 .. 12;
    $whole{'older.mp4'} = Mp4Build::tracked(
        tracks => [ { samples => \@samples, chunks => [ 4, 8 ], after_tkhd => Mp4Build::names_chapters(2), stts => pack('N N N N', 0, 1, 12, 50) },
                    { kind => 'text', samples => [ map { Mp4Build::title($_) } 'First', 'Second' ], chunks => [2], stts => pack('N N N N', 0, 1, 2, 300) },
                    { kind => 'soun', samples => [ map { "s$_" } 1 .. 9 ], chunks => [ 3, 3, 3 ], wide => 1 } ],
        moov => [ Mp4Build::box('meta', Mp4Build::hdlr('mdta'), Mp4Build::box('keys', pack('N N', 0, 1), Mp4Build::box('mdta', 'a.key')),
                                Mp4Build::box('ilst', pack('N N', 28, 1) . Mp4Build::data(1, 'kept'))),
                  Mp4Build::box('udta', Mp4Build::meta(items => [ Mp4Build::text("\xA9nam", 'first'), Mp4Build::own('s', 'n', 'v'), Mp4Build::box('covr', Mp4Build::data(13, 'JPEG')) ], bare => 1),
                                Mp4Build::classic("\xA9cmt", 'in udta'), Mp4Build::third(dscp => "\xFE\xFF\0d\0\0"), Mp4Build::box('yrrc', pack('N n', 0, 2026)),
                                Mp4Build::chapter_list([ 0, 'First' ], [ 5_000_000, 'Second' ]), Mp4Build::box('XMP_', '<x/>'), "\0\0\0\0") ],
        after => Mp4Build::box('uuid', pack('H*', 'be7acfcb97a942e89c71999491e3afac'), '<x:xmpmeta/>'));
}

# Where the samples of a file lie that are inside a box of frames, and
# what they are: by the Perl reader of indexes, where it can read them.
sub in_frames {
    my ($file) = @_;
    my $bytes = slurp($file);
    my (@mdat, $at);
    $at = 0;
    while ($at + 8 <= length $bytes) {
        my ($length, $name) = unpack 'N a4', substr $bytes, $at, 8;
        last if $length < 8 || $at + $length > length $bytes;
        push @mdat, [ $at + 8, $at + $length ] if $name eq 'mdat';
        $at += $length;
    }
    # The reader in Perl is asked what a damaged index still says, and
    # what it says of the missing parts on the way is not wanted here.
    local $SIG{__WARN__} = sub { };
    my $tracks = eval { SamplesReference::tracks($file) } or return;
    return ($tracks, \@mdat);
}

my $seed = 14_122_026;
TestFrames::seeded($seed);
note("the damage is drawn from the seed $seed");

my (%count, $wrong_samples, $compared, $not_read, $left);
($wrong_samples, $compared, $not_read, $left) = (0, 0, 0, 0);
my @change = (MetaReference::text(title => 'Amended'), MetaReference::key('org.example.amended', 'yes'), MetaReference::head(changed => 5), MetaReference::xmp('<new/>'));
sub tried {
    my ($bytes, $chapters) = @_;
    my $file = Mp4Build::written(path('damaged.mp4'), $bytes);
    unlink path('out.mp4');
    my $said = eval { meta($file) };
    $count{ $said ? 'read' : 'refused' }++;
    my @items = (@change, $chapters ? MetaReference::chapter(0, 'New', 600) : ());
    my @r = Video::Frames::_amend($file, path('out.mp4'), \@items, $chapters > 1 ? 1 : 0);
    $count{"amend $r[0]"}++;
    if ($r[0]) {
        $left++ if -e path('out.mp4');
        return;
    }
    $not_read++ unless eval { meta(path('out.mp4')); 1 };
    my ($before, $mdat) = in_frames($file) or return;
    my ($after) = in_frames(path('out.mp4')) or return;
    for my $t (0 .. $#$before) {
        my ($old, $new) = ($before->[$t], $after->[$t]) ;
        next unless $new && @{ $old->{samples} } == @{ $new->{samples} } && @{ $old->{samples} } <= 64;
        # A sample is held to what it was where the whole of it lay
        # inside a box of frames, which is copied. One that a damaged
        # index makes run on into the index itself is not a sample of
        # anything.
        my ($whole, $written) = (slurp($file), slurp(path('out.mp4')));
        for my $s (0 .. $#{ $old->{samples} }) {
            next unless defined $old->{samples}[$s] && length $old->{samples}[$s];
            my $inside = grep { my $at = index($whole, $old->{samples}[$s], $_->[0]); $at >= 0 && $at + length($old->{samples}[$s]) <= $_->[1] } @$mdat;
            next unless $inside && length($old->{samples}[$s]) >= 8;
            # The titles of chapters that are replaced are not kept, by
            # the amender's own rule.
            next if $chapters && $old->{samples}[$s] =~ /encd\0\0\x01\0\z/;
            $compared++;
            $wrong_samples++ if index($written, $old->{samples}[$s]) < 0;
        }
    }
}

# One byte of the index changed, at places and to values that are drawn.
for my $name (sort keys %whole) {
    my $bytes = $whole{$name};
    my $at = index($bytes, 'moov') - 4;
    my $length = unpack 'N', substr $bytes, $at, 4;
    for my $n (1 .. 400) {
        my $place = $at + TestFrames::drawn() % $length;
        my $was = ord substr $bytes, $place, 1;
        my @to = (0, 255, $was ^ 0x80, ($was + 1) & 255, ($was - 1) & 255, TestFrames::drawn() & 255);
        my $damaged = $bytes;
        substr($damaged, $place, 1) = chr $to[ TestFrames::drawn() % @to ];
        tried($damaged, $n % 3);
    }
}
# And each cut short, at lengths that are drawn.
for my $name (sort keys %whole) {
    for my $n (1 .. 40) {
        tried(substr($whole{$name}, 0, TestFrames::drawn() % length $whole{$name}), $n % 3);
    }
}

my $files = 0;
$files += $count{$_} // 0 for qw(read refused);
is($files, 8 * 440, "$files damaged files were each handed to meta and to amend, and each call came back");
cmp_ok($count{read} // 0, '>', 2000, "meta read $count{read} of them and refused " . ($count{refused} // 0) . ' in words');
cmp_ok($count{'amend 0'} // 0, '>', 1500, "amend wrote a new file for $count{'amend 0'} of them, and refused " . ($count{'amend 3'} // 0) . ' as files it does not amend and ' . ($count{'amend 1'} // 0) . ' as chapters it could not place');
is(join(' ', sort grep { /^amend [^013]/ } keys %count), '', 'and gave no other answer');
is($not_read, 0, 'every file it wrote is a file that meta reads');
is($left, 0, 'and where it refused, it wrote nothing');
cmp_ok($compared, '>', 5000, "$compared samples that lay in a box of frames were looked for in the files it wrote");
is($wrong_samples, 0, 'and every one of them is there, byte for byte');

done_testing;
