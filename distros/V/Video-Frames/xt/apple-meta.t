#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Video::Frames;

# A reader of metadata from outside: the reader of macOS, through a small
# Swift tool that needs nothing installed. What it says of a file this
# dist wrote is held to what the file was given. It never saw this code.

plan skip_all => 'this is for macOS, whose reader it asks' unless $^O eq 'darwin';
plan skip_all => 'run from the dist\'s own directory, with its tools' unless -f 'tools/apple-meta.swift' && -f 't/frames.pl';
chomp(my $swiftc = `which swiftc 2>/dev/null`);
plan skip_all => 'there is no swiftc here' unless $swiftc;

require './t/frames.pl';
require './t/meta-reference.pl';

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub slurp { my ($p) = @_; open my $in, '<:raw', $p or die "cannot read $p: $!"; local $/; return scalar <$in> }

for my $tool (qw(apple-meta apple-frames)) {
    my $log = `"$swiftc" -O -o "$dir/$tool" tools/$tool.swift 2>&1`;
    is($?, 0, "tools/$tool.swift compiles") or BAIL_OUT($log);
}

# What Apple's reader says of a file: its lines, each a list of fields,
# with what was given as hex made bytes again.
sub apple_says {
    my ($file) = @_;
    my @lines = map { [ split /\t/ ] } split /\n/, `"$dir/apple-meta" "$file" 2>/dev/null`;
    my %said = (items => {}, ended => $?);
    for my $line (@lines) {
        my ($what, @rest) = @$line;
        if ($what eq 'item') {
            my ($format, $key, $type, $value) = @rest;
            $_ = $_ eq '-' ? '' : pack 'H*', $_ for $key, $value;
            $type =~ s/^com\.apple\.metadata\.datatype\.//;
            push @{ $said{items}{$key} }, [ $type, $value ];
            $said{formats}{$format}++;
        } elsif ($what eq 'chapter') {
            push @{ $said{chapters} }, [ @rest[ 0, 1 ], $rest[2] eq '-' ? '' : pack 'H*', $rest[2] ];
        } else {
            $said{$what} = \@rest;
        }
    }
    return \%said;
}

sub apple_frames {
    my ($file) = @_;
    my $said = `"$dir/apple-frames" "$file" "$dir/out.yuv" 2>/dev/null`;
    return ($said, $? == 0 ? slurp("$dir/out.yuv") : '');
}

my @some = map { TestFrames::frame($_, 64, 48) } qw(discs bars noise-24 blend);
my %size = (width => 64, height => 48);
Video::Frames::_file(path('plain.mp4'), \@some, %size);
my ($plain_said, $plain_planes) = apple_frames(path('plain.mp4'));

# Tags: every one of text, each number, both pairs, covers of each kind,
# an unknown code and an own name.
{
    my @text = map { MetaReference::text($_->[0], "the $_->[0] of it, caf\xC3\xA9 \xF0\x9F\x8C\xB7") } @MetaReference::TEXT;
    my ($png, $jpeg) = (MetaReference::png('one' x 50), MetaReference::jpeg('two' x 70));
    my @all = (
        @text,
        MetaReference::number(season => 3), MetaReference::number(episode => 70000), MetaReference::number(tempo => 120),
        MetaReference::number(compilation => 1), MetaReference::number(media_kind => 9),
        MetaReference::pair(track => 3, 12), MetaReference::pair(disc => 1, 2),
        MetaReference::cover($png), MetaReference::cover($jpeg),
        MetaReference::code("\xA9xyz", 1, '+51.5074-000.1278/'), MetaReference::own('com.apple.iTunes', 'SEED', 'tulip'),
    );
    my @r = Video::Frames::_file_with(path('tags.mp4'), \@some, \@all, %size);
    is($r[0], 0, 'a file with every tag is written');
    my $said = apple_says(path('tags.mp4'));
    is($said->{ended}, 0, "Apple's reader opens it");
    is_deeply([ sort keys %{ $said->{formats} } ], ['com.apple.itunes'], 'and finds its metadata in the one form, that of iTunes');
    my $wrong = 0;
    for my $n (0 .. $#text) {
        my $got = $said->{items}{ $MetaReference::TEXT[$n][1] };
        $wrong++ unless $got && @$got == 1 && $got->[0][0] eq 'UTF-8' && $got->[0][1] eq $text[$n]{bytes};
    }
    is($wrong, 0, 'every one of the ' . scalar(@text) . ' tags of text comes back under its code, as the same UTF-8');
    is_deeply($said->{items}{tvsn}, [ [ 'int32', '3' ] ], 'a season');
    is_deeply($said->{items}{tves}, [ [ 'int32', '70000' ] ], 'an episode');
    is_deeply($said->{items}{tmpo}, [ [ 'int16', '120' ] ], 'a tempo');
    is_deeply($said->{items}{cpil}, [ [ 'int8', '1' ] ], 'a compilation');
    is_deeply($said->{items}{stik}, [ [ 'int8', '9' ] ], 'a kind');
    is_deeply($said->{items}{trkn}, [ [ 'raw-data', pack 'n4', 0, 3, 12, 0 ] ], 'a track and how many');
    is_deeply($said->{items}{disk}, [ [ 'raw-data', pack 'n3', 0, 1, 2 ] ], 'a disc and how many');
    is_deeply($said->{items}{covr}, [ [ 'PNG', $png ], [ 'JPEG', $jpeg ] ], 'two covers, each of its kind, with the same bytes');
    is_deeply($said->{items}{"\xA9xyz"}, [ [ 'UTF-8', '+51.5074-000.1278/' ] ], 'a code that is in no table here');
    is_deeply($said->{items}{'com.apple.iTunes.SEED'}, [ [ 'UTF-8', 'tulip' ] ], 'and an own name, under its space and its name');
    is(scalar(map { @$_ } values %{ $said->{items} }), @all, 'which is everything the file was given, and nothing more');
    my ($tags_said, $tags_planes) = apple_frames(path('tags.mp4'));
    is($tags_said, $plain_said, "Apple's reader says the same size, count and rate of the file with tags");
    ok(length $plain_planes && $tags_planes eq $plain_planes, 'and gives its frames exactly as it gives those of the file without');
}

