#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels qw(decode decode_file encode);

# A PNG as it is written. That a picture comes back from one says the pixels
# were kept, and decode says nothing more than that: it does not look at the
# check that ends a chunk, and it would read a picture written in any form.
# So every file written here is also taken apart by this file, chunk by
# chunk, and held to what the rules say it must be, each worked out here a
# second time from the pixels: which form it is in, what its palette is and
# in what order, and what every row is once it has been filtered.

eval { alarm 600 };

my $zlib = eval { require Compress::Raw::Zlib; 1 } ? 1 : 0;
note($zlib ? 'the common library is here: Compress::Raw::Zlib ' . Compress::Raw::Zlib->VERSION . ', zlib ' . Compress::Raw::Zlib::zlib_version()
           : 'the common library is not here, so the checks of chunks are held to a second making of them in this file alone');

my $BEGINS = "\x89PNG\r\n\x1a\n";
my %KIND   = (0 => 'grey', 2 => 'colour', 3 => 'a palette', 4 => 'grey and how solid', 6 => 'colour and how solid');

# The check that ends a chunk, made from a table, where the engine works a
# bit at a time.
my @CRC = map { my $c = $_; $c = $c & 1 ? 0xEDB88320 ^ ($c >> 1) : $c >> 1 for 1 .. 8; $c } 0 .. 255;
sub crc {
    my $c = 0xFFFFFFFF;
    $c = $CRC[ ($c ^ $_) & 0xFF ] ^ ($c >> 8) for unpack 'C*', $_[0];
    return $c ^ 0xFFFFFFFF;
}

# What the common library unpacks a stream to, or undef when it will not.
sub elsewhere {
    my ($stream) = @_;
    my ($reader, $status) = Compress::Raw::Zlib::Inflate->new(-WindowBits => 15, -Bufsize => 65536);
    return undef unless $reader;
    my ($in, $out) = ($stream, '');
    $status = $reader->inflate($in, $out);
    return $status == Compress::Raw::Zlib::Z_STREAM_END() ? $out : undef;
}

# ---- the rules, worked out a second time -------------------------------------

