#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels qw(metadata_file exif exif_turned);

# What is read out of an Exif block: how the picture is to be turned, when
# and where and with what it was taken.
#
# First three files of t/data/meta, each with a block written by hand that
# says all of those things. The list beside them has what ImageMagick reads
# out of each block, a thing to a line, and exif must read the same.
#
# Then blocks are made here, from the TIFF specification and the Exif one,
# each to try one rule of the reading: which entries are read and in what
# order, what a value has to be for its tag, and that nothing is followed
# out of the block or round in a ring.
#
# Then exif_turned, which writes one thing back: how the picture is turned.
#
# The size reader that info is, reads how a picture is turned as well, by
# other lines of code. That the two agree is held in t/33-meta-agree.t, over
# every file the size reader is held to.

eval { alarm 300 };

my $dir = 't/data/meta';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

sub said { my ($code) = @_; return eval { $code->(); 1 } ? 'no croak' : $@ }

my @NAMES = qw(orientation resolution_unit iso pixel_width pixel_height x_resolution y_resolution exposure_time f_number
               focal_length altitude latitude longitude make model software date date_original date_digitized artist
               copyright description lens);
my %KNOWN = map { $_ => 1 } @NAMES;

# What exif gives, in a line: each thing it found under its name, in the
# order of their names, a number to nine places. Or undef, or what is in
# the answer that should not be.
sub read_as {
    my ($block) = @_;
    my $tags = exif($block);
    return 'undef' unless defined $tags;
    return 'not a hash' unless ref $tags eq 'HASH';
    my @odd = grep { !$KNOWN{$_} || !defined $tags->{$_} || ref $tags->{$_} } sort keys %$tags;
    return "odd: @odd" if @odd;
    return join ' | ', map { "$_=" . ($tags->{$_} =~ /\A-?\d+\.\d+\z/ ? shortened(sprintf '%.9f', $tags->{$_}) : $tags->{$_}) } sort keys %$tags;
}

