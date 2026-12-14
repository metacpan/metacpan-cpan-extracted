#!perl
use 5.010;
use strict;
use warnings;
use utf8;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames qw(writer reader meta);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl stream-reference.pl frames.pl meta-reference.pl mp4-build.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
my $outside = File::Spec->catfile($here, 'data', 'outside');

my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
my %size = (width => 32, height => 16);
sub written {
    my ($name, $meta, %how) = @_;
    my $video = writer(path($name), %size, frames => 12, %how, meta => $meta);
    $video->frame($some[ $_ % 4 ]) for 0 .. 11;
    $video->end;
    return path($name);
}

# One hash with every name of the contract goes in and comes out the same.
my ($png, $jpeg) = (MetaReference::png('one'), MetaReference::jpeg('two'));
my %all = (
    (map { $_->[0] => "the $_->[0]: café, €, 🌷" } grep { !$_->[2] } MetaReference::tags()),
    season => 4_294_967_295, episode => 0, tempo => 120, compilation => 1, media_kind => 9, track => [ 3, 12 ], disc => [ 1, 65535 ],
    cover => [ $png, $jpeg ],
    own => { 'com.apple.iTunes' => { SEED => 'tulip', LOOK => '' }, 'org.example' => { 'naïve' => 'café' } },
    unknown => [ { code => "\xA9xyz", type => 1, value => '+51.5074-000.1278/', in => 'ilst' }, { code => 'rtng', type => 21, value => "\2", number => 2, in => 'ilst' },
                 { code => 'abcd', type => 0, value => '', in => 'ilst' } ],
    keys => { 'com.apple.quicktime.location.ISO6709' => '+51.5074-000.1278/', 'org.example.seed' => 'tulip 🌷', 'org.example.ratio' => { type => 23, value => "\x3F\xC0\0\0", number => 1.5 },
              'org.example.count' => { type => 21, value => "\xFF\xFE", number => -2 }, 'org.example.blob' => { type => 0, value => "\0\1\xFF" } },
    made => 1_797_120_000, changed => 1_797_120_060, language => 'fra', track_name => 'Tulipes, café', rotation => 270,
    xmp => "<x:xmpmeta/>\xFF\0 not text",
    chapters => [ { frame => 0, at => [ 0, 30 ], title => 'Opening' }, { frame => 6, at => [ 6, 30 ], title => 'Middle, café' }, { frame => 11, at => [ 11, 30 ], title => '' } ],
);
{
    my $file = written('all.mp4', \%all);
    is_deeply(meta($file), \%all, 'a hash with every name of the contract goes into writer and comes out of meta the same');
    my $back = reader($file);
    is_deeply($back->meta, \%all, 'and out of the meta of a reader');
    is_deeply($back->info, { width => 32, height => 16, frames => 12, rate => [ 30, 1 ], rotation => 270 }, 'whose info says the rotation');
    my $again = written('again.mp4', meta($file));
    is(Mp4Reference::slurp($again), Mp4Reference::slurp($file), 'what meta gave, handed back to writer, writes the same file');
    isnt(meta($file), meta($file), 'each asking is a hash of the caller\'s own');
    ok(utf8::is_utf8(meta($file)->{title}) && !utf8::is_utf8(meta($file)->{xmp}) && !utf8::is_utf8(meta($file)->{cover}[0]), 'text comes back as characters, and a packet and a cover as bytes');
}

