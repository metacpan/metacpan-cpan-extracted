#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels qw(metadata);

# What a file says beside its pixels, read from bytes that may be anything.
#
# First every file of t/data/meta is spoiled: cut short at every place, or
# at a hundred where it is long, and then with bytes of it changed. Whatever
# is given, the answer is a hash of the shape the answer has, or undef where
# the bytes no longer begin as a picture's file: never a croak, and never
# anything else. And a file that is cut short says no more than it said
# whole: each thing found in it is a thing the whole file has.
#
# Then files are made here, by hand, each wrong in one chosen way, and what
# is found in each is what the rules say: what is not sound is passed over,
# what cannot be walked past ends the walk, and what was found before that
# is kept. Among them are the files that are made to use up memory, a small
# stream that says it holds a great deal and a great many pieces of nothing.
#
# What is random is drawn from a seed, by sums that give the same numbers on
# every perl. The seed is printed, and IMGPIX_SEED in the environment gives
# another.

eval { alarm 900 };

my $dir = 't/data/meta';

my $state = ($ENV{IMGPIX_SEED} // 20261206) % 4294967296;
note("what is random is drawn from the seed $state");
sub number {
    $state = ($state * 1664525 + 1013904223) % 4294967296;
    return $state >> 8;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# What is wrong with the shape of an answer: nothing, where it is a hash of
# the four names and no other, each of them what it should be.
sub misshapen {
    my ($meta) = @_;
    return 'not a hash' unless ref $meta eq 'HASH';
    my @wrong = map { "a name that is none of the four: $_" } grep { !/\A(?:exif|icc|xmp|text)\z/ } sort keys %$meta;
    for my $name (grep { exists $meta->{$_} } qw(exif icc xmp)) {
        my $bytes = $meta->{$name};
        push @wrong, "$name is not bytes that hold something" if !defined $bytes || ref $bytes || utf8::is_utf8($bytes) || !length $bytes;
    }
    return @wrong unless exists $meta->{text};
    return (@wrong, 'text is not a list of something') unless ref $meta->{text} eq 'ARRAY' && @{ $meta->{text} };
    push @wrong, 'text is a list of more than 1024' if @{ $meta->{text} } > 1024;
    for my $piece (@{ $meta->{text} }) {
        push @wrong, 'a piece of text is not a hash' and next unless ref $piece eq 'HASH';
        push @wrong, 'a piece of text is not a keyword and a text'
            unless defined $piece->{keyword} && length $piece->{keyword} && defined $piece->{text}
                && !grep { !/\A(?:keyword|text|language|translated)\z/ || ref $piece->{$_} || utf8::is_utf8($piece->{$_}) } keys %$piece;
    }
    return @wrong;
}

# An answer as one string, so that two can be held against each other.
sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return '{' . join(',', map { "$_=" . flat($thing->{$_}) } sort keys %$thing) . '}' if ref $thing eq 'HASH';
    return unpack 'H*', $thing;
}

my (%answers, @other);
sub read_as_anything {
    my ($what, $bytes) = @_;
    my $meta;
    if (!eval { $meta = metadata($bytes); 1 }) {
        push @other, "$what: died: $@";
        return;
    }
    if (!defined $meta) {
        $answers{'no file of a picture'}++;
        return;
    }
    my @wrong = misshapen($meta);
    push @other, "$what: @wrong" if @wrong;
    $answers{ %$meta ? 'something' : 'nothing' }++;
    return $meta;
}

# ---- every file, spoiled -------------------------------------------------------

my @names;
{
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^[#=~]/ || $line !~ /\S/;
        push @names, (split ' ', $line)[0];
    }
    close $list;
}
is(scalar @names, 41, 'there are forty-one files to spoil');

my (@more, @no_kind, $cuts);
for my $name (@names) {
    my $bytes = slurp("$dir/$name");
    my $n     = length $bytes;
    my $whole = metadata($bytes);
    my %has   = map { $_ => 1 } map { flat($_) } @{ $whole->{text} || [] };

    # Cut short, at every place where the file is short and at a hundred
    # where it is long.
    my $step = $n <= 2500 ? 1 : int($n / 100);
    for (my $at = 0; $at < $n; $at += $step) {
        my $meta = read_as_anything("$name cut to $at", substr $bytes, 0, $at);
        $cuts++;
        # Twelve bytes are as many as the longest beginning of the five.
        push @no_kind, "$name cut to $at" if $at >= 12 && !defined $meta;
        next unless $meta;
        push @more, "$name cut to $at: another $_" for grep { exists $meta->{$_} && $meta->{$_} ne ($whole->{$_} // '') } qw(exif icc xmp);
        push @more, "$name cut to $at: another piece of text" if grep { !$has{ flat($_) } } @{ $meta->{text} || [] };
        push @more, "$name cut to $at: more pieces of text" if @{ $meta->{text} || [] } > @{ $whole->{text} || [] };
    }

    # A byte changed, at a hundred places.
    my $stride = int($n / 100) || 1;
    for (my $at = number() % $stride; $at < $n; $at += $stride) {
        my $changed = $bytes;
        substr($changed, $at, 1) = chr(ord(substr $bytes, $at, 1) ^ (0xFF, 0x01, 0x80)[ $at % 3 ]);
        read_as_anything("$name with byte $at changed", $changed);
    }
    # One to four bytes given any value, twenty times over.
    for my $time (1 .. 20) {
        my $changed = $bytes;
        my @where;
        for (1 .. 1 + number() % 4) {
            push @where, number() % $n;
            substr($changed, $where[-1], 1) = chr(number() & 255);
        }
        read_as_anything("$name with bytes @where given other values", $changed);
    }
}

# How each kind begins, and then anything at all.
for my $begin ("\x89PNG\r\n\x1a\n", "\xFF\xD8\xFF", 'GIF89a', 'GIF87a', 'BM', "RIFF\x40\x01\0\0WEBPVP8X", "RIFF\x40\x01\0\0WEBPVP8 ") {
    for my $time (1 .. 200) {
        my $tail = join '', map { chr(number() & 255) } 1 .. number() % 400;
        read_as_anything('what begins ' . unpack('H*', $begin) . ' and goes on for ' . length($tail), $begin . $tail);
    }
}

my $total = 0;
$total += $_ for values %answers;
is_deeply(\@other, [], "each of $total readings of what may be anything gave a hash of the shape the answer has, or undef");
cmp_ok($total, '>', 20_000, 'and there were more than twenty thousand of them');
cmp_ok($answers{$_} // 0, '>', 100, "more than a hundred were answered with $_: " . ($answers{$_} // 0)) for 'something', 'nothing', 'no file of a picture';
is_deeply(\@more, [], "a file cut short, which was tried $cuts times, says nothing that it did not say whole");
is_deeply(\@no_kind, [], 'and is still a file of its kind while it has the bytes that say which kind that is');

# ---- files made here, each wrong in one way --------------------------------------

# The check that ends a chunk of a PNG, worked a bit at a time from its
# polynomial as the PNG specification gives it.
sub crc {
    my ($bytes) = @_;
    my $crc = 0xFFFFFFFF;
    for my $byte (unpack 'C*', $bytes) {
        $crc ^= $byte;
        $crc = $crc & 1 ? ($crc >> 1) ^ 0xEDB88320 : $crc >> 1 for 1 .. 8;
    }
    return $crc ^ 0xFFFFFFFF;
}

# The check that ends a stream, and a stream with nothing packed in it.
sub adler {
    my ($low, $high) = (1, 0);
    for my $byte (unpack 'C*', $_[0]) {
        $low  = ($low + $byte) % 65521;
        $high = ($high + $low) % 65521;
    }
    return pack 'n n', $high, $low;
}
sub stream {
    my ($bytes) = @_;
    my @pieces = length $bytes ? unpack('(a65535)*', $bytes) : ('');
    my $blocks = join '', map { chr($_ == $#pieces ? 1 : 0) . pack('v v', length $pieces[$_], 0xFFFF ^ length $pieces[$_]) . $pieces[$_] } 0 .. $#pieces;
    return "\x78\x01" . $blocks . adler($bytes);
}

# A stream of one letter said over and over: a letter, then the same letter
# copied 258 at a time, then some more of it one at a time, in the fixed
# codes of RFC 1951. A copy is thirteen bits, so this is a small stream that
# says it holds a great deal. Its check is worked out and not summed: the
# two sums of n of one letter are a product and a sum of products.
sub code { my ($value, $count) = @_; return join '', map { ($value >> $_) & 1 } reverse 0 .. $count - 1 }
sub said_over {
    my ($length) = @_;
    my $copies = int(($length - 1) / 258);
    my $bits   = '1' . '10' . code(0x30 + 97, 8) . (code(0xC0 + 5, 8) . code(0, 5)) x $copies . code(0x30 + 97, 8) x ($length - 1 - 258 * $copies) . code(0, 7);
    my ($low, $high) = (1, 0);
    {
        use bigint;
        $low  = (1 + 97 * $length) % 65521;
        $high = ($length + 97 * $length * ($length + 1) / 2) % 65521;
    }
    return "\x78\x01" . pack('b*', $bits) . pack('n n', "$high", "$low");
}

sub chunk { my ($name, $data, $wrong) = @_; return pack('N', length $data) . $name . $data . pack('N', crc($name . $data) ^ ($wrong // 0)) }
sub png   { return "\x89PNG\r\n\x1a\n" . chunk('IHDR', pack 'N N C5', 1, 1, 8, 0, 0, 0, 0) . join('', @_) . chunk('IEND', '') }
sub text  { my ($keyword, $text) = @_; return chunk('tEXt', "$keyword\0$text") }

sub segment { my ($marker, $payload) = @_; return "\xFF" . chr($marker) . pack('n', 2 + length $payload) . $payload }
sub jpeg    { return "\xFF\xD8" . join('', @_) . "\xFF\xD9" }

sub blocks { my ($bytes) = @_; return join('', map { chr(length $_) . $_ } unpack '(a255)*', $bytes) . "\0" }
sub gif    { return 'GIF89a' . pack('v v C3', 1, 1, 0, 0, 0) . join('', @_) . ';' }

# A file with other bytes where its own end was.
sub ended { my ($file, $end, $with) = @_; $file =~ s/$end/$with/ or die 'the file has no such end'; return $file }
my $trail = "\x01" . join('', map { chr(255 - $_) } 0 .. 254) . "\0\0";

sub riff_chunk { my ($name, $data) = @_; return $name . pack('V', length $data) . $data . (length($data) & 1 ? "\0" : '') }
sub webp       { my $chunks = join '', @_; return 'RIFF' . pack('V', 4 + length $chunks) . 'WEBP' . $chunks }
my $canvas = riff_chunk('VP8X', "\0" x 10);

# What is found, said shortly: each of the three as its bytes, and the text
# as keyword=text, with what is long said by its length.
sub found {
    my ($bytes) = @_;
    my $meta;
    return "died: $@" unless eval { $meta = metadata($bytes); 1 };
    return 'undef' unless defined $meta;
    my $short = sub { my ($s) = @_; return length $s > 40 ? length($s) . ' bytes' : $s };
    return join ' | ', (map { "$_: " . $short->($meta->{$_}) } grep { exists $meta->{$_} } qw(exif icc xmp)),
        map { my $piece = $_; join ' ', "$piece->{keyword}=" . $short->($piece->{text}), map { "$_ " . $short->($piece->{$_}) } grep { exists $piece->{$_} } qw(language translated) } @{ $meta->{text} || [] };
}

my $after = text('After', 'still read');
my $tiff  = "II\x2A\0\x08\0\0\0\0\0";
my @cases = (
    # ---- a PNG
    [ 'a PNG with a chunk of text and one after it', png(text('Title', 'sound'), $after), 'Title=sound | After=still read' ],
    [ 'a chunk of text whose check is wrong by a bit is passed over', png(text('Title', 'sound'), chunk('tEXt', "Bad\0words", 1), $after), 'Title=sound | After=still read' ],
    [ 'and so is one whose check is wrong in its highest bit', png(chunk('tEXt', "Bad\0words", 0x80000000), $after), 'After=still read' ],
    [ 'a keyword of no letters is none', png(text('', 'words'), $after), 'After=still read' ],
    [ 'a keyword of 79 letters is the longest there is', png(text('k' x 79, 'words'), $after), ('k' x 79) . '=words | After=still read' ],
    [ 'and one of 80 is none', png(text('k' x 80, 'words'), $after), 'After=still read' ],
    [ 'text with no zero byte after its keyword is none', png(chunk('tEXt', 'no end to the keyword'), $after), 'After=still read' ],
    [ 'text of no bytes at all is none', png(chunk('tEXt', ''), $after), 'After=still read' ],
    [ 'text with a zero byte in it is kept as it is', png(text('Title', "two\0parts")), "Title=two\0parts" ],
    [ 'packed text is unpacked', png(chunk('zTXt', "Title\0\0" . stream('packed words')), $after), 'Title=packed words | After=still read' ],
    [ 'packed text that holds nothing is text of nothing', png(chunk('zTXt', "Title\0\0" . stream('')), $after), 'Title= | After=still read' ],
    [ 'packed text packed in a way that is not the one way there is, is passed over', png(chunk('zTXt', "Title\0\1" . stream('packed words')), $after), 'After=still read' ],
    [ 'packed text whose stream is no stream is passed over', png(chunk('zTXt', "Title\0\0not a stream at all"), $after), 'After=still read' ],
    [ 'and so is one whose stream is cut short', png(chunk('zTXt', "Title\0\0" . substr(stream('packed words'), 0, -5)), $after), 'After=still read' ],
    [ 'and one whose stream has a wrong check', png(chunk('zTXt', "Title\0\0" . substr(stream('packed words'), 0, -1) . 'x'), $after), 'After=still read' ],
    [ 'and one with nothing after its keyword', png(chunk('zTXt', "Title\0"), $after), 'After=still read' ],
    [ 'and one that holds nothing and has a wrong check, for which no room was ever made', png(chunk('zTXt', "Title\0\0" . substr(stream(''), 0, -1) . 'x'), $after), 'After=still read' ],
    [ 'text that says what its letters are', png(chunk('iTXt', "Title\0\0\0en\0Titre\0words")), 'Title=words language en translated Titre' ],
    [ 'and the same packed', png(chunk('iTXt', "Title\0\1\0en\0Titre\0" . stream('words'))), 'Title=words language en translated Titre' ],
    [ 'such text that says it is packed in neither of the two ways is passed over', png(chunk('iTXt', "Title\0\2\0en\0Titre\0words"), $after), 'After=still read' ],
    [ 'and so is such text packed in a way that is not the one way', png(chunk('iTXt', "Title\0\1\1en\0Titre\0" . stream('words')), $after), 'After=still read' ],
    [ 'and such text whose language has no end', png(chunk('iTXt', "Title\0\0\0en"), $after), 'After=still read' ],
    [ 'and such text whose translated keyword has no end', png(chunk('iTXt', "Title\0\0\0en\0Titre"), $after), 'After=still read' ],
    [ 'and such text that stops after its keyword', png(chunk('iTXt', "Title\0\0"), $after), 'After=still read' ],
    [ 'and such text, packed, whose stream is no stream', png(chunk('iTXt', "Title\0\1\0\0\0not a stream at all"), $after), 'After=still read' ],
    [ 'such text with neither language nor translation has neither', png(chunk('iTXt', "Title\0\0\0\0\0words")), 'Title=words' ],
    [ 'and such text of no words is text of nothing', png(chunk('iTXt', "Title\0\0\0\0\0"), $after), 'Title= | After=still read' ],
    [ 'with its language and its translation all the same', png(chunk('iTXt', "Title\0\0\0en\0Titre\0")), 'Title= language en translated Titre' ],
    [ 'a packet is the text filed under the keyword XMP has', png(chunk('iTXt', "XML:com.adobe.xmp\0\0\0\0\0<x/>"), $after), 'xmp: <x/> | After=still read' ],
    [ 'the first packet is the one', png(chunk('iTXt', "XML:com.adobe.xmp\0\0\0\0\0<x/>"), chunk('iTXt', "XML:com.adobe.xmp\0\0\0\0\0<y/>")), 'xmp: <x/>' ],
    [ 'a packet of nothing is none, and the next is the one', png(chunk('iTXt', "XML:com.adobe.xmp\0\0\0\0\0"), chunk('iTXt', "XML:com.adobe.xmp\0\0\0\0\0<y/>")), 'xmp: <y/>' ],
    [ 'a packet filed under that keyword in an older chunk is text', png(text('XML:com.adobe.xmp', '<x/>')), 'XML:com.adobe.xmp=<x/>' ],
    [ 'a profile is unpacked', png(chunk('iCCP', "a name\0\0" . stream('a profile'))), 'icc: a profile' ],
    [ 'the first profile is the one', png(chunk('iCCP', "a name\0\0" . stream('a profile')), chunk('iCCP', "a name\0\0" . stream('another'))), 'icc: a profile' ],
    [ 'a profile with no name is none', png(chunk('iCCP', "\0\0" . stream('a profile')), $after), 'After=still read' ],
    [ 'nor is one packed in a way that is not the one way', png(chunk('iCCP', "a name\0\1" . stream('a profile')), $after), 'After=still read' ],
    [ 'nor one whose stream is no stream, and the next is the one', png(chunk('iCCP', "a name\0\0no stream"), chunk('iCCP', "a name\0\0" . stream('another'))), 'icc: another' ],
    [ 'nor one that holds nothing', png(chunk('iCCP', "a name\0\0" . stream('')), $after), 'After=still read' ],
    [ 'an Exif block is as it is stored', png(chunk('eXIf', $tiff)), "exif: $tiff" ],
    [ 'the first Exif block that holds something is the one', png(chunk('eXIf', ''), chunk('eXIf', $tiff), chunk('eXIf', 'another')), "exif: $tiff" ],
    [ 'one that is the six bytes of a JPEG and no more holds nothing', png(chunk('eXIf', "Exif\0\0"), $after), 'After=still read' ],
    [ 'a chunk that is none of these is passed over, whatever is in it', png(chunk('tIME', 'Title' . "\0" . 'words'), chunk('teXt', "Title\0words"), $after), 'After=still read' ],
    [ 'a chunk that says it is longer than the file ends the walk, and what was found is kept',
      ended(png(text('Title', 'sound')), qr/\x00\x00\x00\x00IEND.{4}\z/s, pack('N', 1000) . "tEXtAfter\0not all here"), 'Title=sound' ],
    [ 'nothing is looked at after the chunk that ends the file', png(text('Title', 'sound')) . text('After', 'the end'), 'Title=sound' ],
    [ 'a PNG that stops in the middle of the four bytes of a length says what it said before', substr(png(text('Title', 'sound'), $after), 0, 8 + 25 + 23 + 2), 'Title=sound' ],

    # ---- a JPEG
    [ 'a JPEG with a comment and one after it', jpeg(segment(0xFE, 'sound'), segment(0xFE, 'still read')), 'Comment=sound | Comment=still read' ],
    [ 'a segment that says it is shorter than its own length ends the walk', jpeg(segment(0xFE, 'sound'), "\xFF\xFE\0\1", segment(0xFE, 'not reached')), 'Comment=sound' ],
    [ 'and so does one that says it is longer than the file', jpeg(segment(0xFE, 'sound'), "\xFF\xFE\xFF\xFF" . 'not all here'), 'Comment=sound' ],
    [ 'and one whose length is cut off', "\xFF\xD8" . segment(0xFE, 'sound') . "\xFF\xFE\0", 'Comment=sound' ],
    [ 'bytes that are no marker are stepped over, as the decoder steps over them', jpeg(segment(0xFE, 'sound'), 'stray', "\xFF\xFF\xFF", segment(0xFE, 'still read')), 'Comment=sound | Comment=still read' ],
    [ 'the markers that have no length have none', jpeg("\xFF\xD0\xFF\xD7\xFF\x01\xFF\xD8", segment(0xFE, 'still read')), 'Comment=still read' ],
    [ 'a byte of all ones with a zero after it, as a picture has, is no marker', jpeg(segment(0xDA, "\0" x 6), "\xFF\x00\xFE\x00\x09\xFF\x00", segment(0xFE, 'after the picture')), 'Comment=after the picture' ],
    [ 'nothing is looked at after the marker that ends the file', jpeg(segment(0xFE, 'sound')) . segment(0xFE, 'after the end'), 'Comment=sound' ],
    [ 'an Exif segment is its block without the six bytes', jpeg(segment(0xE1, "Exif\0\0$tiff")), "exif: $tiff" ],
    [ 'one that is the six bytes and no more is the Exif segment, and holds nothing, and the next is not looked at',
      jpeg(segment(0xE1, "Exif\0\0"), segment(0xE1, "Exif\0\0$tiff")), '' ],
    [ 'five of the six bytes are not the six', jpeg(segment(0xE1, "Exif\0"), segment(0xE1, "Exif\0\0$tiff")), "exif: $tiff" ],
    [ 'nor are the six with other letters', jpeg(segment(0xE1, "EXIF\0\0$tiff")), '' ],
    [ 'an Exif block in a segment of another number is none', jpeg(segment(0xE2, "Exif\0\0$tiff")), '' ],
    [ 'a packet is what follows the words that say it is one', jpeg(segment(0xE1, "http://ns.adobe.com/xap/1.0/\0<x/>")), 'xmp: <x/>' ],
    [ 'and a packet of nothing is none, and the next is the one', jpeg(segment(0xE1, "http://ns.adobe.com/xap/1.0/\0"), segment(0xE1, "http://ns.adobe.com/xap/1.0/\0<y/>")), 'xmp: <y/>' ],
    [ 'those words without the zero byte after them are not those words', jpeg(segment(0xE1, 'http://ns.adobe.com/xap/1.0/<x/>')), '' ],
    [ 'a profile in one piece', jpeg(segment(0xE2, "ICC_PROFILE\0\1\1a profile")), 'icc: a profile' ],
    [ 'a profile in 255 pieces, which is as many as there can be', jpeg(map { segment(0xE2, "ICC_PROFILE\0" . chr($_) . "\xFF" . chr(64 + $_ % 26)) } reverse 1 .. 255), 'icc: 255 bytes' ],
    [ 'a piece too short to say which it is, is no piece', jpeg(segment(0xE2, "ICC_PROFILE\0\1")), '' ],
    [ 'a profile whose pieces all hold nothing is none', jpeg(segment(0xE2, "ICC_PROFILE\0\1\2"), segment(0xE2, "ICC_PROFILE\0\2\2")), '' ],
    [ 'a profile with a piece of nothing among its pieces is the rest', jpeg(segment(0xE2, "ICC_PROFILE\0\1\2"), segment(0xE2, "ICC_PROFILE\0\2\2all of it")), 'icc: all of it' ],
    [ 'a profile whose pieces say there are none of them is none', jpeg(segment(0xE2, "ICC_PROFILE\0\1\0a profile")), '' ],
    [ 'a JPEG that is its first two bytes and a third says nothing', "\xFF\xD8\xFF", '' ],

    # ---- a GIF
    [ 'a GIF with a comment and one after it', gif("\x21\xFE" . blocks('sound'), "\x21\xFE" . blocks('still read')), 'Comment=sound | Comment=still read' ],
    [ 'a GIF with a table of colours for its screen is walked from the end of the table',
      'GIF89a' . pack('v v C3', 1, 1, 0x81, 0, 0) . ("\x21\xFE\0" x 4) . "\x21\xFE" . blocks('after twelve bytes of colours') . ';', 'Comment=after twelve bytes of colours' ],
    [ 'a picture is stepped over by its blocks, and its own table of colours with it',
      gif("\x2C" . pack('v4 C', 0, 0, 1, 1, 0x80) . ("\x21\xFE\x01" x 2) . "\x02" . blocks("\x21\xFE\x05never"), "\x21\xFE" . blocks('after the picture')), 'Comment=after the picture' ],
    [ 'a block that says it is longer than the file ends the walk', ended(gif("\x21\xFE" . blocks('sound')), qr/;\z/, "\x21\xFE\x40short"), 'Comment=sound' ],
    [ 'and so does a run of blocks with no end', ended(gif("\x21\xFE" . blocks('sound')), qr/;\z/, "\x21\xFE\x05short"), 'Comment=sound' ],
    [ 'and a byte that begins nothing a GIF has', gif("\x21\xFE" . blocks('sound'), "\x99", "\x21\xFE" . blocks('not reached')), 'Comment=sound' ],
    [ 'and a picture that is cut off in what is said of it', ended(gif("\x21\xFE" . blocks('sound')), qr/;\z/, "\x2C\0\0\0\0"), 'Comment=sound' ],
    [ 'and a picture whose table of colours is not all there', ended(gif("\x21\xFE" . blocks('sound')), qr/;\z/, "\x2C" . pack('v4 C', 0, 0, 1, 1, 0x87) . 'few'), 'Comment=sound' ],
    [ 'nothing is looked at after the byte that ends the file', gif("\x21\xFE" . blocks('sound')) . "\x21\xFE" . blocks('after the end'), 'Comment=sound' ],
    [ 'an extension that is none of these is passed over', gif("\x21\xF9" . blocks("\0\0\0\0"), "\x21\x01" . blocks('plain text'), "\x21\xFF" . blocks('NETSCAPE2.0') . "\x21\xFE" . blocks('still read')), 'Comment=still read' ],
    [ 'a packet is what lies before the 258 bytes', gif("\x21\xFF\x0BXMP DataXMP<x/>$trail"), 'xmp: <x/>' ],
    [ 'the first packet is the one', gif("\x21\xFF\x0BXMP DataXMP<x/>$trail", "\x21\xFF\x0BXMP DataXMP<y/>$trail"), 'xmp: <x/>' ],
    [ 'a packet of nothing is none, and the next is the one', gif("\x21\xFF\x0BXMP DataXMP$trail", "\x21\xFF\x0BXMP DataXMP<y/>$trail"), 'xmp: <y/>' ],
    [ 'the 258 bytes with their first wrong are not the 258', gif("\x21\xFF\x0BXMP DataXMP<x/>" . "\x02" . substr($trail, 1)), '' ],
    [ 'nor with one in their middle wrong', gif("\x21\xFF\x0BXMP DataXMP<x/>" . (substr($trail, 0, 130) . "\x7D" . substr($trail, 131))), '' ],
    [ 'nor with their last but one wrong, where a reader of blocks then goes on', gif("\x21\xFF\x0BXMP DataXMP<x/>" . substr($trail, 0, 256) . "\x01\x00\x00"), '' ],
    [ 'a packet in blocks, with fewer than 258 bytes after the name, is none', gif("\x21\xFF\x0BXMP DataXMP" . blocks('<x/>')), '' ],
    [ 'a profile is its blocks put end to end', gif("\x21\xFF\x0BICCRGBG1012" . blocks('a profile ' x 60)), 'icc: 600 bytes' ],
    [ 'the first profile is the one', gif("\x21\xFF\x0BICCRGBG1012" . blocks('a profile'), "\x21\xFF\x0BICCRGBG1012" . blocks('another')), 'icc: a profile' ],
    [ 'a profile of no blocks is none, and the next is the one', gif("\x21\xFF\x0BICCRGBG1012\0", "\x21\xFF\x0BICCRGBG1012" . blocks('another')), 'icc: another' ],
    [ 'a name of ten letters or of twelve is not a name of eleven',
      gif("\x21\xFF\x0AICCRGBG101" . blocks('a profile'), "\x21\xFF\x0CICCRGBG1012x" . blocks('a profile'), "\x21\xFF\x0CXMP DataXMPx<x/>$trail"), '' ],
    [ 'a GIF that is its thirteen bytes and no more says nothing', 'GIF89a' . pack('v v C3', 1, 1, 0, 0, 0), '' ],
    [ 'and so does one that is shorter than that', 'GIF89a' . "\1\0", '' ],

    # ---- a WebP
    [ 'a WebP of the long form with all three', webp($canvas, riff_chunk('ICCP', 'a profile'), riff_chunk('VP8L', 'pixels'), riff_chunk('EXIF', $tiff), riff_chunk('XMP ', '<x/>')), "exif: $tiff | icc: a profile | xmp: <x/>" ],
    [ 'a WebP of the short form has nowhere for any of it, whatever comes after its picture', webp(riff_chunk('VP8L', 'pixels'), riff_chunk('EXIF', $tiff), riff_chunk('XMP ', '<x/>')), '' ],
    [ 'the first of each is the one', webp($canvas, riff_chunk('ICCP', 'a profile'), riff_chunk('ICCP', 'another'), riff_chunk('XMP ', '<x/>'), riff_chunk('XMP ', '<y/>')), 'icc: a profile | xmp: <x/>' ],
    [ 'one of nothing is none, and the next is the one', webp($canvas, riff_chunk('EXIF', ''), riff_chunk('EXIF', "Exif\0\0"), riff_chunk('EXIF', $tiff), riff_chunk('ICCP', ''), riff_chunk('ICCP', 'another')), "exif: $tiff | icc: another" ],
    [ 'a chunk of an odd length has a byte after it that is no part of it', webp($canvas, riff_chunk('ICCP', 'odd'), riff_chunk('XMP ', '<x/>')), 'icc: odd | xmp: <x/>' ],
    [ 'and the last chunk of a file may be of an odd length with no byte after it', 'RIFF' . pack('V', 4 + 18 + 11) . 'WEBP' . $canvas . 'ICCP' . pack('V', 3) . 'odd', 'icc: odd' ],
    [ 'a chunk that says it is longer than the file ends the walk', webp($canvas, riff_chunk('XMP ', '<x/>'), 'ICCP' . pack('V', 1000) . 'not all here'), 'xmp: <x/>' ],
    [ 'what lies past the length the file gives for itself is no part of it', 'RIFF' . pack('V', 4 + 18) . 'WEBP' . $canvas . riff_chunk('XMP ', '<x/>'), '' ],
    [ 'a file that is shorter than the length it gives is walked as far as it goes', 'RIFF' . pack('V', 5000) . 'WEBP' . $canvas . riff_chunk('XMP ', '<x/>'), 'xmp: <x/>' ],
    [ 'a file that gives a length too short to hold its own name says nothing', 'RIFF' . pack('V', 3) . 'WEBP' . $canvas . riff_chunk('XMP ', '<x/>'), '' ],
    [ 'the names of chunks are their letters as they are written', webp($canvas, riff_chunk('exif', $tiff), riff_chunk('XMP', '<x/>'), riff_chunk('Iccp', 'a profile')), '' ],
    [ 'nothing inside a frame of a picture that moves is looked at', webp($canvas, riff_chunk('ANMF', ("\0" x 16) . riff_chunk('XMP ', '<x/>'))), '' ],
);
for my $case (@cases) {
    my ($what, $bytes, $holds) = @$case;
    is(found($bytes), $holds, $what);
}

# ---- files made to use up memory ----------------------------------------------------

{
    # Sixteen MiB is the most that is unpacked out of one file. A stream that
    # holds exactly that is unpacked, and one that holds a byte more is not.
    my $most  = 16_777_216;
    my $whole = said_over($most);
    cmp_ok(length $whole, '<', 110_000, 'a stream of ' . length($whole) . ' bytes says it holds 16 MiB of one letter');
    is_deeply([ Image::Pixels::_inflate_length($whole, $most) ], [ 'ok', $most ], 'and does');
    my $meta = metadata(png(chunk('iCCP', "a name\0\0$whole"), $after));
    ok(defined $meta->{icc} && length $meta->{icc} == $most && $meta->{icc} !~ /[^a]/, 'a profile of exactly 16 MiB is unpacked whole');
    is_deeply($meta->{text}, [ { keyword => 'After', text => 'still read' } ], 'and the text after it is read');
    undef $meta;

    Image::Pixels::_allocator_hook(-1);
    my $said  = found(png(chunk('iCCP', "a name\0\0" . said_over($most + 1))));
    my $asked = Image::Pixels::_allocator_calls();
    Image::Pixels::_allocator_restore();
    is($said, '', 'a profile of one byte more is passed over');
    is($asked, 0, 'and no memory was asked for on its account');

    Image::Pixels::_allocator_hook(-1);
    $said  = found(png(chunk('zTXt', "Title\0\0" . said_over(200_000_000)), chunk('iTXt', "Title\0\1\0\0\0" . said_over(200_000_000)), $after));
    $asked = Image::Pixels::_allocator_calls();
    Image::Pixels::_allocator_restore();
    is($said, 'After=still read', 'text that says it holds two hundred million letters is passed over, twice, and what comes after it is read');
    is($asked, 2, 'with memory asked for twice, both times for the text that was kept');

    # The 16 MiB are for the whole file and not for each stream of it.
    my $third = said_over(6_000_000);
    $meta = metadata(png(map { chunk('zTXt', "Part $_\0\0$third") } 1 .. 3));
    is(join(' ', map { "$_->{keyword}:" . length $_->{text} } @{ $meta->{text} }), 'Part 1:6000000 Part 2:6000000',
        'of three streams of six million letters the first two are unpacked, which is twelve, and the third, which would make eighteen, is passed over');
    $meta = metadata(png((map { chunk('zTXt', "Part $_\0\0$third") } 1 .. 3), chunk('zTXt', "Small\0\0" . stream('and this still fits'))));
    is($meta->{text}[-1]{text}, 'and this still fits', 'and a small one after them, which still fits, is unpacked');
    undef $meta;
}

{
    # A great many pieces of text, each of nothing. 1024 are kept.
    for my $made ([ 'a GIF', gif(("\x21\xFE\0") x 5000) ], [ 'a JPEG', jpeg((segment(0xFE, '')) x 5000) ], [ 'a PNG', png((text('k', '')) x 5000) ]) {
        my ($kind, $bytes) = @$made;
        my $meta = metadata($bytes);
        is(scalar @{ $meta->{text} }, 1024, "of five thousand pieces of text in $kind, each of nothing, the first 1024 are kept");
    }
    my $meta = metadata(jpeg(map { segment(0xFE, "comment $_") } 1 .. 1500));
    is_deeply([ map { $_->{text} } @{ $meta->{text} } ], [ map { "comment $_" } 1 .. 1024 ], 'and they are the first 1024, in their order');
    $meta = metadata(jpeg((map { segment(0xFE, "comment $_") } 1 .. 1500), segment(0xE1, "Exif\0\0$tiff")));
    is($meta->{exif}, $tiff, 'what is not text is still found after them');
}

Image::Pixels::_allocator_hook(-1);
Image::Pixels::_allocator_restore();
is(Image::Pixels::_allocator_live(), 0, 'and afterwards nothing of this module\'s is held');

done_testing;