# The header's own fields: the day, the language, and each rotation.
{
    my $day = 1_797_120_000;
    my $since_1904 = $day + 24_107 * 86_400;
    my @r = Video::Frames::_file_with(path('head.mp4'), \@some, [ MetaReference::head(made => $since_1904), MetaReference::head(changed => $since_1904 + 60),
                                                                  MetaReference::head(language => 'fra'), MetaReference::head(track_name => 'Tulips') ], %size);
    my $said = apple_says(path('head.mp4'));
    is_deeply([ $r[0], $said->{ended} ], [ 0, 0 ], "a file with times, a language and a name for its track is written, and Apple's reader opens it");
    is_deeply($said->{made}, [$day], 'it says the file was made at the second it was given, counted from the epoch');
    is_deeply($said->{language}, ['fra'], 'and the language of its track');
    is_deeply($said->{transform}, [ 1, 0, 0, 1, 0, 0 ], 'with no turn');
    my ($head_said, $head_planes) = apple_frames(path('head.mp4'));
    ok($head_said eq $plain_said && $head_planes eq $plain_planes, 'and its frames are given exactly');
    my %turned = (90 => [ 0, 1, -1, 0, 48, 0 ], 180 => [ -1, 0, 0, -1, 64, 48 ], 270 => [ 0, -1, 1, 0, 0, 64 ]);
    for my $rotation (90, 180, 270) {
        Video::Frames::_file_with(path('turned.mp4'), \@some, [ MetaReference::head(rotation => $rotation) ], %size);
        $said = apple_says(path('turned.mp4'));
        is_deeply($said->{transform}, $turned{$rotation}, "a rotation of $rotation: Apple's reader gives the transform that turns the picture that way and brings it back into view");
        is_deeply($said->{size}, [ 64, 48 ], 'with the size the frames are coded at');
        my ($turned_said, $turned_planes) = apple_frames(path('turned.mp4'));
        ok($turned_planes eq $plain_planes, 'and the frames as they are stored');
    }
    # A time that needs 64 bits: all three boxes at version 1.
    my $far = 2**32 + 86_400;
    Video::Frames::_file_with(path('wide.mp4'), \@some, [ MetaReference::head(made => $far) ], %size);
    $said = apple_says(path('wide.mp4'));
    is_deeply($said->{made}, [ $far - 24_107 * 86_400 ], "a time past 32 bits, in boxes of version 1: Apple's reader says the same second, in February 2040");
    my ($wide_said, $wide_planes) = apple_frames(path('wide.mp4'));
    ok($wide_said eq $plain_said && $wide_planes eq $plain_planes, 'and gives the frames of such a file exactly');
}