# Text: characters in, the same characters out, however perl holds them.
{
    my $latin = "caf\xE9";
    my $upgraded = $latin;
    utf8::upgrade($upgraded);
    my $a = written('a.mp4', { title => $latin });
    my $b = written('b.mp4', { title => $upgraded });
    is(Mp4Reference::slurp($a), Mp4Reference::slurp($b), 'a string perl holds as bytes and the same characters held as characters write the same file');
    is(meta($a)->{title}, 'café', 'and both are the characters that were meant');
    {
        no warnings 'utf8';
        is(meta(written('c.mp4', { title => "\x{10FFFF}\x{1F337}\x{FFFF}", artist => 12345, album => 1.5 }))->{title}, "\x{10FFFF}\x{1F337}\x{FFFF}", 'characters outside the first plane, and those that are no character, come back equal');
    }
    is_deeply([ @{ meta(path('c.mp4')) }{qw(artist album)} ], [ '12345', '1.5' ], 'a number given as text is the digits it prints as');
    {
        package Video::Frames::Titled;
        use overload '""' => sub { $_[0]{said}++; $_[0]{text} }, fallback => 1;
    }
    my $object = bless { text => 'said by an object', said => 0 }, 'Video::Frames::Titled';
    is(meta(written('o.mp4', { title => $object }))->{title}, 'said by an object', 'an object that turns itself into a string is its string');
    is($object->{said}, 1, 'and is asked for it once');
    is_deeply(meta(written('three.mp4', { cover => [ $png, $jpeg, $png ] }))->{cover}, [ $png, $jpeg, $png ], 'three covers are read as the three that were given, in their order');
    is_deeply(meta(written('u.mp4', { title => undef, cover => undef, own => { s => { n => undef } }, keys => { k => undef }, made => undef, chapters => undef, xmp => undef })), {},
              'a name whose value is undef is a name not given');
    is_deeply(meta(written('e.mp4', {})), {}, 'and an empty hash is no metadata');
    is(Mp4Reference::slurp(path('e.mp4')), Mp4Reference::slurp(written('n.mp4', undef)), 'which writes the file that no hash at all writes');
}

# A hash that is tied, and one whose order is another.
{
    package Video::Frames::Tied;
    require Tie::Hash;
    our @ISA = ('Tie::StdHash');
    our $fetched = 0;
    sub FETCH { $fetched++; $_[0]->SUPER::FETCH($_[1]) }
    package main;
    tie my %tied, 'Video::Frames::Tied';
    %tied = (title => 'Tied', season => 3, keys => { 'a.key' => 'v' });
    is_deeply(meta(written('t.mp4', \%tied)), { title => 'Tied', season => 3, keys => { 'a.key' => 'v' } }, 'a hash that is tied is read as a hash');
    cmp_ok($Video::Frames::Tied::fetched, '>=', 3, 'each of its values fetched');
    my %many = map { ("org.example.k$_" => "v$_") } 1 .. 200;
    my $first = Mp4Reference::slurp(written('k1.mp4', { keys => \%many, own => { s => \%many } }));
    my %other;
    $other{$_} = $many{$_} for reverse sort keys %many;
    is(Mp4Reference::slurp(written('k2.mp4', { own => { s => \%other }, keys => \%other })), $first, 'the same names put into a hash in another order write the same file');
}

# Times: the epoch, before it, and past 32 bits.
{
    for my $time (0, -1, -2_082_844_799, 1, 2_147_483_648, 2_212_122_495, 2_212_122_496, 9_007_199_254_740_992 - 2_082_844_800) {
        is(meta(written('time.mp4', { made => $time }))->{made}, $time, "a time of $time seconds from the epoch is read back to the second");
    }
    my $now = time;
    is(meta(written('now.mp4', { made => $now, changed => $now }))->{changed}, $now, 'and so is the time it is now');
}

