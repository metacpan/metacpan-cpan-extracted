#!perl
use 5.010;
use strict;
use warnings;
use utf8;
use Test::More;
use File::Basename ();
use File::Copy ();
use File::Spec ();
use File::Temp ();
use Video::Frames qw(writer reader meta amend);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl frames.pl meta-reference.pl mp4-build.pl samples-reference.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub held { opendir my $d, $dir or die; return [ sort grep { !/^\.\.?$/ } readdir $d ] }
my $outside = File::Spec->catfile($here, 'data', 'outside');

my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
my %size = (width => 32, height => 16);
sub written {
    my ($name, $meta) = @_;
    my $video = writer(path($name), %size, frames => 12, meta => $meta);
    $video->frame($some[ $_ % 4 ]) for 0 .. 11;
    $video->end;
    return path($name);
}

my ($png, $jpeg) = (MetaReference::png('one'), MetaReference::jpeg('two'));
my %all = (
    title => 'Tulip 🌷', artist => 'Café', comment => 'a comment', season => 3, track => [ 3, 12 ], cover => [ $png, $jpeg ],
    own => { 'com.apple.iTunes' => { SEED => 'tulip' }, 'org.example' => { a => 'b' } },
    unknown => [ { code => "\xA9xyz", type => 1, value => '+51/', in => 'ilst' } ],
    keys => { 'org.example.seed' => 'tulip', 'org.example.ratio' => { type => 23, value => "\x3F\xC0\0\0", number => 1.5 } },
    made => 1_797_120_000, changed => 1_797_120_060, language => 'fra', track_name => 'Tulipes', rotation => 90,
    xmp => '<x:xmpmeta/>',
    chapters => [ { frame => 0, at => [ 0, 30 ], title => 'Opening' }, { frame => 6, at => [ 6, 30 ], title => 'Return' } ],
);

# The same hash that goes into writer goes into amend, and comes out the
# same.
{
    my $plain = written('plain.mp4', undef);
    my $with = written('with.mp4', \%all);
    my $about = amend($plain, %all, to => path('amended.mp4'));
    is_deeply($about, { bytes => -s $with }, 'a plain file is amended with a hash of everything, and the new file is as long as the one written with it');
    is(Mp4Reference::slurp(path('amended.mp4')), Mp4Reference::slurp($with), 'and is that file, byte for byte');
    is_deeply(meta(path('amended.mp4')), \%all, 'and the hash comes out the same');
    is_deeply(meta($plain), {}, 'the plain file is as it was');
    is_deeply(amend($with, %{ meta($with) }, to => path('same.mp4')), { bytes => -s $with }, 'a file amended with what meta gave of it');
    is(Mp4Reference::slurp(path('same.mp4')), Mp4Reference::slurp($with), 'is the same bytes');
}

# Set what is named, remove what is undef, keep the rest.
{
    my $file = written('file.mp4', \%all);
    amend($file, title => 'Holiday', cover => undef, comment => undef, season => 4, own => { 'org.example' => { a => undef, c => 'd' } }, keys => { 'org.example.seed' => undef, 'org.example.new' => 'yes' },
          unknown => [ { code => "\xA9xyz" }, { code => 'abcd', type => 0, value => "\1\2" } ], made => undef, language => 'deu', rotation => undef, xmp => undef, chapters => [ { frame => 0, title => 'All of it' } ]);
    my %want = (%all, title => 'Holiday', season => 4, own => { 'com.apple.iTunes' => { SEED => 'tulip' }, 'org.example' => { c => 'd' } },
                keys => { 'org.example.ratio' => $all{keys}{'org.example.ratio'}, 'org.example.new' => 'yes' }, unknown => [ { code => 'abcd', type => 0, value => "\1\2", in => 'ilst' } ],
                language => 'deu', chapters => [ { frame => 0, at => [ 0, 30 ], title => 'All of it' } ]);
    delete @want{qw(cover comment made rotation xmp)};
    is_deeply(meta($file), \%want, 'what is named is set, what is undef is removed, and the rest is kept, in the file\'s own place');
    is_deeply(held(), [qw(amended.mp4 file.mp4 plain.mp4 same.mp4 with.mp4)], 'with nothing left beside it');
    is_deeply([ map { reader($file)->frame($_) } 0, 11 ], [ map { reader(path('plain.mp4'))->frame($_) } 0, 11 ], 'and its frames read back as they do from the plain file');
    amend($file, chapters => undef);
    ok(!exists meta($file)->{chapters}, 'chapters that are undef are removed');
    amend($file, chapters => [ { at => [ 1, 5 ], title => 'by a time' }, { at => [ 0, 1 ], title => 'the start' } ]);
    is_deeply(meta($file)->{chapters}, [ { frame => 0, at => [ 0, 30 ], title => 'the start' }, { frame => 6, at => [ 6, 30 ], title => 'by a time' } ], 'and chapters set by their times are at the frames of those times');
    amend($file, title => 'first', title => 'last');
    is(meta($file)->{title}, 'last', 'a name given twice is taken as a hash would take it, the last one standing');
}