# The form a picture is written in: its kind of colour, the bits of a sample
# and of a pixel, and for a palette its entries in order and how many of
# them are not wholly solid. The forms are tried in the order the rule gives
# them, and one is taken only when it takes fewer bits than the one before.
sub form_for {
    my ($rgba) = @_;
    my (%met, @order);
    my ($all_solid, $all_grey, $by255, $by85, $by17) = (1, 1, 1, 1, 1);
    for my $pixel (unpack '(a4)*', $rgba) {
        my ($red, $green, $blue, $solid) = unpack 'C4', $pixel;
        $all_solid = 0 if $solid != 255;
        $all_grey  = 0 if $red != $green || $green != $blue;
        $by255     = 0 if $red % 255;
        $by85      = 0 if $red % 85;
        $by17      = 0 if $red % 17;
        push @order, $pixel unless $met{$pixel}++;
    }
    my @can;
    push @can, [ 0, ($by255 ? 1 : $by85 ? 2 : $by17 ? 4 : 8) x 2 ] if $all_solid && $all_grey;
    push @can, [ 3, (@order <= 2 ? 1 : @order <= 4 ? 2 : @order <= 16 ? 4 : 8) x 2 ] if @order <= 256;
    push @can, [ 4, 8, 16 ] if $all_grey;
    push @can, [ 2, 8, 24 ] if $all_solid;
    push @can, [ 6, 8, 32 ];
    my $form = $can[0];
    for my $next (@can[ 1 .. $#can ]) {
        $form = $next if $next->[2] < $form->[2];
    }
    my ($kind, $depth, $bits) = @$form;
    my %is = (kind => $kind, depth => $depth, bits => $bits);
    if ($kind == 3) {
        my @clear = grep { substr($_, 3, 1) ne "\xFF" } @order;
        my @whole = grep { substr($_, 3, 1) eq "\xFF" } @order;
        $is{palette} = [ @clear, @whole ];
        $is{clear}   = scalar @clear;
    }
    return \%is;
}

# The rows of a picture as its form holds them, before any filter: a string
# for each row.
sub rows_for {
    my ($picture, $form) = @_;
    my ($width, $height) = @$picture{qw(width height)};
    my %entry;
    @entry{ @{ $form->{palette} } } = 0 .. $#{ $form->{palette} } if $form->{palette};
    my $step = $form->{depth} < 8 ? int(255 / ((1 << $form->{depth}) - 1)) : 1;
    my @rows;
    for my $y (0 .. $height - 1) {
        my @pixels = unpack '(a4)*', substr $picture->{rgba}, 4 * $width * $y, 4 * $width;
        if    ($form->{kind} == 6) { push @rows, join '', @pixels }
        elsif ($form->{kind} == 2) { push @rows, join '', map { substr $_, 0, 3 } @pixels }
        elsif ($form->{kind} == 4) { push @rows, join '', map { substr($_, 0, 1) . substr($_, 3, 1) } @pixels }
        else {
            my @numbers = map { $form->{kind} == 3 ? $entry{$_} : int(ord($_) / $step) } @pixels;
            my $bits = join '', map { sprintf '%0*b', $form->{depth}, $_ } @numbers;
            # The bits of the last byte that belong to no pixel are noughts.
            push @rows, pack 'B*', $bits . '0' x (-length($bits) % 8);
        }
    }
    return \@rows;
}

# The rows as they are packed: each a byte that names its filter and then
# the row with that filter. With a palette, and at fewer than 8 bits, the
# filter is the one that takes nothing. Otherwise it is the one of the five
# whose bytes, read as numbers from -128 to 127, have the smallest sum of
# sizes, and of two as small the lower number. The row above is the row as
# it was handed in.
sub packed_for {
    my ($rows, $form) = @_;
    return join '', map { "\0" . $_ } @$rows if $form->{kind} == 3 || $form->{depth} < 8;
    my $step  = $form->{bits} / 8;
    my @above = (0) x length $rows->[0];
    my $out   = '';
    for my $row (@$rows) {
        my @now = unpack 'C*', $row;
        my (@sum, @made);
        for my $x (0 .. $#now) {
            my $left   = $x >= $step ? $now[ $x - $step ] : 0;
            my $up     = $above[$x];
            my $corner = $x >= $step ? $above[ $x - $step ] : 0;
            my $point  = $left + $up - $corner;
            my ($to_left, $to_up, $to_corner) = (abs($point - $left), abs($point - $up), abs($point - $corner));
            my @guess = (0, $left, $up, int(($left + $up) / 2),
                         $to_left <= $to_up && $to_left <= $to_corner ? $left : $to_up <= $to_corner ? $up : $corner);
            for my $filter (0 .. 4) {
                my $byte = ($now[$x] - $guess[$filter]) & 255;
                $made[$filter][$x] = $byte;
                $sum[$filter] += $byte < 128 ? $byte : 256 - $byte;
            }
        }
        my $best = 0;
        for my $filter (1 .. 4) {
            $best = $filter if $sum[$filter] < $sum[$best];
        }
        $out .= chr($best) . pack 'C*', @{ $made[$best] };
        @above = @now;
    }
    return $out;
}

# ---- a file taken apart -------------------------------------------------------

# The chunks of a file: each a name, its data and the check that ends it.
# Dies on what is no run of whole chunks.
sub chunks {
    my ($png) = @_;
    die "it does not begin as a PNG does\n" unless substr($png, 0, 8) eq $BEGINS;
    my @chunks;
    my $at = 8;
    while ($at < length $png) {
        die "it ends inside a chunk\n" if length($png) - $at < 12;
        my ($len, $name) = unpack 'N a4', substr $png, $at, 8;
        die "the chunk $name runs past its end\n" if $len > length($png) - $at - 12;
        push @chunks, { name => $name, data => substr($png, $at + 8, $len), check => unpack('N', substr $png, $at + 8 + $len, 4) };
        $at += 12 + $len;
    }
    return @chunks;
}

my (%forms, %filters, $walked, $unpacked, $rows_held);

# Everything that is held of one picture written as a PNG. What is wrong,
# or nothing. $rows asks for every row to be worked out here and held to
# the file's, which takes long for a large picture.
sub complaints {
    my ($picture, $rows) = @_;
    my $png = eval { encode($picture, format => 'png') };
    return ("it is not written: $@") unless defined $png;
    my @wrong;
    push @wrong, 'the bytes are not plain bytes' if utf8::is_utf8($png);

    # It comes back.
    my $back = decode($png);
    return (@wrong, 'what was written is not drawn') unless $back;
    push @wrong, "it comes back as a $back->{format}" unless $back->{format} eq 'png';
    push @wrong, "it comes back $back->{width} by $back->{height}" unless $back->{width} == $picture->{width} && $back->{height} == $picture->{height};
    push @wrong, 'its pixels do not come back as they went in' unless $back->{rgba} eq $picture->{rgba};
    push @wrong, 'written a second time it is other bytes' unless encode($picture, format => 'png') eq $png;

    # Its chunks: the header, a palette where the form has one, how solid
    # its entries are where any is not, one chunk of rows, the end, and no
    # other, each with its check right.
    my @chunks = eval { chunks($png) };
    return (@wrong, "its chunks cannot be walked: $@") unless @chunks;
    my $form = form_for($picture->{rgba});
    my @want = ('IHDR', ($form->{kind} == 3 ? ('PLTE', $form->{clear} ? 'tRNS' : ()) : ()), 'IDAT', 'IEND');
    my @have = map { $_->{name} } @chunks;
    push @wrong, "its chunks are @have, and by the rule they are @want" unless "@have" eq "@want";
    for my $chunk (@chunks) {
        push @wrong, "the check of $chunk->{name} is not the CRC-32 of its name and data" unless $chunk->{check} == crc($chunk->{name} . $chunk->{data});
        push @wrong, "the check of $chunk->{name} is not what the common library makes it"
            if $zlib && $chunk->{check} != Compress::Raw::Zlib::crc32($chunk->{name} . $chunk->{data});
    }
    $walked++;
    my %of = map { $_->{name} => $_->{data} } @chunks;
    return @wrong unless "@have" eq "@want";

    # Its header: the size, and the form that takes the fewest bits.
    my ($width, $height, $depth, $kind, @rest) = unpack 'N N C5', $of{IHDR};
    push @wrong, 'its header is not thirteen bytes' unless length($of{IHDR}) == 13;
    push @wrong, "its header says $width by $height" unless $width == $picture->{width} && $height == $picture->{height};
    push @wrong, "it is written as $KIND{$kind} at $depth bits, and by the rule it is $KIND{ $form->{kind} } at $form->{depth}"
        unless $kind == $form->{kind} && $depth == $form->{depth};
    push @wrong, "its header ends @rest, and a PNG that is written here ends 0 0 0" unless "@rest" eq '0 0 0';
    push @wrong, 'its end holds something' if length $of{IEND};
    $forms{"$KIND{$kind} at $depth"}++;

    # Its palette, in the order of the rule.
    if ($form->{kind} == 3) {
        push @wrong, 'its palette is not the colours in the order of the rule' unless $of{PLTE} eq join '', map { substr $_, 0, 3 } @{ $form->{palette} };
        push @wrong, 'how solid its entries are is not a byte for each that is not solid and no more'
            if $form->{clear} && $of{tRNS} ne join '', map { substr $_, 3, 1 } @{ $form->{palette} }[ 0 .. $form->{clear} - 1 ];
    }

    # Its rows: one stream, which both readers unpack to a byte and a row for
    # every row.
    my $row  = int(($picture->{width} * $form->{bits} + 7) / 8);
    my $size = ($row + 1) * $picture->{height};
    push @wrong, 'its rows do not begin 78 9C' unless substr($of{IDAT}, 0, 2) eq "\x78\x9C";
    my @unpacked = Image::Pixels::_inflate($of{IDAT}, $size);
    return (@wrong, "its rows are not unpacked to $size bytes by this module: $unpacked[0]") unless @unpacked == 2;
    if ($zlib) {
        my $there = elsewhere($of{IDAT});
        push @wrong, 'the common library does not unpack its rows as this module does' unless defined $there && $there eq $unpacked[1];
    }
    $unpacked++;
    my @named = map { ord substr $unpacked[1], $_ * ($row + 1), 1 } 0 .. $picture->{height} - 1;
    push @wrong, 'a row has a filter there is none of' if grep { $_ > 4 } @named;
    push @wrong, 'a row of a palette, or of fewer than 8 bits, has a filter' if ($form->{kind} == 3 || $form->{depth} < 8) && grep { $_ } @named;
    $filters{$_}++ for @named;
    if ($rows) {
        push @wrong, 'its rows are not the rows the rule gives, each with the filter the rule gives it'
            unless $unpacked[1] eq packed_for(rows_for($picture, $form), $form);
        $rows_held++;
    }
    return @wrong;
}

# ---- every picture that is drawn ----------------------------------------------

# Both sets of pictures: t/data/pictures and t/data/pixels.
for my $set ([ pictures => 200 ], [ pixels => 170 ]) {
    my ($name, $least) = @$set;
    my $dir = "t/data/$name";
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    my (%kinds, $drawn);
    while (my $line = <$list>) {
        next if $line =~ /^#/;
        my ($file, $kind, $verdict, $width, $height) = split ' ', $line;
        next unless defined $verdict && $verdict eq 'drawn';
        my $picture = decode_file("$dir/$file") or die "$dir/$file is not drawn";
        # What a file says beside its pixels is written again with them, and
        # t/78-meta-write.t holds that. Here it is set aside: this is what
        # the pixels alone are written as.
        delete $picture->{meta};
        is_deeply([ complaints($picture, $width * $height <= 1000) ], [],
            "$name/$file, $width by $height, is written as a PNG that is drawn as the same pixels, in the form and with the chunks the rules give");
        $kinds{$kind}++;
        $drawn++;
    }
    close $list;
    cmp_ok($drawn, '>=', $least, "$drawn pictures of t/data/$name were written");
    is(join(' ', sort keys %kinds), 'bmp gif jpeg png webp', 'which had been read from files of all five kinds');
}

# ---- every form ----------------------------------------------------------------

# A picture from a rule that gives each pixel its four bytes by its number.
sub picture {
    my ($width, $height, $pixel) = @_;
    return { width => $width, height => $height, rgba => join '', map { pack 'C4', $pixel->($_) } 0 .. $width * $height - 1 };
}

# So many colours, of which the first few are not wholly solid.
sub colours {
    my ($count, $clear) = @_;
    $clear //= 0;
    return sub { my $c = $_[0] % $count; (($c * 7 + 3) & 255, ($c >> 8) & 255, ($c * 13) & 255, $c < $clear ? $c % 250 : 255) };
}

sub greys { my (@values) = @_; return sub { my $v = $values[ $_[0] % @values ]; ($v, $v, $v, 255) } }

my @made = (
    # The form, as a kind and a depth, each side of each line between two.
    [ 'black and white',                       0, 1, picture(40, 9, greys(0, 255)) ],
    [ 'white alone',                           0, 1, picture(9, 9, greys(255)) ],
    [ 'four greys that are multiples of 85',   0, 2, picture(40, 9, greys(0, 85, 170, 255)) ],
    [ 'three of them',                         0, 2, picture(40, 9, greys(0, 85, 255)) ],
    [ 'sixteen greys that are multiples of 17', 0, 4, picture(40, 9, greys(map { 17 * $_ } 0 .. 15)) ],
    [ 'five of them',                          0, 4, picture(40, 9, greys(0, 17, 34, 51, 255)) ],
    [ 'the sixteen and one grey that is no multiple of 17', 0, 8, picture(40, 9, greys((map { 17 * $_ } 0 .. 15), 100)) ],
    [ 'two hundred greys',                     0, 8, picture(40, 9, greys(1 .. 200)) ],
    [ 'every grey there is',                   0, 8, picture(64, 5, greys(0 .. 255)) ],
    [ 'two greys that are neither black nor white', 3, 1, picture(40, 9, greys(17, 34)) ],
    [ 'four greys that are no multiples of 85', 3, 2, picture(40, 9, greys(1, 2, 3, 4)) ],
    [ 'one colour',                            3, 1, picture(9, 9, colours(1)) ],
    [ 'two colours',                           3, 1, picture(40, 9, colours(2)) ],
    [ 'three colours',                         3, 2, picture(40, 9, colours(3)) ],
    [ 'four colours',                          3, 2, picture(40, 9, colours(4)) ],
    [ 'five colours',                          3, 4, picture(40, 9, colours(5)) ],
    [ 'sixteen colours',                       3, 4, picture(40, 9, colours(16)) ],
    [ 'seventeen colours',                     3, 8, picture(40, 9, colours(17)) ],
    [ '256 colours',                           3, 8, picture(64, 5, colours(256)) ],
    [ '257 colours',                           2, 8, picture(64, 5, colours(257)) ],
    [ 'sixteen colours, five of them not solid', 3, 4, picture(40, 9, colours(16, 5)) ],
    [ '256 colours, one of them not solid',    3, 8, picture(64, 5, colours(256, 1)) ],
    [ '256 colours, none of them solid',       3, 8, picture(64, 5, colours(256, 256)) ],
    [ '257 colours, some of them not solid',   6, 8, picture(64, 5, colours(257, 9)) ],
    [ 'one pixel that is clear',               3, 1, picture(1, 1, sub { (10, 20, 30, 0) }) ],
    [ 'greys, each more or less solid, more than a palette holds', 4, 8,
      picture(40, 9, sub { (($_[0] % 20) * 12) x 3, ($_[0] % 19) * 13 }) ],
    [ 'the same grey solid and not', 3, 1, picture(4, 4, sub { (90, 90, 90, $_[0] % 2 ? 255 : 128) }) ],
    # Sizes: one pixel, one column, one row, and sides that are no whole
    # number of bytes at fewer than 8 bits.
    [ 'one pixel',                             3, 1, picture(1, 1, colours(2)) ],
    [ 'one black pixel',                       0, 1, picture(1, 1, greys(0)) ],
    [ 'a column of a thousand in two colours', 3, 1, picture(1, 1000, colours(2)) ],
    [ 'a row of a thousand in two colours',    3, 1, picture(1000, 1, colours(2)) ],
    [ 'seven by five in two colours',          3, 1, picture(7, 5, colours(2)) ],
    [ 'seven by five in three colours',        3, 2, picture(7, 5, colours(3)) ],
    [ 'seven by five in nine colours',         3, 4, picture(7, 5, colours(9)) ],
    [ 'a column of a thousand in colour',      2, 8, picture(1, 1000, colours(300)) ],
    [ 'a row of a thousand in colour',         2, 8, picture(1000, 1, colours(300)) ],
    [ 'a row of a thousand, some of it not solid', 6, 8, picture(1000, 1, colours(300, 40)) ],
    [ 'seven by five of every colour its own', 3, 8, picture(7, 5, colours(300)) ],
);

for my $case (@made) {
    my ($what, $kind, $depth, $picture) = @$case;
    my $form = form_for($picture->{rgba});
    is("$form->{kind} $form->{depth}", "$kind $depth", "$what: by the rule that is $KIND{$kind} at $depth bits");
    is_deeply([ complaints($picture, 1) ], [], 'and so it is written, in the chunks the rules give, every row as the rule filters it, and comes back');
}

# ---- the palette's order -------------------------------------------------------

{
    # Four colours met in this order: solid, clear, solid, half solid. The
    # two that are not solid come first, each pair in the order it was met.
    my @met = ("\x10\x20\x30\xFF", "\x40\x50\x60\x00", "\x70\x80\x90\xFF", "\xA0\xB0\xC0\x80");
    my $picture = { width => 6, height => 2, rgba => join '', @met[ 0, 1, 0, 2, 3, 1, 3, 2, 0, 0, 1, 3 ] };
    my %of = map { $_->{name} => $_->{data} } chunks(encode($picture, format => 'png'));
    is(unpack('H*', $of{PLTE}), '405060a0b0c0102030708090', 'a palette holds first the colours that are not solid and then those that are, each in the order they are met');
    is(unpack('H*', $of{tRNS}), '0080', 'and how solid is said of the first two alone');

    # Two pixels of one colour, one solid and one not, are two entries.
    my $twins = { width => 2, height => 1, rgba => "\x33\x66\x99\xFF\x33\x66\x99\x7F" };
    %of = map { $_->{name} => $_->{data} } chunks(encode($twins, format => 'png'));
    is(unpack('H*', $of{PLTE}), '336699336699', 'two pixels of one colour, one solid and one not, are two entries of the palette');
    is(decode(encode($twins, format => 'png'))->{rgba}, $twins->{rgba}, 'and each comes back as solid as it was');

    # A pixel that is wholly clear keeps the colour under it.
    my $hidden = picture(16, 16, sub { (($_[0] * 3) & 255, $_[0] >> 4, ($_[0] * 5 + 1) & 255, 0) });
    is(decode(encode($hidden, format => 'png'))->{rgba}, $hidden->{rgba}, 'pixels that are wholly clear, each with a colour of its own, come back with their colours');
}

# ---- what was seen in all of it -------------------------------------------------

{
    my @seen = sort keys %forms;
    my @all  = sort((map { "grey at $_" } 1, 2, 4, 8), (map { "a palette at $_" } 1, 2, 4, 8),
                    'grey and how solid at 8', 'colour at 8', 'colour and how solid at 8');
    is_deeply(\@seen, \@all, 'every form a PNG is written in here was written: ' . join(', ', map { "$_ ($forms{$_})" } @seen));
    is(join(' ', sort keys %filters), '0 1 2 3 4', 'and every one of the five filters was chosen for some row: ' . join(', ', map { "$_ ($filters{$_})" } sort keys %filters));
    cmp_ok($walked, '>=', 240, "$walked files had their chunks walked and every check found right");
    cmp_ok($unpacked, '>=', 240, "the rows of $unpacked were unpacked");
    cmp_ok($rows_held, q{>=}, 190, "and of $rows_held every row was worked out here, filter and all, and found in the file");
}

done_testing;