# What other writers leave.
{
    my $read = sub { meta(Mp4Build::written(path('made.mp4'), Mp4Build::file(@_))) };
    my $udta = sub { (moov => [ Mp4Build::box('udta', @_) ]) };
    is_deeply($read->($udta->(Mp4Build::meta(items => [ Mp4Build::text("\xA9nam", "caf\xE9"), Mp4Build::text("\xA9nam", 'second'), Mp4Build::box('covr', Mp4Build::data(27, 'BMP')), Mp4Build::own('s', 'n', "\0\1", 0),
                                                         Mp4Build::own('s', 'n', 'again'), Mp4Build::own('s', "caf\xE9", "caf\xC3\xA9"), Mp4Build::box('tvsn', Mp4Build::data(21, 'fives')) ]))),
              { title => "caf\xE9", cover => 'BMP', own => { s => { n => { type => 0, value => "\0\1" }, "caf\xE9" => 'café' } }, unknown => [ { code => 'tvsn', type => 21, value => 'fives', in => 'ilst' } ] },
              'text that is not UTF-8 is its bytes, a name said twice is as it is said first, a cover of another kind is its bytes, and a value that is no text is a hash of its type and bytes');
    ok(!utf8::is_utf8($read->($udta->(Mp4Build::meta(items => [ Mp4Build::text("\xA9nam", "caf\xE9") ])))->{title}), 'and such text is not marked as characters');
    is_deeply($read->($udta->(Mp4Build::third(titl => "third\0"), Mp4Build::classic("\xA9xyz", '+51/'), Mp4Build::third(auth => "An Author\0"))),
              { title => 'third', unknown => [ { code => "\xA9xyz", type => 1, value => '+51/', in => 'udta' }, { code => 'auth', type => 1, value => 'An Author', in => '3gpp' } ] },
              'the older forms are read, and what has no name here says where it was');
    my $key = sub { my ($number, $type, $bytes) = @_; pack('N N', 8 + 16 + length $bytes, $number) . Mp4Build::data($type, $bytes) };
    my $keys = Mp4Build::box('meta', Mp4Build::hdlr('mdta'), Mp4Build::box('keys', pack('N N', 0, 2), Mp4Build::box('mdta', 'a.key'), Mp4Build::box('mdta', "caf\xC3\xA9")),
                             Mp4Build::box('ilst', $key->(1, 22, "\xFF\xFE"), $key->(1, 1, 'again'), $key->(2, 24, pack 'd>', -2.5), $key->(2, 21, 'x' x 5)));
    is_deeply($read->(moov => [$keys]), { keys => { 'a.key' => { type => 22, value => "\xFF\xFE", number => 65534 }, 'café' => { type => 24, value => pack('d>', -2.5), number => -2.5 } } },
              'keys: a number with no sign, a float of eight bytes, and a key said twice, which is as it is said first');
    is_deeply($read->(moov => [ Mp4Build::box('meta', Mp4Build::hdlr('mdta'), Mp4Build::box('keys', pack('N N', 0, 1), Mp4Build::box('mdta', 'k')),
                                              Mp4Build::box('ilst', $key->(1, 21, pack 'N N', 0xFFFFFFFE, 0xD5FA0E00))) ])->{keys}{k}{number}, -5_000_000_000, 'a number of eight bytes with a sign');
    is_deeply($read->(moov => [ Mp4Build::box('meta', Mp4Build::hdlr('mdta'), Mp4Build::box('keys', pack('N N', 0, 1), Mp4Build::box('mdta', 'k')), Mp4Build::box('ilst', $key->(1, 21, 'xxxxx'))) ]),
              { keys => { k => { type => 21, value => 'xxxxx' } } }, 'and one of five bytes, which is no number');
    cmp_ok($read->(mvhd => Mp4Build::mvhd_with(wide => 1, made => 18_446_744_073_709_551_615))->{made}, '>', 1.8e19, 'the last time 64 bits hold is a number all the same, as near as a number comes to it');
    is_deeply($read->(moov => [ Mp4Build::box('udta', Mp4Build::chapter_list([ 0, 'Opening' ], [ 15_000_000, 'Later' ])) ]),
              { chapters => [ { at => [ 0, 10_000_000 ], title => 'Opening' }, { at => [ 15_000_000, 10_000_000 ], title => 'Later' } ] }, 'chapters in a file with no video have their times and no frames');
    # Apple's files.
    my $apple = meta(File::Spec->catfile($outside, 'apple-itunes.m4v'));
    is_deeply([ @$apple{qw(title artist comment tempo track)} ], [ 'Tulip 🌷', 'Café', 'a comment', 120, [ 3, 12 ] ], "the tags of Apple's file are read as a hash");
    like($apple->{cover}, qr/\A\x89PNG/, 'with its cover');
    is_deeply(meta(File::Spec->catfile($outside, 'apple-keys.mov'))->{keys}{'org.example.ratio'}, { type => 23, value => "\x3F\xC0\0\0", number => 1.5 }, "and a float among the keys of Apple's file is a number");
    is_deeply([ @{ meta(File::Spec->catfile($outside, 'apple-head.mov')) }{qw(language rotation track_name)} ], [ 'fra', 90, 'Core Media Video' ], "and the header's fields of Apple's file");
}