# clear, and to.
{
    my $file = written('full.mp4', \%all);
    my $was = Mp4Reference::slurp($file);
    my $about = amend($file, clear => 1, to => path('bare.mp4'));
    is_deeply([ meta(path('bare.mp4')), Mp4Reference::slurp($file) eq $was ], [ {}, 1 ], 'cleared to another path, the new file says nothing and the first is as it was');
    is($about->{bytes}, -s path('bare.mp4'), 'and is as long as it was said to be');
    is_deeply([ map { reader(path('bare.mp4'))->frame($_) } 0 .. 11 ], [ map { reader($file)->frame($_) } 0 .. 11 ], 'every frame reads back as it did');
    amend($file, clear => 1, artist => 'Only this', to => undef);
    is_deeply(meta($file), { artist => 'Only this' }, 'cleared and given one thing, in its own place, it has that one');
    amend($file, clear => 0, title => 'And this');
    is_deeply(meta($file), { artist => 'Only this', title => 'And this' }, 'and clear that is false clears nothing');
    is_deeply(amend($file), { bytes => -s $file }, 'amended with nothing at all, a file is as long as it was');
}

# A file of Apple's writing, and one of two tracks.
{
    my $from = File::Spec->catfile($outside, 'apple-itunes.m4v');
    my $before = meta($from);
    amend($from, title => 'Amended', keys => { 'org.example.amended' => 'yes' }, rotation => 90, chapters => [ { frame => 0, title => 'Start' }, { frame => 2, title => 'Later' } ], to => path('apple.m4v'));
    my $after = meta(path('apple.m4v'));
    is_deeply([ @$after{qw(title artist comment tempo track cover)} ], [ 'Amended', @$before{qw(artist comment tempo track cover)} ], "Apple's file is given a new title, and keeps the tags it had");
    is_deeply([ $after->{keys}, $after->{rotation}, [ map { [ @$_{qw(frame title)} ] } @{ $after->{chapters} } ] ], [ { 'org.example.amended' => 'yes' }, 90, [ [ 0, 'Start' ], [ 2, 'Later' ] ] ],
              'and has the key, the quarter turn and the two chapters at their frames');
    is_deeply([ map { reader(path('apple.m4v'))->frame($_) } 0 .. 3 ], [ map { reader($from)->frame($_) } 0 .. 3 ], 'every frame reads back as it did');
    is(reader(path('apple.m4v'))->info->{rotation}, 90, 'and its reader says the rotation');
    my @samples = map { "sample $_ " x 3 } 1 .. 20;
    my @sound = map { "s$_" } 1 .. 30;
    my $two = Mp4Build::written(path('two.mp4'), Mp4Build::tracked(tracks => [ { kind => 'soun', samples => \@sound, chunks => [ 10, 10, 10 ] }, { samples => \@samples, chunks => [ 5, 15 ] } ]));
    amend($two, title => 'Two tracks', track_name => 'The picture', made => time);
    is_deeply([ map { $_->{samples} } @{ SamplesReference::tracks($two) } ], [ \@sound, \@samples ], 'a file of two tracks, of no kind read here, is amended with every sample where its index says');
    is_deeply([ @{ meta($two) }{qw(title track_name)} ], [ 'Two tracks', 'The picture' ], 'and says what it was given');
}

# A reader that holds a file, and the file amended.
SKIP: {
    skip 'a file that is held open is not replaced here', 2 if $^O eq 'MSWin32';
    my $file = written('held.mp4', { title => 'before' });
    my $back = reader($file);
    amend($file, title => 'after');
    is_deeply([ $back->meta->{title}, meta($file)->{title} ], [ 'before', 'after' ], 'a reader gives what its file said when it was opened, and the path gives what the file says now');
    is($back->frame(0), reader($file)->frame(0), 'and both give the same frame');
}

done_testing;