# QuickTime keys.
{
    my @keys = (MetaReference::key('com.apple.quicktime.title', 'Tulip'), MetaReference::key('com.apple.quicktime.location.ISO6709', '+51.5074-000.1278/'),
                MetaReference::key('org.example.seed', "tulip \xF0\x9F\x8C\xB7"), MetaReference::key('com.apple.quicktime.description', 'a description'));
    my @r = Video::Frames::_file_with(path('keys.mp4'), \@some, \@keys, %size);
    my $said = apple_says(path('keys.mp4'));
    is_deeply([ $r[0], $said->{ended} ], [ 0, 0 ], "a file with four keys is written, and Apple's reader opens it");
    is_deeply([ sort keys %{ $said->{formats} } ], ['com.apple.quicktime.mdta'], 'and finds its metadata in the one form, that of QuickTime keys');
    is_deeply($said->{items}{ $_->{name} }, [ [ 'UTF-8', $_->{bytes} ] ], "$_->{name} comes back under its key, as the same text") for @keys;
    is(scalar(map { @$_ } values %{ $said->{items} }), @keys, 'which is every key the file was given, and nothing more');
    my ($keys_said, $keys_planes) = apple_frames(path('keys.mp4'));
    ok($keys_said eq $plain_said && $keys_planes eq $plain_planes, 'and the frames are given exactly');
    # Keys and tags in one file: each form is found.
    Video::Frames::_file_with(path('both.mp4'), \@some, [ @keys, MetaReference::text(title => 'the tag') ], %size);
    $said = apple_says(path('both.mp4'));
    is_deeply([ sort keys %{ $said->{formats} } ], [ 'com.apple.itunes', 'com.apple.quicktime.mdta' ], 'with keys and a tag in one file, both forms are found');
    is_deeply([ $said->{items}{"\xA9nam"}, $said->{items}{'com.apple.quicktime.title'} ], [ [ [ 'UTF-8', 'the tag' ] ], [ [ 'UTF-8', 'Tulip' ] ] ], 'the tag and the key of the same meaning each with its own value');
}

# A packet of XMP between moov and the frames: the file plays as it did.
{
    my @r = Video::Frames::_file_with(path('xmp.mp4'), \@some, [ MetaReference::xmp('<x:xmpmeta xmlns:x="adobe:ns:meta/"/>' . ' ' x 3000) ], %size);
    my $said = apple_says(path('xmp.mp4'));
    is_deeply([ $r[0], $said->{ended} ], [ 0, 0 ], "a file with a packet of XMP is written, and Apple's reader opens it");
    my ($xmp_said, $xmp_planes) = apple_frames(path('xmp.mp4'));
    ok($xmp_said eq $plain_said && $xmp_planes eq $plain_planes, 'and gives every frame exactly, with a box between moov and the frames');
}

# Chapters: the track of titles is what Apple's reader shows.
{
    my @frames = map { $some[ $_ % 4 ] } 0 .. 59;
    Video::Frames::_file(path('long.mp4'), \@frames, %size);
    my ($long_said, $long_planes) = apple_frames(path('long.mp4'));
    for my $rate ([ 30, 1 ], [ 30000, 1001 ]) {
        my @chapters = (MetaReference::chapter(0, 'Opening'), MetaReference::chapter(20, "Middle, caf\xC3\xA9 \xF0\x9F\x8C\xB7"), MetaReference::chapter(45, 'Return'), MetaReference::chapter(59, ''));
        my @r = Video::Frames::_file_with(path('chapters.mp4'), \@frames, \@chapters, %size, rate => $rate);
        my $said = apple_says(path('chapters.mp4'));
        is_deeply([ $r[0], $said->{ended} ], [ 0, 0 ], "a file with four chapters at $rate->[0] over $rate->[1] is written, and Apple's reader opens it");
        is_deeply([ map { [ $_->[0] * $rate->[0] / ($_->[1] * $rate->[1]), $_->[2] ] } @{ $said->{chapters} } ], [ map { [ $_->{number}, $_->{bytes} ] } @chapters ],
                  'it shows every chapter, each at the time of its frame, with its title');
        my ($chapters_said, $chapters_planes) = apple_frames(path('chapters.mp4'));
        ok($chapters_planes eq $long_planes && length $long_planes, 'and gives the frames exactly as it gives those of the file with no chapters');
    }
}

# A frame's data: a unit of user data before each slice, which a decoder
# steps over.
{
    my @data = map { "frame $_: " . ("\0\0\1" x $_) . ('d' x (200 * $_)) } 0 .. 3;
    my @r = Video::Frames::_file_data(path('data.mp4'), \@some, \@data, %size, frame_data => 1000);
    my $said = apple_says(path('data.mp4'));
    is_deeply([ $r[0], $said->{ended} ], [ 0, 0 ], "a file with data on every frame is written, and Apple's reader opens it");
    my ($data_said, $data_planes) = apple_frames(path('data.mp4'));
    ok($data_said eq $plain_said && $data_planes eq $plain_planes, 'and its decoder gives exactly the planes of every frame, as of the file with no data');
}

done_testing;
