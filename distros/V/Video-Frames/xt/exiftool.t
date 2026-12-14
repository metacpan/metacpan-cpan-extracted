#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Video::Frames;

# A second reader of metadata from outside: Image::ExifTool, which is not
# asked for by this dist and is used here only where it is installed. It
# reads what the reader of macOS does not show: XMP in a box of its own,
# and the list of chapters in udta.

plan skip_all => 'Image::ExifTool is not installed' unless eval { require Image::ExifTool; 1 };
plan skip_all => 'run from the dist\'s own directory' unless -f 't/frames.pl';

require './t/frames.pl';
require './t/meta-reference.pl';

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

# Every tag ExifTool finds in a file, by group and name, as it holds them.
sub said {
    my ($file) = @_;
    my $tool = Image::ExifTool->new;
    $tool->Options(Duplicates => 1, Unknown => 1, Charset => 'UTF8');
    my $info = $tool->ImageInfo($file);
    my %said;
    for my $tag (keys %$info) {
        my $group = $tool->GetGroup($tag, 1);
        (my $name = $tag) =~ s/ \(\d+\)\z//;
        $said{"$group:$name"} = $info->{$tag};
    }
    return \%said;
}

my @some = map { TestFrames::frame($_, 64, 48) } qw(discs bars noise-24 blend);
my %size = (width => 64, height => 48);

# XMP.
{
    my $packet = qq{<?xpacket begin="\xEF\xBB\xBF" id="W5M0MpCehiHzreSzNTczkc9d"?>\n<x:xmpmeta xmlns:x="adobe:ns:meta/">\n<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\n}
               . qq{<rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:CreatorTool="a test">}
               . qq{<dc:title><rdf:Alt><rdf:li xml:lang="x-default">Tulip in XMP</rdf:li></rdf:Alt></dc:title></rdf:Description>\n</rdf:RDF>\n</x:xmpmeta>\n<?xpacket end="w"?>};
    my @r = Video::Frames::_file_with(path('xmp.mp4'), \@some, [ MetaReference::xmp($packet) ], %size);
    my $said = said(path('xmp.mp4'));
    is($r[0], 0, 'a file with a packet of XMP is written');
    is($said->{'XMP-dc:Title'}, 'Tulip in XMP', 'ExifTool reads the title out of the packet');
    is($said->{'XMP-xmp:CreatorTool'}, 'a test', 'and the tool it names');
    is_deeply([ @$said{qw(File:FileType System:FileSize)} ], [ 'MP4', $said->{'System:FileSize'} ], 'in a file it takes for an MP4');
    ok(!exists $said->{'ExifTool:Warning'} && !exists $said->{'ExifTool:Error'}, 'with no warning and no error') or diag(explain [ @$said{qw(ExifTool:Warning ExifTool:Error)} ]);
}

# Tags, keys and the header's fields, by a second reader.
{
    my $day = 1_797_120_000;
    my @all = (MetaReference::text(title => 'Tulip'), MetaReference::text(artist => "Caf\xC3\xA9"), MetaReference::text(comment => 'a comment'), MetaReference::text(description => 'described'),
               MetaReference::pair(track => 3, 12), MetaReference::number(tempo => 120), MetaReference::cover(MetaReference::png('picture')),
               MetaReference::own('com.apple.iTunes', 'SEED', 'tulip'),
               MetaReference::key('com.apple.quicktime.location.ISO6709', '+51.5074-000.1278/'), MetaReference::key('org.example.seed', 'tulip'),
               MetaReference::head(made => $day + 24_107 * 86_400), MetaReference::head(language => 'fra'), MetaReference::head(track_name => 'Tulips'), MetaReference::head(rotation => 90));
    my @r = Video::Frames::_file_with(path('all.mp4'), \@some, \@all, %size);
    my $said = said(path('all.mp4'));
    is($r[0], 0, 'a file with tags, keys and the header\'s fields is written');
    is_deeply([ @$said{qw(ItemList:Title ItemList:Artist ItemList:Comment ItemList:Description ItemList:TrackNumber ItemList:BeatsPerMinute)} ],
              [ 'Tulip', "Caf\xC3\xA9", 'a comment', 'described', '3 of 12', 120 ], 'ExifTool reads the tags of the list');
    like(ref $said->{'ItemList:CoverArt'} ? ${ $said->{'ItemList:CoverArt'} } : '', qr/\A\x89PNG/, 'the cover, as a PNG');
    is($said->{'iTunes:SEED'}, 'tulip', 'an own name, in its space');
    like($said->{'Keys:GPSCoordinates'} // '', qr/\A51 deg 30.*N, 0 deg 7.*W\z/, 'the place of a key, which it reads as a place');
    is($said->{'Keys:Seed'} // $said->{'Keys:org.example.seed'} // $said->{'Keys:OrgExampleSeed'}, 'tulip', 'a key of the test\'s own');
    like($said->{'QuickTime:CreateDate'} // '', qr/\A2026:12:13 00:00:00/, 'the day the file was made');
    is($said->{'Track1:MediaLanguageCode'}, 'fra', 'the language of the track');
    is($said->{'Track1:HandlerDescription'}, 'Tulips', 'the name of the track');
    is($said->{'Composite:Rotation'}, 90, 'and a quarter turn');
    ok(!exists $said->{'ExifTool:Warning'} && !exists $said->{'ExifTool:Error'}, 'with no warning and no error') or diag(explain [ @$said{qw(ExifTool:Warning ExifTool:Error)} ]);
}

# Chapters: the list of udta, which the reader of macOS does not show.
{
    my @frames = map { $some[ $_ % 4 ] } 0 .. 59;
    my @chapters = (MetaReference::chapter(0, 'Opening'), MetaReference::chapter(20, "Middle, caf\xC3\xA9"), MetaReference::chapter(45, 'Return'));
    my @r = Video::Frames::_file_with(path('chapters.mp4'), \@frames, \@chapters, %size);
    my $tool = Image::ExifTool->new;
    $tool->Options(Charset => 'UTF8', List => 1);
    my $info = $tool->ImageInfo(path('chapters.mp4'));
    is($r[0], 0, 'a file with three chapters is written');
    is_deeply($info->{ChapterList}, [ '[0:00:00.000] Opening', "[0:00:00.667] Middle, caf\xC3\xA9", '[0:00:01.500] Return' ], 'ExifTool reads the list: each start and each title');
    is($info->{ChapterListTrackID}, 2, 'and that track 2 is named as the track of chapters');
    ok(!exists $info->{Error}, 'with no error');
}

done_testing;