# Chapters: the frame is given where the time is that of a frame.
{
    my $file = written('ch.mp4', { chapters => [ { at => [ 1001, 5000 ], title => 'by its time' }, { frame => 0 }, { frame => 9, at => [ 0, 1 ], title => 'the frame is taken' } ] }, rate => [ 30000, 1001 ]);
    is_deeply(meta($file)->{chapters}, [ { at => [ 0, 30000 ], frame => 0, title => '' }, { at => [ 6006, 30000 ], frame => 6, title => 'by its time' }, { at => [ 9009, 30000 ], frame => 9, title => 'the frame is taken' } ],
              'a chapter given by a time that is a frame\'s, one with no title, and one given both ways, which is at its frame');
    my $uneven = Mp4Build::written(path('uneven.mp4'), Mp4Build::tracked(tracks => [ { samples => [ map { "s$_" } 1 .. 6 ], chunks => [6], stts => pack('N N N N N N', 0, 2, 3, 20, 3, 10) } ],
                                                                         moov => [ Mp4Build::box('udta', Mp4Build::chapter_list([ 0, 'a' ])) ]));
    is_deeply(meta($uneven)->{chapters}, [ { at => [ 0, 10_000_000 ], title => 'a' } ], 'a chapter of a video whose frames do not all last the same has no frame');
    my $even = Mp4Build::written(path('even.mp4'), Mp4Build::tracked(tracks => [ { samples => [ map { "s$_" } 1 .. 6 ], chunks => [6], stts => pack('N N N N', 0, 1, 6, 100) } ],
                                                                     moov => [ Mp4Build::box('udta', Mp4Build::chapter_list([ 0, 'a' ], [ 5_000_000, 'b' ], [ 5_000_001, 'c' ])) ]));
    is_deeply(meta($even)->{chapters}, [ { at => [ 0, 10_000_000 ], frame => 0, title => 'a' }, { at => [ 5_000_000, 10_000_000 ], frame => 3, title => 'b' }, { at => [ 5_000_001, 10_000_000 ], title => 'c' } ],
              'and one whose time falls between two frames has none either');
}

# A frame's data.
{
    my $own = StreamReference::own_id();
    my $other = join '', map { chr } 1 .. 16;
    my $video = writer(path('data.mp4'), %size, frames => 4, frame_data => 20);
    is($video->frame($some[0], 'the first'), 1, 'a frame is written with data');
    is($video->frame($some[1]), 2, 'and one with none');
    is($video->frame($some[2], ''), 3, 'and one with data of no bytes, which is none');
    is($video->frame($some[3], "\0\0\1 a start code"), 4, 'and one whose data would make a start code');
    $video->end;
    my $back = reader(path('data.mp4'));
    is_deeply([ map { $back->data($_) } 0 .. 3 ], [ 'the first', undef, undef, "\0\0\1 a start code" ], 'each frame gives its data, or undef where it has none');
    is_deeply([ $back->data_all(0) ], [ [ $own, 'the first' ] ], 'data_all gives each unit of a frame with its id');
    is_deeply([ $back->data_all(1) ], [], 'and nothing for a frame with none');
    is($back->data(0, $other), undef, 'asked for data behind another id, a frame has none');
    is($back->data(0, undef), 'the first', 'an id of undef is this module\'s own');
    is($back->data(0, $own), 'the first', 'as is its own given');
    $video = writer(path('other.mp4'), %size, frames => 1, frame_data => 20, data_id => $other);
    $video->frame($some[0], 'behind another id');
    $video->end;
    $back = reader(path('other.mp4'));
    is_deeply([ $back->data(0), $back->data(0, $other), $back->data_all(0) ], [ undef, 'behind another id', [ $other, 'behind another id' ] ], 'a file begun with an id of the caller\'s has its data behind that id');
    $back = reader(File::Spec->catfile($outside, 'apple-64x48.mp4'));
    my @units = $back->data_all(0);
    ok(@units >= 1 && length($units[0][0]) == 16, "a frame of Apple's encoder gives its user data, each unit behind an id of 16 bytes");
    is($back->data(0), undef, 'none of them behind this module\'s id');
    is($back->data(0, $units[0][0]), $units[0][1], 'and the first is given by its id');
    is_deeply([ sort keys %{ $back->meta } ], [qw(changed made track_name)], "and Apple's file of frames alone says when it was made and changed, and the name Apple gives its track");
}

done_testing;
