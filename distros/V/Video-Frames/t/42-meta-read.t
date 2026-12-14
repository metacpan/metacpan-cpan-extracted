#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Errno ();
use Encode ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl frames.pl meta-reference.pl mp4-build.pl outside-meta.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub made { my ($bytes, $name) = @_; return Mp4Build::written(path($name // 'made.mp4'), $bytes) }

my ($TAG, $CODE, $OWN) = (1, 2, 3);
my ($LIST, $UDTA, $THIRD) = (0, 1, 2);
my ($BYTES, $TEXT, $NUMBER, $PAIR) = (0, 1, 21, 0x01000000);

# The items of a file, each as a short list: where it was read from, its
# kind, its name with its space before it, the kind of its value and the
# value.
sub short {
    my ($item) = @_;
    my $value = $item->{kind} == $CODE ? $item->{bytes} // '' : $item->{type} == $NUMBER ? $item->{number} : $item->{type} == $PAIR ? "$item->{number}/$item->{second}" : $item->{bytes} // '';
    return [ $item->{from} // 0, $item->{kind}, join(':', grep { defined } @$item{qw(space name)}), $item->{type}, $value ];
}
sub read_items {
    my ($from) = @_;
    my ($code, $why, @items) = Video::Frames::_meta_items($from);
    # Tags, unknown codes and own names. What else a file says is held by
    # the tests of the phases that read it.
    return ($code, $why, [ map { short($_) } grep { $_->{kind} <= $OWN } @items ]);
}
sub items_of { my (@boxes) = @_; return (read_items(made(Mp4Build::file(moov => [ Mp4Build::box('udta', @boxes) ]))))[2] }
sub tags_of  { my (@items) = @_; return items_of(Mp4Build::meta(items => \@items)) }

my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
my %size = (width => 32, height => 16);

# What was written is what is read: every tag, covers, unknown codes and
# own names, in the order of the contract.
{
    my @all = (
        (map { MetaReference::text($_->[0], "the $_->[0] of it, caf\xC3\xA9") } grep { !$_->[2] } MetaReference::tags()),
        MetaReference::number(season => 0xFFFFFFFF), MetaReference::number(episode => 7), MetaReference::number(tempo => 65535),
        MetaReference::number(compilation => 1), MetaReference::number(media_kind => 9),
        MetaReference::pair(track => 3, 12), MetaReference::pair(disc => 1, 65535),
        MetaReference::cover(MetaReference::png('one')), MetaReference::cover(MetaReference::jpeg('two')), MetaReference::cover(MetaReference::png('')),
        MetaReference::code("\xA9xyz", 1, '+51.5074-000.1278/'), MetaReference::code('abcd', 0, ''), MetaReference::code('rtng', 21, "\2"),
        MetaReference::own('com.apple.iTunes', 'SEED', 'tulip'), MetaReference::own('com.apple.iTunes', 'LOOK', ''), MetaReference::own('org.example', 'a', "\xE2\x82\xAC"),
    );
    Video::Frames::_file_with(path('all.mp4'), \@some, \@all, %size);
    my ($code, $why, $got) = read_items(path('all.mp4'));
    is_deeply([ $code, $why ], [ 0, 0 ], 'a file written with every tag is read');
    my @want = map { my $i = { %{ $all[$_] } }; $i->{type} = $i->{bytes} =~ /\A\xFF/ ? 13 : 14 if ($i->{name} // '') eq 'cover'; short($i) } MetaReference::ordered(@all);
    is_deeply($got, \@want, 'and its items are the items it was given, in the order of the contract');
    Video::Frames::_file(path('none.mp4'), \@some, %size);
    is_deeply([ read_items(path('none.mp4')) ], [ 0, 0, [] ], 'a file written with none has none, and says so with no complaint');
}

# Files the writer of macOS made.
{
    my $outside = File::Spec->catfile($here, 'data', 'outside');
    my ($png) = Video::Frames::_png_stored(pack('C*', map { $_ * 7 % 256 } 1 .. 48), 4, 4);
    my %want = (
        'apple-itunes.m4v' => [ [ $LIST, $TAG, 'comment', $TEXT, 'a comment' ], [ $LIST, $TAG, 'artist', $TEXT, "Caf\xC3\xA9" ], [ $LIST, $TAG, 'title', $TEXT, "Tulip \xF0\x9F\x8C\xB7" ],
                                [ $LIST, $TAG, 'tempo', $NUMBER, 120 ], [ $LIST, $TAG, 'track', $PAIR, '3/12' ], [ $LIST, $TAG, 'cover', 14, $png ] ],
        'apple-udta.mov'   => [ [ $UDTA, $TAG, 'comment', $TEXT, 'a comment' ], [ $UDTA, $CODE, "\xA9xyz", $TEXT, '+51.5074-000.1278/' ], [ $UDTA, $TAG, 'title', $TEXT, 'Tulip' ] ],
        'apple-3gpp.mp4'   => [ [ $THIRD, $TAG, 'artist', $TEXT, "Caf\xC3\xA9" ], [ $THIRD, $TAG, 'description', $TEXT, 'described' ], [ $THIRD, $TAG, 'copyright', $TEXT, '2026 LNATION' ],
                                [ $THIRD, $TAG, 'genre', $TEXT, 'Abstract' ], [ $THIRD, $CODE, 'auth', $TEXT, 'An Author' ], [ $THIRD, $TAG, 'title', $TEXT, "Tulip \xF0\x9F\x8C\xB7" ] ],
    );
    for my $file (OutsideMeta::files()) {
        my ($name, @given) = @$file;
        next unless $want{$name};
        my ($code, $why, $got) = read_items(File::Spec->catfile($outside, $name));
        is_deeply([ $code, $why, [ sort { $a->[2] cmp $b->[2] } @$got ] ], [ 0, 0, [ sort { $a->[2] cmp $b->[2] } @{ $want{$name} } ] ],
                  "$name: every one of the " . scalar(@given) . ' things Apple\'s writer was given is read');
    }
}

# Files made by hand: where moov lies, how long a box says it is, and both
# forms of meta.
{
    my @items = (Mp4Build::text("\xA9nam", 'Tulip'), Mp4Build::own('a.space', 'NAME', 'value'));
    my $want = [ [ $LIST, $TAG, 'title', $TEXT, 'Tulip' ], [ $LIST, $OWN, 'a.space:NAME', $TEXT, 'value' ] ];
    my $udta = Mp4Build::box('udta', Mp4Build::meta(items => \@items));
    is_deeply((read_items(made(Mp4Build::file(moov => [$udta]))))[2], $want, 'tags in a moov before the frames');
    is_deeply((read_items(made(Mp4Build::file(moov => [$udta], moov_last => 1))))[2], $want, 'and in one after them');
    is_deeply((read_items(made(Mp4Build::file(moov => [$udta], wide => 1))))[2], $want, 'in a moov whose length is 64 bits');
    is_deeply((read_items(made(Mp4Build::file(moov => [ Mp4Build::wide('udta', Mp4Build::meta(items => [ Mp4Build::wide("\xA9nam", Mp4Build::data(1, 'Tulip')), $items[1] ])) ]))))[2],
              $want, 'in a udta and under a tag whose lengths are 64 bits');
    is_deeply(items_of(Mp4Build::meta(items => \@items, bare => 1)), $want, 'in a meta with no four bytes of nought');
    is_deeply(items_of(Mp4Build::meta(items => \@items, no_hdlr => 1)), $want, 'in a meta with no hdlr');
    is_deeply((read_items(made(Mp4Build::file(moov => [ Mp4Build::meta(items => \@items) ]))))[2], $want, 'in a meta that lies in moov itself');
    is_deeply((read_items(made(Mp4Build::file(moov => [ Mp4Build::box('udta', Mp4Build::meta(items => [ $items[0] ])), Mp4Build::box('udta', Mp4Build::meta(items => [ $items[1] ])) ]))))[2],
              $want, 'and in two boxes of udta');
    is_deeply(items_of(Mp4Build::meta(items => \@items, kind => 'mdta')), [], 'a list of keys is not read as a list of tags');
    is_deeply(items_of(Mp4Build::box('meta', 'abc')), [], 'a meta of three bytes holds nothing');
    is_deeply(items_of(Mp4Build::box('meta', pack('N', 0), Mp4Build::box('hdlr', 'short'), Mp4Build::box('ilst', $items[0]))), [ $want->[0] ], 'a hdlr too short to name a kind is passed over');
}

# The values of tags, as other writers leave them.
{
    my $n = sub { my ($code, $type, $bytes) = @_; Mp4Build::box($code, Mp4Build::data($type, $bytes)) };
    is_deeply(tags_of($n->('cpil', 21, "\1"), $n->('tmpo', 21, "\0\x78"), $n->('tvsn', 21, "\0\0\3"), $n->('tves', 22, pack 'N', 70000), $n->('stik', 0, "\x09")),
              [ [ $LIST, $TAG, 'compilation', $NUMBER, 1 ], [ $LIST, $TAG, 'tempo', $NUMBER, 120 ], [ $LIST, $TAG, 'season', $NUMBER, 3 ], [ $LIST, $TAG, 'episode', $NUMBER, 70000 ],
                [ $LIST, $TAG, 'media_kind', $NUMBER, 9 ] ], 'numbers of one, two, three and four bytes, of three kinds');
    is_deeply(tags_of($n->('tvsn', 21, pack 'N N', 0, 5)), [ [ $LIST, $TAG, 'season', $NUMBER, 5 ] ], 'and of eight bytes');
    is_deeply(tags_of($n->('tvsn', 21, 'fives'), $n->('tvsn', 21, ''), $n->('tmpo', 1, '120')),
              [ [ $LIST, $CODE, 'tvsn', 21, 'fives' ], [ $LIST, $CODE, 'tvsn', 21, '' ], [ $LIST, $CODE, 'tmpo', 1, '120' ] ],
              'a number of five bytes, of none, and one that is text are each given as they are, under their codes');
    is_deeply(tags_of($n->('trkn', 0, pack 'n4', 0, 3, 12, 0), $n->('disk', 21, pack 'n3', 0, 1, 2), $n->('trkn', 0, pack 'n2', 0, 3), $n->('disk', 1, '1 of 2')),
              [ [ $LIST, $TAG, 'track', $PAIR, '3/12' ], [ $LIST, $TAG, 'disc', $PAIR, '1/2' ], [ $LIST, $CODE, 'trkn', 0, pack 'n2', 0, 3 ], [ $LIST, $CODE, 'disk', 1, '1 of 2' ] ],
              'a pair, and a pair too short or of text, which is given as it is');
    is_deeply(tags_of($n->("\xA9nam", 1, "caf\xE9"), $n->("\xA9ART", 1, "Tulip\0\0"), $n->("\xA9alb", 2, Encode::encode('UTF-16BE', "\x{1F337} tulip")), $n->("\xA9cmt", 0, 'raw')),
              [ [ $LIST, $TAG, 'title', $BYTES, "caf\xE9" ], [ $LIST, $TAG, 'artist', $TEXT, 'Tulip' ], [ $LIST, $TAG, 'album', $TEXT, "\xF0\x9F\x8C\xB7 tulip" ], [ $LIST, $CODE, "\xA9cmt", 0, 'raw' ] ],
              'text that is not UTF-8 is bytes, text ends at a nought, UTF-16 is turned, and text of another kind is given as it is');
    is_deeply(tags_of(Mp4Build::box('covr', Mp4Build::data(13, 'JPEG'), Mp4Build::data(14, 'PNG'), Mp4Build::data(27, 'BMP')), Mp4Build::box('covr')),
              [ [ $LIST, $TAG, 'cover', 13, 'JPEG' ], [ $LIST, $TAG, 'cover', 14, 'PNG' ], [ $LIST, $TAG, 'cover', 27, 'BMP' ] ], 'covers, each of the kind the file says, and a box of none');
    is_deeply(tags_of(Mp4Build::box("\xA9nam", Mp4Build::data(1, 'first'), Mp4Build::data(1, 'second')), Mp4Build::box("\xA9ART"), Mp4Build::box("\xA9alb", Mp4Build::box('data', 'short'))),
              [ [ $LIST, $TAG, 'title', $TEXT, 'first' ] ], 'the first of two values is the value, and a tag with none, or with one too short, is passed over');
    is_deeply(tags_of(Mp4Build::own('s', 'n', "\0\1", 0), Mp4Build::own('s', 'bad', "caf\xE9"), Mp4Build::box('----', Mp4Build::box('name', pack('N', 0), 'n'), Mp4Build::data(1, 'v')),
                      Mp4Build::box('----', Mp4Build::box('mean', pack('N', 0), 's'), Mp4Build::data(1, 'v')), Mp4Build::box('----', Mp4Build::box('mean', pack('N', 0), 's'), Mp4Build::box('name', pack('N', 0), 'n')),
                      Mp4Build::own('', 'n', 'v'), Mp4Build::own('s', '', 'v'), Mp4Build::own("s\0s", 'n', 'v'), Mp4Build::own('s', 'n' x 256, 'v'), Mp4Build::own('s' x 255, 'n' x 255, 'v'),
                      Mp4Build::box('----', Mp4Build::box('mean', 'abc'), Mp4Build::box('name', pack('N', 0), 'n'), Mp4Build::data(1, 'v')),
                      Mp4Build::box('----', Mp4Build::box('mean', pack('N', 0), 's'), Mp4Build::box('name', 'abc'), Mp4Build::data(1, 'v'))),
              [ [ $LIST, $OWN, 's:n', 0, "\0\1" ], [ $LIST, $OWN, 's:bad', $BYTES, "caf\xE9" ], [ $LIST, $OWN, ('s' x 255) . ':' . ('n' x 255), $TEXT, 'v' ] ],
              'an own name of another kind of value and of bytes, and those with a part missing or a name that is none, which are passed over');
}

# The older forms: text in udta itself, and the 3GPP boxes.
{
    is_deeply(items_of(Mp4Build::classic("\xA9nam", 'Tulip'), Mp4Build::classic("\xA9xyz", '+51.5-000.1/'), Mp4Build::classic("\xA9cmt", "caf\xE9", 0),
                       Mp4Build::classic("\xA9ART", "\xFE\xFF" . Encode::encode('UTF-16BE', "Caf\x{E9}")), Mp4Build::classic("\xA9alb", "\xFF\xFE" . Encode::encode('UTF-16LE', "\x{20AC}")),
                       Mp4Build::box("\xA9day", Mp4Build::data(1, '2026')), Mp4Build::box("\xA9gen", 'abc'), Mp4Build::box("\xA9wrt", pack('n n', 50, 0), 'short'),
                       Mp4Build::classic("\xA9too", '') . 'and more runs after it'),
              [ [ $UDTA, $TAG, 'title', $TEXT, 'Tulip' ], [ $UDTA, $CODE, "\xA9xyz", $TEXT, '+51.5-000.1/' ], [ $UDTA, $TAG, 'comment', $BYTES, "caf\xE9" ],
                [ $UDTA, $TAG, 'artist', $TEXT, "Caf\xC3\xA9" ], [ $UDTA, $TAG, 'album', $TEXT, "\xE2\x82\xAC" ], [ $UDTA, $TAG, 'date', $TEXT, '2026' ], [ $UDTA, $TAG, 'tool', $TEXT, '' ] ],
              'text in udta: by its code, in UTF-8, in UTF-16 of both orders, held as a list holds it, and passed over where it is too short');
    is_deeply(items_of(Mp4Build::third(titl => "Tulip\0"), Mp4Build::third(perf => "\xFE\xFF" . Encode::encode('UTF-16BE', "Caf\x{E9}\0")), Mp4Build::third(auth => "An Author\0"),
                       Mp4Build::third(dscp => "\xFF\xFE" . Encode::encode('UTF-16LE', "\x{1F337}\0")), Mp4Build::third(cprt => 'no nought after it'), Mp4Build::third(gnre => "Abstract\0"),
                       Mp4Build::third(albm => "An Album\0\x03"), Mp4Build::box('yrrc', pack('N n', 0, 2026)), Mp4Build::box('titl', 'short')),
              [ [ $THIRD, $TAG, 'title', $TEXT, 'Tulip' ], [ $THIRD, $TAG, 'artist', $TEXT, "Caf\xC3\xA9" ], [ $THIRD, $CODE, 'auth', $TEXT, 'An Author' ],
                [ $THIRD, $TAG, 'description', $TEXT, "\xF0\x9F\x8C\xB7" ], [ $THIRD, $TAG, 'copyright', $TEXT, 'no nought after it' ], [ $THIRD, $TAG, 'genre', $TEXT, 'Abstract' ],
                [ $THIRD, $TAG, 'album', $TEXT, 'An Album' ], [ $THIRD, $TAG, 'date', $TEXT, '2026' ] ],
              'each 3GPP box, as UTF-8 and as UTF-16 of both orders, the year as its four digits, and one too short passed over');
    is_deeply(items_of(Mp4Build::third(titl => "third\0"), Mp4Build::classic("\xA9nam", 'second'), Mp4Build::meta(items => [ Mp4Build::text("\xA9nam", 'first') ]), Mp4Build::third(dscp => "kept\0")),
              [ [ $LIST, $TAG, 'title', $TEXT, 'first' ], [ $THIRD, $TAG, 'description', $TEXT, 'kept' ] ], 'a name said in all three forms is given once, as the list says it');
    is_deeply(items_of(Mp4Build::third(titl => "third\0"), Mp4Build::classic("\xA9nam", 'second')), [ [ $UDTA, $TAG, 'title', $TEXT, 'second' ] ],
              'and said in the two older forms, as udta says it');
}

# What is no MP4, and what cannot be read.
{
    is_deeply([ read_items(made(Mp4Build::ftyp() . Mp4Build::box('mdat', 'no moov'))) ], [ 3, 0, [] ], 'a file with no moov is not a video of a kind read here');
    is_deeply([ read_items(made(Mp4Build::ftyp() . Mp4Build::box('moov'))) ], [ 3, 0, [] ], 'nor is one whose moov holds nothing');
    is_deeply([ read_items(made('')) ], [ 3, 0, [] ], 'nor an empty file');
    is_deeply([ read_items(made('seven b')) ], [ 3, 0, [] ], 'nor one of seven bytes');
    is_deeply([ read_items(made(Mp4Build::ftyp() . pack('N a4', 9999, 'moov') . 'cut short')) ], [ 3, 0, [] ], 'nor one whose moov says it is longer than the file');
    my ($code, $why, $got) = read_items($dir);
    is_deeply([ $code, scalar(grep { $why == $_ } Errno::EISDIR, Errno::EACCES, Errno::EINVAL), $got ], [ 4, 1, [] ], 'a directory could not be read, for the system\'s reason');
    is_deeply([ read_items(path('nothing.mp4')) ], [ 4, Errno::ENOENT, [] ], 'nor a path that is not there');
    is_deeply([ read_items("a\0b") ], [ 1, 0, [] ], 'and a path with a nought in it is the mistake of the one who gave it');
    my $good = Mp4Build::file(moov => [ Mp4Build::box('udta', Mp4Build::meta(items => [ Mp4Build::text("\xA9nam", 'Tulip') ])) ]);
    is_deeply((read_items(made($good . pack('N a4', 5, 'lies') . 'x' x 30)))[2], [ [ $LIST, $TAG, 'title', $TEXT, 'Tulip' ] ], 'a box that lies after moov ends the walk of the top, and moov is read');
    is_deeply((read_items(made($good . Mp4Build::box('free', '') x 2000)))[2], [ [ $LIST, $TAG, 'title', $TEXT, 'Tulip' ] ], 'and so do more boxes at the top than are looked at');
    is_deeply([ read_items(made(Mp4Build::ftyp() . Mp4Build::box('free', '') x 1100 . Mp4Build::box('moov', Mp4Build::mvhd()))) ], [ 3, 0, [] ], 'a moov behind more boxes than are looked at is not found');
    is((Video::Frames::_index(path('made.mp4')))[0], 3, 'by the reader of a video either');
}

# Lies: each ends the walk of the box it is in, and what came before it is
# given.
{
    my $title = Mp4Build::text("\xA9nam", 'Tulip');
    my $want = [ [ $LIST, $TAG, 'title', $TEXT, 'Tulip' ] ];
    is_deeply(tags_of($title, pack('N a4', 500, "\xA9ART") . 'longer than the list'), $want, 'a tag longer than its list');
    is_deeply(tags_of($title, pack('N a4', 4, "\xA9ART")), $want, 'a tag shorter than its head');
    is_deeply(tags_of($title, Mp4Build::box("\xA9ART", pack('N a4', 500, 'data') . 'x')), $want, 'a value longer than its tag');
    is_deeply(tags_of($title, Mp4Build::box('ilst', Mp4Build::text("\xA9ART", 'nested'))), [ @$want ], 'a list inside a list, which is a tag with no value');
    is_deeply(items_of(Mp4Build::meta(items => [$title]), pack('N a4', 9, 'meta') . 'x' x 40), $want, 'a meta shorter than its head, after one that is whole');
    is_deeply(items_of(Mp4Build::box('meta', pack('N', 0), Mp4Build::hdlr('mdir'), pack('N a4', 9000, 'ilst'), $title)), [], 'a list that says it is longer than its meta is not found');
    my @many = map { Mp4Build::text("\xA9cmt", $_) } 1 .. 65_600;
    my ($code, $why, $got) = read_items(made(Mp4Build::file(moov => [ Mp4Build::box('udta', Mp4Build::meta(items => \@many)) ])));
    is_deeply([ $code, scalar @$got, $got->[-1][4] ], [ 0, 65_536, 65_536 ], 'of more items than are read for, the first 65,536 are given');
}

# Each call of reading failed in turn, and memory at each asking.
{
    my $file = made(Mp4Build::file(moov => [ Mp4Build::box('udta', Mp4Build::meta(items => [ Mp4Build::text("\xA9nam", "\xFE\xFF\0T", ), Mp4Build::box("\xA9ART", Mp4Build::data(2, "\0T\0u")) ]),
                                                           Mp4Build::third(dscp => "\xFE\xFF\0C\0\0"), Mp4Build::classic("\xA9cmt", "\xFE\xFF\0c"), Mp4Build::box('yrrc', pack('N n', 0, 2026))) ], moov_last => 1));
    my ($code, $why, $want) = read_items($file);
    is(scalar @$want, 5, 'a file with text of four kinds that is turned is read');
    Video::Frames::_filing_hook(-1);
    read_items($file);
    my $calls = Video::Frames::_filing_restore();
    my $wrong = 0;
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::EIO);
        my @r = read_items($file);
        Video::Frames::_filing_restore();
        $wrong++ unless $r[0] == 4 && $r[1] == Errno::EIO && !@{ $r[2] };
    }
    cmp_ok($calls, '>=', 5, "it is read in $calls system calls");
    is($wrong, 0, 'with each failing in turn the file could not be read, for the system\'s reason');
    Video::Frames::_allocator_hook(-1);
    read_items($file);
    my $askings = Video::Frames::_allocator_calls();
    my ($unsaid, $live) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        my @r = read_items($file);
        $unsaid++ unless $r[0] == 2 && !@{ $r[2] };
        $live++ if Video::Frames::_allocator_live();
    }
    Video::Frames::_allocator_restore();
    cmp_ok($askings, '>=', 6, "and asks for memory $askings times");
    is($unsaid, 0, 'with each asking failing in turn there is no memory, and that is the answer');
    is($live, 0, 'and nothing is left held');
}

# Through a reader the tags are those of the file the reader opened.
{
    Video::Frames::_file_with(path('first.mp4'), \@some, [ MetaReference::text(title => 'the first') ], %size);
    Video::Frames::_file_with(path('second.mp4'), \@some, [ MetaReference::text(title => 'the second') ], %size);
    my $reader = Video::Frames::reader(path('first.mp4'));
    is_deeply((read_items($reader))[2], [ [ $LIST, $TAG, 'title', $TEXT, 'the first' ] ], 'a reader gives the tags of its file');
    SKIP: {
        skip 'a file that is held open is not replaced here', 2 if $^O eq 'MSWin32';
        rename path('second.mp4'), path('first.mp4') or die "cannot rename: $!";
        is_deeply((read_items(path('first.mp4')))[2], [ [ $LIST, $TAG, 'title', $TEXT, 'the second' ] ], 'with another file put at its path, the path gives the other file\'s');
        is_deeply((read_items($reader))[2], [ [ $LIST, $TAG, 'title', $TEXT, 'the first' ] ], 'and the reader still gives those of the file it opened');
    }
    undef $reader;
    my $lived = eval { Video::Frames::_meta_items(\'not a reader'); 1 };
    like($lived ? '' : $@, qr/\A_meta_items is called on what reader gives/, 'what is no reader is refused in words');
}

done_testing;