# A number written to nine places, less the noughts it ends in.
sub shortened { my ($number) = @_; $number =~ s/0+\z//; $number =~ s/\.\z//; return $number }

# ---- three blocks that say everything ------------------------------------------

{
    my (%says, $file);
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^[#=]/ || $line !~ /\S/;
        chomp $line;
        if ($line =~ /\A~ (\w+) (.*)\z/) {
            $says{$file}{$1} = $2;
        } else {
            ($file) = split ' ', $line;
        }
    }
    close $list;
    is(join(' ', sort keys %says), 'jpeg-exif-big.jpg jpeg-exif-south.jpg jpeg-exif.jpg', 'the list has what ImageMagick reads out of three blocks');

    # What ImageMagick prints, as the number or the words exif gives. One
    # number over another is divided. A place is its degrees, and a sixtieth
    # of its minutes, and a sixtieth of a sixtieth of its seconds, counted
    # the other way where it is south or west. A height under the sea is
    # under nought. Of two speeds the first is the one.
    my $over  = sub { my ($pair) = @_; my ($top, $under) = split m{/}, $pair; return $top / $under };
    my %units = (1 => 'none', 2 => 'inch', 3 => 'centimetre');
    my $given = sub {
        my ($name, $printed) = @_;
        return $over->($printed) if $name =~ /\A(?:[xy]_resolution|exposure_time|f_number|focal_length)\z/;
        return $units{$printed} if $name eq 'resolution_unit';
        return (split /, /, $printed)[0] if $name eq 'iso';
        if ($name eq 'altitude') {
            my ($pair, $side) = split ' ', $printed;
            return ($side eq 'below' ? -1 : 1) * $over->($pair);
        }
        if ($name eq 'latitude' || $name eq 'longitude') {
            my ($three, $way) = split ' ', $printed;
            my ($degrees, $minutes, $seconds) = map { $over->($_) } split /,/, $three;
            return ($way =~ /[SW]/ ? -1 : 1) * ($degrees + $minutes / 60 + $seconds / 3600);
        }
        return $printed;
    };

    for my $name (sort keys %says) {
        my $block = metadata_file("$dir/$name")->{exif};
        my $tags  = exif($block);
        is(ref $tags, 'HASH', "$name: its Exif block is one") or next;
        is(join(' ', sort keys %$tags), join(' ', sort @NAMES), 'and says all twenty-three things, under their names and no others');
        is(join(' ', sort keys %{ $says{$name} }), join(' ', sort @NAMES), 'which are the things the list has for it');
        my @wrong;
        for my $thing (@NAMES) {
            my ($got, $want) = ($tags->{$thing}, $given->($thing, $says{$name}{$thing}));
            my $same = $want =~ /\A-?\d+(?:\.\d+)?(?:e-?\d+)?\z/ ? abs($got - $want) < 1e-12 : $got eq $want;
            push @wrong, "$thing is $got where ImageMagick reads $says{$name}{$thing}" unless $same;
        }
        is_deeply(\@wrong, [], 'each as ImageMagick reads it');
        ok(!(grep { utf8::is_utf8($tags->{$_}) } @NAMES), 'and what is words is bytes');
    }

    my $north = exif(metadata_file("$dir/jpeg-exif.jpg")->{exif});
    my $south = exif(metadata_file("$dir/jpeg-exif-south.jpg")->{exif});
    is(sprintf('%.4f %.4f %.1f', @{$north}{qw(latitude longitude altitude)}), '51.5007 -0.1246 12.5', 'a place north of the line and west of Greenwich, above the sea');
    is(sprintf('%.4f %.4f %.1f', @{$south}{qw(latitude longitude altitude)}), '-33.8570 151.2100 -1.5', 'and one south of it and east, below');
    is("$north->{resolution_unit} $south->{resolution_unit}", 'inch centimetre', 'a resolution is to the inch or to the centimetre, in a word');
    is("$north->{iso} $south->{iso}", '200 400', 'and of two speeds the first is the one');
}

# ---- blocks made here ------------------------------------------------------------

# A directory as bytes: its count, its entries, the four bytes that would
# point at a next one, and after them the values that are too long for an
# entry to hold. $base is where in the block it will lie. An entry is its
# tag, its type and its values, and a value given as a reference to bytes is
# put in as it is with a count that is given too.
sub ifd {
    my ($order, $base, @entries) = @_;
    my ($S, $L) = $order eq 'II' ? ('v', 'V') : ('n', 'N');
    my $data_at = $base + 2 + 12 * @entries + 4;
    my ($dir, $data) = (pack($S, scalar @entries), '');
    for my $entry (@entries) {
        my ($tag, $type, @values) = @$entry;
        my ($bytes, $count);
        if (ref $values[0] eq 'SCALAR') { ($bytes, $count) = (${ $values[0] }, $values[1]) }
        elsif ($type == 2) { $bytes = $values[0]; $count = length $bytes }
        elsif ($type == 1 || $type == 7) { $bytes = pack 'C*', @values; $count = @values }
        elsif ($type == 3) { $bytes = pack "$S*", @values; $count = @values }
        elsif ($type == 4) { $bytes = pack "$L*", @values; $count = @values }
        else               { $bytes = pack "$L*", map { @$_ } @values; $count = @values }
        my $field;
        if (length $bytes <= 4) {
            $field = $bytes . "\0" x (4 - length $bytes);
        } else {
            $field = pack $L, $data_at + length $data;
            $data .= $bytes;
            $data .= "\0" if length($data) & 1;
        }
        $dir .= pack("$S$S$L", $tag, $type, $count) . $field;
    }
    return $dir . pack($L, 0) . $data;
}

sub head { my ($order, $at) = @_; return $order . ($order eq 'II' ? pack('v V', 42, $at // 8) : pack('n N', 42, $at // 8)) }

# A block of one directory, in each of the two byte orders. Whatever a rule
# is, it is the rule both ways round.
sub both {
    my ($what, $holds, @entries) = @_;
    is(read_as(head($_) . ifd($_, 8, @entries)), $holds, "$what (" . ($_ eq 'II' ? 'little' : 'big') . '-endian)') for qw(II MM);
    return;
}

# ---- what is a block

{
    my $least = head('II') . ifd('II', 8, [ 0x0112, 3, 6 ]);
    is(read_as($least), 'orientation=6', 'the least block that says how a picture is turned: a header, and a directory of one entry');
    is(read_as("Exif\0\0$least"), 'orientation=6', 'the same with the six bytes of a JPEG still before it');
    is(read_as(head('II')), '', 'a header and nothing after it is a block that says nothing');
    is(read_as(head('MM') . pack('n', 0) . pack('N', 0)), '', 'and so is a block whose directory has no entries');
    is_deeply([ grep { read_as($_) ne 'undef' } '', 'II', substr($least, 0, 7), 'not a block at all', "IM\x2A\x00\x08\0\0\0", "MI\x00\x2A\0\0\0\x08",
                                                "II\x2B\x00\x08\0\0\0", "II\x00\x2A\x08\0\0\0", "MM\x2A\x00\0\0\0\x08", "Exif\0\0", "Exif\0\0II", "exif\0\0$least" ], [],
        'what does not begin as a block does is none: no bytes, seven, words, a byte order mark that is neither of the two, and a number that is not 42 or is 42 the wrong way round');
    is(exif(undef), undef, 'and of a file that has no block, which is undef, the answer is undef');
    {
        my @warned;
        local $SIG{__WARN__} = sub { push @warned, $_[0] };
        exif(undef);
        is_deeply(\@warned, [], 'with no warning: it is no mistake to ask');
    }
    like(said(sub { exif("$least\x{263A}") }), qr/\AWide character /, 'a block is bytes');
    like(said(sub { exif([$least]) }), qr/\Aa reference is not bytes at /, 'and a reference is not');
}

# ---- where the first directory is

{
    my $dir6 = ifd('II', 8, [ 0x0112, 3, 6 ]);
    is(read_as(head('II', 26) . ifd('II', 8, [ 0x0112, 3, 2 ]) . ifd('II', 26, [ 0x0112, 3, 7 ])), 'orientation=7', 'the directory is where the header says it is, and what lies before it is not read as one');
    is(read_as(head('II', 4) . $dir6), '', 'a directory that the header puts inside itself is none');
    is(read_as(head('II', 26) . $dir6), '', 'nor is one put where the block ends');
    is(read_as(head('II', 25) . $dir6), '', 'nor one whose count would run past the end');
    is(read_as(head('II', 0xFFFFFFFE) . $dir6), '', 'nor one at the far end of what 32 bits can say');
    is(read_as(head('II') . ifd('II', 8, [ 0x010F, 2, "x\0" ]) . ifd('II', 26, [ 0x0112, 3, 6 ])), 'make=x', 'a second directory after the first is not looked at');
}

# ---- which entries are read

both('entries are read in their order, and each tag has the first entry that has it', 'orientation=3', [ 0x0112, 3, 3 ], [ 0x0112, 3, 6 ]);
both('even where nothing can be read from that first one', '', [ 0x0112, 3, 9 ], [ 0x0112, 3, 3 ]);
both('and an entry with a tag that is not known is passed over', 'orientation=5', [ 0x0100, 4, 640 ], [ 0xBEEF, 2, "x\0" ], [ 0x0112, 3, 5 ]);
{
    my $two = ifd('II', 8, [ 0x0112, 3, 8 ], [ 0x010F, 2, "x\0" ]);
    is(read_as(head('II') . pack('v', 5) . substr($two, 2)), 'make=x | orientation=8', 'a count that is more than the entries there are is no fault: the entries that are there are read');
    is(read_as(head('II') . pack('v', 65535) . substr($two, 2)), 'make=x | orientation=8', 'whatever the count');
    is(read_as(head('II') . pack('v', 1) . substr($two, 2)), 'orientation=8', 'and a count that is fewer is as many as are read');
    my $cut = head('II') . ifd('II', 8, [ 0x010F, 2, "x\0" ], [ 0x0112, 3, 8 ]);
    is(read_as(substr $cut, 0, 8 + 2 + 12 + 11), 'make=x', 'an entry that is not all there is not read');
    is(read_as(substr $cut, 0, 8 + 2 + 12 + 12), 'make=x | orientation=8', 'and one that just is, is');
}

# ---- how a picture is turned

both("a picture is turned $_", "orientation=$_", [ 0x0112, 3, $_ ]) for 1, 8;
both('turned 0 is not a way', '', [ 0x0112, 3, 0 ]);
both('nor is turned 9', '', [ 0x0112, 3, 9 ]);
both('nor is a number of 32 bits that says 6', '', [ 0x0112, 4, 6 ]);
both('nor are two numbers that say 6 and 6', '', [ 0x0112, 3, 6, 6 ]);
both('nor is a count of none', '', [ 0x0112, 3, \pack('v', 6), 0 ]);

# ---- words

both('words are their letters up to the first zero byte', 'make=Canon', [ 0x010F, 2, "Canon\0" ]);
both('or all of them where there is none', 'make=Canon', [ 0x010F, 2, 'Canon' ]);
both('and no further than the first where there are more', 'make=Can', [ 0x010F, 2, "Can\0n\0" ]);
both('words short enough are kept in the entry itself', 'make=abc', [ 0x010F, 2, "abc\0" ]);
both('and four letters with no zero byte are four letters', 'make=abcd', [ 0x010F, 2, 'abcd' ]);
both('words of no letters are none', '', [ 0x010F, 2, "\0" ]);
both('nor are words of a count of none', '', [ 0x010F, 2, \'', 0 ]);
both('nor are words that are numbers by their type', '', [ 0x010F, 7, 67, 97, 110, 111, 110, 0 ]);
both('nor are words that the entry puts past the end of the block', '', [ 0x010F, 2, \pack('N', 0), 2000 ]);
both('each of the ten kinds of words is read under its own name',
    'artist=d | copyright=e | date=c | description=f | make=a | model=b | software=g',
    [ 0x010E, 2, "f\0" ], [ 0x010F, 2, "a\0" ], [ 0x0110, 2, "b\0" ], [ 0x0131, 2, "g\0" ], [ 0x0132, 2, "c\0" ], [ 0x013B, 2, "d\0" ], [ 0x8298, 2, "e\0" ]);
{
    my $long  = 'a' x 300;
    my $block = head('MM') . ifd('MM', 8, [ 0x010E, 2, "$long\0" ]);
    is(exif($block)->{description}, $long, 'words of three hundred letters are read from where the entry says they are');
    is(read_as(substr $block, 0, -2), '', 'and are none when the block stops before the last of them');
    is(exif("Exif\0\0$block")->{description}, $long, 'and are read from the right place when six bytes of a JPEG are before the block');
}

# ---- one number over another

both('one number over another is the first divided by the second', 'x_resolution=72 | y_resolution=37.5', [ 0x011A, 5, [ 72, 1 ] ], [ 0x011B, 5, [ 75, 2 ] ]);
both('nought over something is nought, and is there', 'x_resolution=0', [ 0x011A, 5, [ 0, 5 ] ]);
both('anything over nought is not a number', '', [ 0x011A, 5, [ 72, 0 ] ]);
both('nor are two of them where there is one', '', [ 0x011A, 5, [ 72, 1 ], [ 72, 1 ] ]);
both('nor is a number of 32 bits where there are two', '', [ 0x011A, 4, 72 ]);
both('the largest there can be over one', 'x_resolution=4294967295', [ 0x011A, 5, [ 4294967295, 1 ] ]);
both('a resolution is to nothing, to the inch or to the centimetre',  'resolution_unit=none', [ 0x0128, 3, 1 ]);
both('and to nothing else', '', [ 0x0128, 3, 4 ]);
both('nor to nought', '', [ 0x0128, 3, 0 ]);

# ---- the camera's directory and the place's

# A block of three directories: the first points at the other two.
sub three {
    my ($order, $camera, $place, %with) = @_;
    my @first = ([ 0x0112, 3, 1 ], [ 0x8769, $with{camera_type} // 4, 0 ], [ 0x8825, 4, 0 ]);
    my $camera_at = 8 + length ifd($order, 8, @first);
    my $place_at  = $camera_at + length ifd($order, $camera_at, @$camera);
    $first[1][2] = $with{camera_at} // $camera_at;
    $first[2][2] = $with{place_at} // $place_at;
    return head($order) . ifd($order, 8, @first) . ifd($order, $camera_at, @$camera) . ifd($order, $place_at, @$place);
}
sub both_three {
    my ($what, $holds, $camera, $place, %with) = @_;
    # The first directory says one thing of its own, which is read with the rest.
    my $all = join ' | ', sort(split(/ \| /, $holds), 'orientation=1');
    is(read_as(three($_, $camera, $place, %with)), $all, "$what (" . ($_ eq 'II' ? 'little' : 'big') . '-endian)') for qw(II MM);
    return;
}

both_three('the camera says how long, how wide, how far and how fast', 'exposure_time=0.008 | f_number=5.6 | focal_length=35 | iso=100',
    [ [ 0x829A, 5, [ 1, 125 ] ], [ 0x829D, 5, [ 56, 10 ] ], [ 0x8827, 3, 100 ], [ 0x920A, 5, [ 35, 1 ] ] ], []);
both_three('when the picture was taken and made, and through what', 'date_digitized=later | date_original=then | lens=a lens',
    [ [ 0x9003, 2, "then\0" ], [ 0x9004, 2, "later\0" ], [ 0xA434, 2, "a lens\0" ] ], []);
both_three('and the sides of the picture, as numbers of 32 bits', 'pixel_height=3000 | pixel_width=70000', [ [ 0xA002, 4, 70000 ], [ 0xA003, 4, 3000 ] ], []);
both_three('or of 16', 'pixel_height=3000 | pixel_width=4000', [ [ 0xA002, 3, 4000 ], [ 0xA003, 3, 3000 ] ], []);
both_three('a side of nought is none', '', [ [ 0xA002, 4, 0 ], [ 0xA003, 3, 0 ] ], []);
both_three('nor is a side that is words', '', [ [ 0xA002, 2, "8\0" ] ], []);
both_three('a speed of 32 bits is a speed', 'iso=102400', [ [ 0x8827, 4, 102400 ] ], []);
both_three('of three speeds, which are kept where the entry says, the first is the one', 'iso=64', [ [ 0x8827, 3, 64, 125, 250 ] ], []);
both_three('a speed of nought is none', '', [ [ 0x8827, 3, 0 ] ], []);
both_three('nor are two speeds of 32 bits', '', [ [ 0x8827, 4, 100, 200 ] ], []);
both_three('what the camera says is not looked for in the first directory, nor the other way round', '', [ [ 0x010F, 2, "x\0" ], [ 0x0112, 3, 6 ] ], [ [ 0x829A, 5, [ 1, 125 ] ] ]);
both_three('a pointer at the camera\'s directory that is not a number of 32 bits is none', '', [ [ 0x8827, 3, 100 ] ], [], camera_type => 3);
both_three('nor is one that points into the header', '', [ [ 0x8827, 3, 100 ] ], [], camera_at => 4);
both_three('nor one that points past the end', '', [ [ 0x8827, 3, 100 ] ], [], camera_at => 5000);
both_three('one that points back at the first directory reads that directory again, for what a camera says, and finds none of it', '', [ [ 0x8827, 3, 100 ] ], [], camera_at => 8);
both_three('a pointer inside the camera\'s directory is not followed: three directories are read and no more', 'iso=100',
    [ [ 0x8769, 4, 8 ], [ 0x8825, 4, 8 ], [ 0x8827, 3, 100 ] ], [ [ 0x8769, 4, 8 ] ]);

my @paris = ([ 0x0001, 2, "N\0" ], [ 0x0002, 5, [ 48, 1 ], [ 51, 1 ], [ 2952, 100 ] ], [ 0x0003, 2, "E\0" ], [ 0x0004, 5, [ 2, 1 ], [ 17, 1 ], [ 40, 1 ] ]);
both_three('a place is degrees, minutes and seconds, and which way each is counted', 'latitude=48.8582 | longitude=2.294444444', [], \@paris);
both_three('south and west are under nought', 'latitude=-48.8582 | longitude=-2.294444444', [],
    [ [ 0x0001, 2, "S\0" ], $paris[1], [ 0x0003, 2, "W\0" ], $paris[3] ]);
both_three('degrees with no word of which way are no place', '', [], [ @paris[ 1, 3 ] ]);
both_three('nor is a way that is none of the four', '', [], [ [ 0x0001, 2, "X\0" ], $paris[1], [ 0x0003, 2, "n\0" ], $paris[3] ]);
both_three('nor a way with no degrees', '', [], [ @paris[ 0, 2 ] ]);
both_three('nor two numbers where there are three', '', [], [ $paris[0], [ 0x0002, 5, [ 48, 1 ], [ 51, 1 ] ], $paris[2], [ 0x0004, 5, [ 2, 1 ], [ 17, 1 ], [ 40, 1 ], [ 0, 1 ] ] ]);
both_three('nor three of which one has nothing under it', '', [], [ $paris[0], [ 0x0002, 5, [ 48, 1 ], [ 51, 0 ], [ 0, 1 ] ], $paris[2], [ 0x0004, 5, [ 2, 1 ], [ 17, 1 ], [ 40, 0 ] ] ]);
both_three('one of a place is read without the other', 'latitude=48.8582', [], [ @paris[ 0, 1 ], $paris[2] ]);
both_three('the pole and the far side of the world are places', 'latitude=90 | longitude=-180', [],
    [ [ 0x0001, 2, "N\0" ], [ 0x0002, 5, [ 90, 1 ], [ 0, 1 ], [ 0, 1 ] ], [ 0x0003, 2, "W\0" ], [ 0x0004, 5, [ 180, 1 ], [ 0, 60 ], [ 0, 7 ] ] ]);
both_three('a second past the pole is not, nor a minute past the far side', '', [],
    [ [ 0x0001, 2, "N\0" ], [ 0x0002, 5, [ 90, 1 ], [ 0, 1 ], [ 1, 100 ] ], [ 0x0003, 2, "W\0" ], [ 0x0004, 5, [ 180, 1 ], [ 1, 1 ], [ 0, 1 ] ] ]);
both_three('nor are 91 degrees north or 181 east', '', [],
    [ [ 0x0001, 2, "N\0" ], [ 0x0002, 5, [ 91, 1 ], [ 0, 1 ], [ 0, 1 ] ], [ 0x0003, 2, "E\0" ], [ 0x0004, 5, [ 1811, 10 ], [ 0, 1 ], [ 0, 1 ] ] ]);
both_three('nor 61 minutes, nor 61 seconds', '', [],
    [ [ 0x0001, 2, "N\0" ], [ 0x0002, 5, [ 10, 1 ], [ 61, 1 ], [ 0, 1 ] ], [ 0x0003, 2, "E\0" ], [ 0x0004, 5, [ 10, 1 ], [ 0, 1 ], [ 6001, 100 ] ] ]);
both_three('minutes with a part of one, and no seconds, are a place as well', 'latitude=51.5007 | longitude=0.1246', [],
    [ [ 0x0001, 2, "N\0" ], [ 0x0002, 5, [ 51, 1 ], [ 30042, 1000 ], [ 0, 1 ] ], [ 0x0003, 2, "E\0" ], [ 0x0004, 5, [ 0, 1 ], [ 7476, 1000 ], [ 0, 1 ] ] ]);
both_three('a height is above the sea', 'altitude=8848.86', [], [ [ 0x0005, 1, 0 ], [ 0x0006, 5, [ 884886, 100 ] ] ]);
both_three('or below it', 'altitude=-430.5', [], [ [ 0x0005, 1, 1 ], [ 0x0006, 5, [ 4305, 10 ] ] ]);
both_three('and above it where nothing says which', 'altitude=12', [], [ [ 0x0006, 5, [ 12, 1 ] ] ]);
both_three('or where what says which is neither of the two', 'altitude=12', [], [ [ 0x0005, 1, 2 ], [ 0x0006, 5, [ 12, 1 ] ] ]);
both_three('a side of the sea with no height is nothing', '', [], [ [ 0x0005, 1, 1 ] ]);

# ---- blocks that may be anything ----------------------------------------------------

{
    my $state = ($ENV{IMGPIX_SEED} // 20261206) % 4294967296;
    note("what is random is drawn from the seed $state");
    my $number = sub { $state = ($state * 1664525 + 1013904223) % 4294967296; return $state >> 8 };

    my $whole = metadata_file("$dir/jpeg-exif-south.jpg")->{exif};
    my (@other, %answers);
    my $read = sub {
        my ($what, $block) = @_;
        my $tags;
        push @other, "$what: died: $@" and return unless eval { $tags = exif($block); 1 };
        $answers{ defined $tags ? %$tags ? 'something' : 'nothing' : 'no block' }++;
        return unless defined $tags;
        my @odd = grep { !$KNOWN{$_} || !defined $tags->{$_} || ref $tags->{$_} || !length $tags->{$_} } sort keys %$tags;
        push @odd, 'turned ' . $tags->{orientation} if exists $tags->{orientation} && $tags->{orientation} !~ /\A[1-8]\z/;
        push @odd, 'latitude ' . $tags->{latitude} if exists $tags->{latitude} && !($tags->{latitude} >= -90 && $tags->{latitude} <= 90);
        push @odd, 'longitude ' . $tags->{longitude} if exists $tags->{longitude} && !($tags->{longitude} >= -180 && $tags->{longitude} <= 180);
        push @odd, map { "$_ with a zero byte in it" } grep { exists $tags->{$_} && $tags->{$_} =~ /\0/ } qw(make model software date date_original date_digitized artist copyright description lens);
        push @other, "$what: @odd" if @odd;
        return;
    };
    $read->("cut to $_", substr $whole, 0, $_) for 0 .. length($whole);
    for my $at (0 .. length($whole) - 1) {
        for my $mask (0x01, 0x80, 0xFF) {
            my $changed = $whole;
            substr($changed, $at, 1) = chr(ord(substr $whole, $at, 1) ^ $mask);
            $read->("byte $at changed by $mask", $changed);
        }
    }
    for my $time (1 .. 3000) {
        my $changed = $whole;
        my @where;
        for (1 .. 1 + $number->() % 6) {
            push @where, $number->() % length $whole;
            substr($changed, $where[-1], 1) = chr($number->() & 255);
        }
        $read->("bytes @where given other values", $changed);
    }
    $read->('a header and then anything', head($_ & 1 ? 'II' : 'MM') . join '', map { chr($number->() & 255) } 1 .. $number->() % 200) for 1 .. 2000;

    my $total = 0;
    $total += $_ for values %answers;
    is_deeply(\@other, [], "each of $total readings of a block that may be anything gave undef, or a hash of things that are what they should be");
    cmp_ok($answers{$_} // 0, '>', 50, "more than fifty were answered with $_: " . ($answers{$_} // 0)) for 'something', 'nothing', 'no block';
}

# ---- exif_turned ------------------------------------------------------------------------

{
    for my $order (qw(II MM)) {
        my $block = head($order) . ifd($order, 8, [ 0x010F, 2, "Canon\0" ], [ 0x0112, 3, 6 ], [ 0x011A, 5, [ 72, 1 ] ]);
        my $kept  = $block;
        my (@wrong, @changed);
        for my $way (1 .. 8) {
            my $turned = exif_turned($block, $way);
            push @wrong, "turned $way: " . read_as($turned) unless read_as($turned) eq "make=Canon | orientation=$way | x_resolution=72";
            my @differ = grep { substr($turned, $_, 1) ne substr($block, $_, 1) } 0 .. length($block) - 1;
            push @changed, "turned $way: bytes @differ" unless length $turned == length $block && @differ == ($way == 6 ? 0 : 1);
        }
        is_deeply(\@wrong, [], "a block is turned each of the eight ways, and says that way and all else it said ($order)");
        is_deeply(\@changed, [], 'and one byte of it is other than it was, and none where the way is the one it had');
        is($block, $kept, 'the block that was handed over is as it was');
        is(read_as(exif_turned("Exif\0\0$block", 1)), 'make=Canon | orientation=1 | x_resolution=72', 'a block with six bytes of a JPEG before it is turned as well');
        is(substr(exif_turned("Exif\0\0$block", 1), 0, 6), "Exif\0\0", 'and keeps them');

        my $twice = head($order) . ifd($order, 8, [ 0x0112, 3, 3 ], [ 0x0112, 3, 6 ]);
        my $again = exif_turned($twice, 8);
        is(read_as($again), 'orientation=8', 'of two entries that say how it is turned, the first is the one that is read, and the one that is written');
        is(substr($again, -12), substr($twice, -12), 'and the second is as it was');

        my $unsaid = head($order) . ifd($order, 8, [ 0x010F, 2, "Canon\0" ]);
        is(exif_turned($unsaid, 1), $unsaid, 'a block that does not say how the picture is turned is as it is when it is to say 1, which is what saying nothing says');
        like(said(sub { exif_turned($unsaid, $_) }), qr/\Aexif_turned: the Exif block has no entry that says how the picture is turned, and none is added at /,
            "and cannot be made to say $_") for 2, 8;
        my $wrong_kind = head($order) . ifd($order, 8, [ 0x0112, 4, 6 ]);
        is(exif_turned($wrong_kind, 1), $wrong_kind, 'an entry that is not the kind of number the way is kept in is no such entry');
        like(said(sub { exif_turned($wrong_kind, 3) }), qr/\Aexif_turned: the Exif block has no entry /, 'and is not written into');
        is(read_as(exif_turned(head($order) . ifd($order, 8, [ 0x0112, 3, 9 ]), 4)), 'orientation=4', 'an entry that said a way that is none is made to say one');
    }

    is(exif_turned('not a block', 1), undef, 'what is no block is undef');
    is(exif_turned('', 1), undef, 'and so are no bytes');
    is(exif_turned(undef, 1), undef, 'and so is undef, with which there is no block to turn');
    my $block = head('II') . ifd('II', 8, [ 0x0112, 3, 6 ]);
    for my $bad (0, 9, -1, 1.5, 'six', '', undef, [ 1 ]) {
        like(said(sub { exif_turned($block, $bad) }), qr/\Aexif_turned: turned is a whole number from 1 to 8 at /,
            'not a way to turn it: ' . (!defined $bad ? 'undef' : ref $bad ? 'a list' : "'$bad'"));
    }
    like(said(sub { exif_turned(undef, 9) }), qr/\Aexif_turned: turned is a whole number from 1 to 8 at /, 'which is said even where there is no block');
    like(said(sub { exif_turned("$block\x{263A}", 1) }), qr/\AWide character /, 'a block is bytes');
    ok(!utf8::is_utf8(exif_turned($block, 2)), 'and so is the block that is given back');
    my $long = $block;
    utf8::upgrade($long);
    is(exif_turned($long, 2), exif_turned($block, 2), 'whichever form perl holds the one handed over in');

    # A whole file: read, turned, and read again.
    my $meta   = metadata_file("$dir/jpeg-exif.jpg");
    my $before = exif($meta->{exif});
    my $after  = exif(exif_turned($meta->{exif}, 1));
    is($before->{orientation}, 6, 'a block from a file says the picture is turned 6');
    is($after->{orientation}, 1, 'and, turned, says 1');
    delete $_->{orientation} for $before, $after;
    is_deeply($after, $before, 'and every other thing it said, it says still');
}

done_testing;
