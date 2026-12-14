#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Encode ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(frames.pl meta-reference.pl);

my ($OK, $ARGUMENT) = (0, 1);
my $AMENDING = 1;

sub held { my ($items, $frames, $flags) = @_; [ (Video::Frames::_items($items, $frames // 100, $flags // 0))[ 0, 1 ] ] }

# The two tables, as the contract has them.
{
    my @got = Video::Frames::_tags();
    my @heads = splice @got, -10;
    is_deeply([ map { [ @$_[ 0 .. 3 ] ] } @got ], [ MetaReference::tags() ], 'every tag has the name, the code, the form and the width of the contract, in its order');
    is_deeply([ map { $_->[4] } @got ], [ map { $_->[0] } @got ], 'and every code gives its name back');
    is_deeply(\@heads, [ map { ((MetaReference::heads())[$_], $_) } 0 .. 4 ], "the header's five fields, in their order");
}

# One of everything, and some of what there may be more than one of.
my @all = (
    MetaReference::text(title => 'Tulip'), MetaReference::text(artist => "Caf\xC3\xA9"), MetaReference::text(description => ''),
    MetaReference::number(season => 0xFFFFFFFF), MetaReference::number(tempo => 65535), MetaReference::number(compilation => 1),
    MetaReference::number(media_kind => 255), MetaReference::pair(track => 3, 12), MetaReference::pair(disc => 65535, 65535),
    MetaReference::cover(MetaReference::png('one')), MetaReference::cover(MetaReference::jpeg('two')), MetaReference::cover(MetaReference::png('three')),
    MetaReference::code("\xA9xyz", 1, '+51.5-000.1/'), MetaReference::code('abcd', 0, ''), MetaReference::code("\xA9xyz", 21, "\0\1"),
    MetaReference::own('com.apple.iTunes', 'SEED', 'tulip'), MetaReference::own('com.apple.iTunes', 'LOOK', '1'), MetaReference::own('a.b', 'z', 'x'),
    MetaReference::key('com.apple.quicktime.title', 'Tulip'), MetaReference::key('a.key', "\x3F\x80\0\0", 23), MetaReference::key('com.apple.quicktime.artist', 'x'),
    MetaReference::head(made => 1), MetaReference::head(changed => 3_000_000_000 + 2_000_000_000), MetaReference::head(language => 'eng'),
    MetaReference::head(track_name => 'Main picture'), MetaReference::head(rotation => 270),
    MetaReference::xmp('<x:xmpmeta/>'),
    MetaReference::chapter(0, 'Opening'), MetaReference::chapter(50, ''), MetaReference::chapter(99, 'Return'),
);
{
    my ($code, $which, $asked, @order) = Video::Frames::_items(\@all, 100);
    is_deeply([ $code, $which ], [ $OK, 0 ], 'a list with one of everything is held');
    is($asked, 0, 'and held and ordered with nothing asked of the allocator');
    is_deeply(\@order, [ MetaReference::ordered(@all) ], 'its order is the order of the contract');
}

# The same items in forty orders give one order, covers and unknown codes
# keeping the order they were given in.
{
    TestFrames::seeded(20261213);
    my ($wrong, %sequence) = (0);
    for my $round (1 .. 40) {
        my @deck = 0 .. $#all;
        for (my $i = $#deck; $i > 0; $i--) {
            my $j = TestFrames::drawn() % ($i + 1);
            @deck[ $i, $j ] = @deck[ $j, $i ];
        }
        my @items = @all[@deck];
        my ($code, $which, $asked, @order) = Video::Frames::_items(\@items, 100);
        $wrong++ unless $code == $OK && "@order" eq join ' ', MetaReference::ordered(@items);
        $sequence{ join ' ', grep { my $k = $all[$_]; $k->{kind} != 2 && ($k->{name} // '') ne 'cover' } @deck[@order] }++;
    }
    is($wrong, 0, 'forty shuffles of the list are each ordered as the contract orders them');
    is(scalar keys %sequence, 1, 'and all forty give one order for everything that is named once');
}

# Each limit at its edge, and one past it.
{
    my $long = 'x' x 1_048_576;
    is_deeply(held([ MetaReference::text(lyrics => $long) ]), [ $OK, 0 ], 'text of 1,048,576 bytes');
    is_deeply(held([ MetaReference::text(title => 'ok'), MetaReference::text(lyrics => $long . 'x') ]), [ $ARGUMENT, 1 ], 'and not of one more');
    my @covers = map { MetaReference::cover(MetaReference::png($_)) } 1 .. 17;
    is_deeply(held([ @covers[ 0 .. 15 ] ]), [ $OK, 0 ], '16 covers');
    is_deeply(held(\@covers), [ $ARGUMENT, 16 ], 'and not 17');
    my @chapters = map { MetaReference::chapter($_, "c$_") } 0 .. 255;
    is_deeply(held([ @chapters[ 0 .. 254 ] ], 1000), [ $OK, 0 ], '255 chapters');
    is_deeply(held(\@chapters, 1000), [ $ARGUMENT, 255 ], 'and not 256');
    is_deeply(held([ MetaReference::chapter(0, 't' x 255) ]), [ $OK, 0 ], 'a title of 255 bytes');
    is_deeply(held([ MetaReference::chapter(0, 't' x 256) ]), [ $ARGUMENT, 0 ], 'and not of 256');
    is_deeply(held([ MetaReference::head(track_name => 'n' x 255) ]), [ $OK, 0 ], "a track's name of 255 bytes");
    is_deeply(held([ MetaReference::head(track_name => 'n' x 256) ]), [ $ARGUMENT, 0 ], 'and not of 256');
    my @keys = map { MetaReference::key(sprintf('k%04d', $_), 'v') } 0 .. 4096;
    my ($code, $which, $asked, @order) = Video::Frames::_items([ reverse @keys[ 0 .. 4095 ] ]);
    is_deeply([ $code, "@order" ], [ $OK, join ' ', reverse 0 .. 4095 ], '4,096 items, ordered');
    is_deeply(held(\@keys), [ $ARGUMENT, 4096 ], 'and not 4,097');
    is_deeply(held([ MetaReference::key('k' x 255, 'v'), MetaReference::own('s' x 255, 'n' x 255, 'v') ]), [ $OK, 0 ], 'names of 255 bytes');
    is_deeply(held([ MetaReference::key('k' x 256, 'v') ]), [ $ARGUMENT, 0 ], 'and not a key of 256');
    my $half = 'x' x 1_048_576;
    is_deeply(held([ map { MetaReference::key("k$_", $half) } 1 .. 64 ]), [ $OK, 0 ], 'values of 64 MiB together');
    is_deeply(held([ (map { MetaReference::key("k$_", $half) } 1 .. 64), MetaReference::key(last => 'x') ]), [ $ARGUMENT, 64 ], 'and not of a byte more');
}

# What is refused, and which item it was.
{
    my $good = MetaReference::text(title => 'ok');
    my @refused = (
        [ 'a name given twice', MetaReference::text(title => 'again') ],
        [ 'a tag that is in no table', MetaReference::text(colour => 'red') ],
        [ 'a tag with no name', { kind => 1, type => 1, bytes => 'x' } ],
        [ 'text with a zero byte', MetaReference::text(artist => "a\0b") ],
        [ 'text that is not UTF-8', MetaReference::text(artist => "caf\xE9") ],
        [ 'a text tag given as a number', MetaReference::number(artist => 5) ],
        [ 'a number given as text', MetaReference::text(season => '5') ],
        [ 'a season past 32 bits', MetaReference::number(season => 2**32) ],
        [ 'a tempo of 65,536', MetaReference::number(tempo => 65536) ],
        [ 'a compilation of 2', MetaReference::number(compilation => 2) ],
        [ 'a kind of 256', MetaReference::number(media_kind => 256) ],
        [ 'a track that is one number', MetaReference::number(track => 3) ],
        [ 'a track of 65,536', MetaReference::pair(track => 65536, 1) ],
        [ 'a disc out of 65,536', MetaReference::pair(disc => 1, 65536) ],
        [ 'a cover that is a GIF', MetaReference::cover('GIF89a' . 'x' x 20) ],
        [ 'a cover of no bytes', MetaReference::cover('') ],
        [ 'an unknown code named as an own name is', MetaReference::code('----', 1, 'x') ],
        [ 'an unknown code with no name', { kind => 2, type => 0, bytes => 'x' } ],
        [ 'an unknown code of a type no file has', MetaReference::code('abcd', 0x01000000, 'x') ],
        [ 'an own name with no space', MetaReference::own('', 'n', 'v') ],
        [ 'an own name with no name', MetaReference::own('s', '', 'v') ],
        [ 'an own name whose value is not text', { %{ MetaReference::own('s', 'n', 'v') }, type => 0 } ],
        [ 'a key with no name', MetaReference::key('', 'v') ],
        [ 'a key whose text is not UTF-8', MetaReference::key('k', "\xFF") ],
        [ 'a key of a type no file has', MetaReference::key('k', 'v', 0x01000000) ],
        [ 'a field the header does not have', MetaReference::head(colour => 5) ],
        [ 'a time of nought', MetaReference::head(made => 0) ],
        [ 'a time that is text', { kind => 5, type => 1, name => 'changed', bytes => 'now' } ],
        [ 'a language of two letters', MetaReference::head(language => 'en') ],
        [ 'a language with a capital', MetaReference::head(language => 'Eng') ],
        [ 'a language with a digit', MetaReference::head(language => 'en1') ],
        [ 'a language past z', MetaReference::head(language => 'e{g') ],
        [ 'a language that is a number', { kind => 5, type => 21, name => 'language', number => 5 } ],
        [ "a track's name that is not UTF-8", MetaReference::head(track_name => "\xC0\x80") ],
        [ 'a rotation of 45', MetaReference::head(rotation => 45) ],
        [ 'a rotation that is text', { kind => 5, type => 1, name => 'rotation', bytes => '90' } ],
        [ 'XMP of no bytes', MetaReference::xmp('') ],
        [ 'a kind of item there is none of', { kind => 8, type => 0, bytes => 'x' } ],
        [ 'an item of no kind', { type => 0, bytes => 'x' } ],
        [ 'an item that says remove, to a writer', MetaReference::none(MetaReference::text(artist => '')) ],
        [ 'a chapter at the count', MetaReference::chapter(100, 'late') ],
        [ 'a chapter placed by a time, to a writer', MetaReference::chapter(1, 'timed', 30) ],
        [ 'a chapter whose title is not UTF-8', MetaReference::chapter(0, "\x80") ],
    );
    for my $case (@refused) {
        my ($what, $bad) = @$case;
        die "$what has no item" unless ref $bad eq 'HASH';
        is_deeply(held([ $good, $bad ]), [ $ARGUMENT, 1 ], "$what is refused, and it is the item named");
    }
    is_deeply(held([ $good, MetaReference::chapter(5, 'five'), MetaReference::chapter(9, 'nine') ]), [ $ARGUMENT, 1 ],
              'chapters with none at frame 0 are refused, and the first of them is named');
    is_deeply(held([ MetaReference::chapter(0, 'a'), MetaReference::chapter(7, 'b'), MetaReference::chapter(7, 'c') ]), [ $ARGUMENT, 2 ], 'so are two chapters at one frame');
    is_deeply(held([ MetaReference::xmp('a'), MetaReference::xmp('b') ]), [ $ARGUMENT, 1 ], 'and XMP given twice');
    is_deeply(held([ MetaReference::own('s', 'n', 'a'), MetaReference::own('s', 'n', 'b') ]), [ $ARGUMENT, 1 ], 'and an own name given twice');
    is_deeply(held([ MetaReference::own('s', 'n', 'a'), MetaReference::own('t', 'n', 'b'), MetaReference::own('s', 'm', 'b') ]), [ $OK, 0 ], 'but not one name in two spaces');
    is_deeply(held([ MetaReference::head(made => 5), MetaReference::head(made => 5) ]), [ $ARGUMENT, 1 ], "and one of the header's fields given twice");
    is_deeply(held([ MetaReference::key('k', 'a'), MetaReference::key('k', 'b') ]), [ $ARGUMENT, 1 ], 'and a key given twice');
    is_deeply(held([ MetaReference::head(rotation => $_) ]), [ $OK, 0 ], "a rotation of $_") for 0, 90, 180, 270;
}

# To the amender an item may say remove, and a chapter may have a time.
{
    my @removals = map { MetaReference::none($_) } MetaReference::text(title => ''), MetaReference::cover(''), MetaReference::code('abcd', 0, ''),
        MetaReference::own('s', 'n', ''), MetaReference::key('k', ''), MetaReference::head(made => 0), MetaReference::xmp(''), MetaReference::chapter(0, '');
    is_deeply(held(\@removals, 0, $AMENDING), [ $OK, 0 ], 'one removal of each kind is held for the amender');
    is_deeply(held([ MetaReference::none(MetaReference::text(colour => '')) ], 0, $AMENDING), [ $ARGUMENT, 0 ], 'but not of a tag that is in no table');
    is_deeply(held([ MetaReference::none(MetaReference::chapter(0, '')), MetaReference::chapter(0, 'a') ], 0, $AMENDING), [ $ARGUMENT, 1 ], 'nor chapters removed and set at once');
    is_deeply(held([ MetaReference::chapter(0, 'a'), MetaReference::none(MetaReference::chapter(0, '')) ], 0, $AMENDING), [ $ARGUMENT, 1 ], 'in either order');
    my @timed = (MetaReference::chapter(0, 'a', 600), MetaReference::chapter(1001, 'b', 30000), MetaReference::chapter(2, 'c', 1), MetaReference::chapter(900, 'd'));
    my ($code, $which, $asked, @order) = Video::Frames::_items(\@timed, 0, $AMENDING);
    is_deeply([ $code, "@order" ], [ $OK, '0 1 2 3' ], 'chapters placed by times are held for the amender, and ordered by their times');
    is_deeply(held([ MetaReference::chapter(0, 'a', 600), MetaReference::chapter(10, 'b', 300), MetaReference::chapter(20, 'c', 600) ], 0, $AMENDING), [ $ARGUMENT, 2 ],
              'two chapters at one time, said two ways, are refused');
    is_deeply(held([ MetaReference::chapter(0, 'a', 2**32) ], 0, $AMENDING), [ $ARGUMENT, 0 ], 'and so is a clock of more than 32 bits');
    is_deeply(held([ MetaReference::chapter(5, 'a', 600) ], 0, $AMENDING), [ $ARGUMENT, 0 ], 'and chapters that do not begin where the video does');
}

# One place before another, whatever the size of the numbers.
{
    my $big = 9007199254740992;
    ok(Video::Frames::_place_before(1, 3, 1, 2), 'a third is before a half');
    ok(!Video::Frames::_place_before(1, 2, 1, 3), 'and a half is not before a third');
    ok(!Video::Frames::_place_before(2, 4, 1, 2), 'nor is a half before a half');
    ok(Video::Frames::_place_before($big - 1, 0xFFFFFFFF, $big, 0xFFFFFFFF), 'numbers whose product passes 64 bits are compared exactly');
    ok(!Video::Frames::_place_before($big, 0xFFFFFFFF, $big - 1, 0xFFFFFFFF), 'both ways round');
    ok(Video::Frames::_place_before($big, 0xFFFFFFFF, $big, 0xFFFFFFFE), 'and by what they are over');
    ok(Video::Frames::_place_before(4, 0, 5, 0), 'nought below is one');
}

# UTF-8 is held by the table of the Unicode Standard that says which runs
# of bytes are well formed. Encode agrees on all of them but the code
# points that are no character, which the standard lets text carry.
{
    my $well = qr/\A(?:[\x01-\x7F]|[\xC2-\xDF][\x80-\xBF]|\xE0[\xA0-\xBF][\x80-\xBF]|[\xE1-\xEC\xEE\xEF][\x80-\xBF]{2}|\xED[\x80-\x9F][\x80-\xBF]
                     |\xF0[\x90-\xBF][\x80-\xBF]{2}|[\xF1-\xF3][\x80-\xBF]{3}|\xF4[\x80-\x8F][\x80-\xBF]{2})*\z/x;
    my @cases = (
        '', 'plain', "\x7F", "\xC2\x80", "\xDF\xBF", "\xE0\xA0\x80", "\xEF\xBF\xBD", "\xED\x9F\xBF", "\xEE\x80\x80", "\xF0\x90\x80\x80", "\xF4\x8F\xBF\xBD",
        "\x80", "\xBF", "\xC0\x80", "\xC1\xBF", "\xC2", "\xC2\x41", "\xE0\x80\x80", "\xE0\x9F\xBF", "\xE0\xA0", "\xE0\xA0\x41", "\xED\xA0\x80", "\xED\xBF\xBF",
        "\xF0\x80\x80\x80", "\xF0\x8F\xBF\xBF", "\xF0\x90\x80", "\xF4\x90\x80\x80", "\xF5\x80\x80\x80", "\xF8\x88\x80\x80\x80", "\xFF", "ab\xE2\x82", "a\xE2\x82\xACb",
        "\xEF\xBF\xBF", "\xF4\x8F\xBF\xBF", "\xEF\xB7\x90",
    );
    my %no_character = map { $_ => 1 } "\xEF\xBF\xBF", "\xF4\x8F\xBF\xBF", "\xEF\xB7\x90";
    my ($wrong, $apart, $held) = (0, 0, 0);
    for my $bytes (@cases) {
        my $copy = $bytes;
        my $strict = eval { Encode::decode('UTF-8', $copy, Encode::FB_CROAK()); 1 } ? 1 : 0;
        my $ours = Video::Frames::_text(held => $bytes);
        $wrong++ if $ours != ($bytes =~ $well ? 1 : 0);
        $held += $ours if $no_character{$bytes};
        $apart++ if $ours != $strict && !$no_character{$bytes};
    }
    is($wrong, 0, scalar(@cases) . ' runs of bytes are UTF-8, or are not, as the table of the standard says');
    is_deeply([ $apart, $held ], [ 0, 3 ], 'Encode says the same of all but the three that are no character, which are held here whatever a version of Encode says of them');
    is(Video::Frames::_text(held => "a\0b"), 0, 'text with a zero byte is not held');
}

# UTF-16 of both orders is turned to the UTF-8 of the same characters. The
# units are made here, and are those Encode makes where a text has no code
# point that is no character, of which versions of Encode say different
# things.
{
    my $units = sub {
        my ($text, $little) = @_;
        my $two = $little ? 'v' : 'n';
        return join '', map { my $c = ord; $c < 0x10000 ? pack($two, $c) : pack("$two$two", 0xD800 + (($c - 0x10000) >> 10), 0xDC00 + (($c - 0x10000) & 0x3FF)) } split //, $text;
    };
    no warnings 'utf8';
    my @texts = ('plain', "caf\x{E9}", "\x{20AC}100", "\x{1F337} tulip \x{10FFFF}", "\x{7FF}\x{800}\x{FFFF}\x{10000}", '');
    my ($wrong, $apart) = (0, 0);
    for my $text (@texts) {
        my $want = $text;
        utf8::encode($want);
        $wrong++ if Video::Frames::_text(utf16 => $units->($text, 0), 0) ne $want;
        $wrong++ if Video::Frames::_text(utf16 => $units->($text, 1), 1) ne $want;
        next if grep { $_ == 0xFFFF || $_ == 0x10FFFF } map { ord } split //, $text;
        $apart++ if $units->($text, 0) ne Encode::encode('UTF-16BE', $text) || $units->($text, 1) ne Encode::encode('UTF-16LE', $text) || $want ne Encode::encode('UTF-8', $text);
    }
    is($wrong, 0, 'text in UTF-16 of both orders, with characters outside the first plane, is the UTF-8 of the same characters');
    is($apart, 0, 'and Encode makes the same units and the same UTF-8');
    is(Video::Frames::_text(utf16 => "\0a\0b\0\0\0c", 0), 'ab', 'it ends at a unit of nought');
    is(Video::Frames::_text(utf16 => "\0a\0b\0", 0), 'ab', 'half a unit at the end is left');
    is(Video::Frames::_text(utf16 => "\xD8\x3C\0a", 0), "\xEF\xBF\xBDa", 'the first half of a pair by itself is U+FFFD');
    is(Video::Frames::_text(utf16 => "\xDF\x37\0a", 0), "\xEF\xBF\xBDa", 'and so is the second half');
    is(Video::Frames::_text(utf16 => "\0a\xD8\x3C", 0), "a\xEF\xBF\xBD", 'and a first half at the end');
    like((eval { Video::Frames::_text(sideways => 'x'); 1 } ? '' : $@), qr/\A_text: no such thing as sideways/, 'the door says what it does not know');
}

# What kind of picture bytes begin as.
{
    is(Video::Frames::_text(picture => MetaReference::jpeg()), 13, 'the first bytes of a JPEG');
    is(Video::Frames::_text(picture => MetaReference::png()), 14, 'of a PNG');
    is(Video::Frames::_text(picture => 'GIF89a..........'), 0, 'of a GIF');
    is(Video::Frames::_text(picture => ''), 0, 'and of nothing');
    is(Video::Frames::_text(picture => "\xFF\xD8"), 0, 'two bytes are not a JPEG');
    is(Video::Frames::_text(picture => "\x89PNG\r\n\x1A"), 0, 'and seven are not a PNG');
}

# The door that hands a list over says what it will not take.
{
    for my $case ([ 'a list that is no list', 'items', qr/\A_items: items are a list/ ],
                  [ 'an item that is no hash', [ 'title' ], qr/\A_items: item 0 is not a hash/ ],
                  [ 'a number that is a word', [ { kind => 'tag' } ], qr/\A_items: kind of item 0 is a whole number/ ],
                  [ 'a number under nought', [ { kind => 1, number => -1 } ], qr/\A_items: number of item 0 is a whole number/ ]) {
        my ($what, $given, $want) = @$case;
        my $lived = eval { no warnings; Video::Frames::_items($given); 1 };
        like($lived ? 'nothing was refused' : $@, $want, "$what is refused in words");
    }
    my @sparse;
    $sparse[1] = MetaReference::text(title => 'x');
    like((eval { Video::Frames::_items(\@sparse); 1 } ? '' : $@), qr/\A_items: item 0 is not a hash/, 'and so is a list with an item missing');
}

done_testing;
