#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Image::Pixels qw(decode decode_file encode encode_file);

# A GIF as it is written. A GIF holds 256 colours and a pixel that is there
# or is not, so its writer is two things: a choice of colours, and a packer.
#
# The choice is held to a second program, t/palette-reference.pl, which makes
# the table from the words of the contract and from nothing else. The packing
# is held twice over. A reader in this file walks every written file from its
# first byte to its last and complains of anything the rules do not write.
# And the whole file is made a second time here, from the table and the
# entries, by the words of the rules: every file written is that file, byte
# for byte.

# An alarm stands by for each part of this file and for each picture of the
# two lists, and not for the whole of it. A machine some hundreds of times
# slower than another is given the time it needs, and a call that never
# ends is still stopped.
sub stand_by { eval { alarm 900 }; return }
stand_by();

my %words     = Image::Pixels::_errors();
my $no_memory = $words{IMGPIX_E_MEMORY};
my $tabled    = do './t/palette-reference.pl'
    or die 'cannot load t/palette-reference.pl: ' . ($@ || $!);

# What a call gives, or the words it died with, less where it died.
sub said {
    my ($code, @given) = @_;
    my @got;
    unless (eval { @got = $code->(@given); 1 }) {
        (my $why = "died: $@") =~ s{ at \S+ line \d+\.\n\z}{};
        return $why;
    }
    return join ' ', 'gave', map { defined $_ ? unpack 'H*', $_ : 'undef' } @got;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

sub names_in {
    my ($in) = @_;
    opendir my $all, $in or die "cannot read $in: $!";
    my @names = sort grep { !/\A\.\.?\z/ } readdir $all;
    closedir $all;
    return "@names";
}

# A picture of so many pixels a side, each pixel the four numbers that the
# function gives for its place.
sub picture {
    my ($wide, $high, $pixel) = @_;
    return { width => $wide, height => $high, rgba => join '', map { pack 'C4', $pixel->($_) } 0 .. $wide * $high - 1 };
}

# Numbers that are the same on every perl: made by multiplying and by
# remainders alone, which a perl whose whole numbers are 32 bits gives too.
my $state = 20261129;
sub any {
    my ($under) = @_;
    $state = ($state * 1664525 + 1013904223) % 4294967296;
    return int($state / 65536) % $under;
}

# The kth of a row of colours that are each unlike every other, and none of
# them black, so that an entry the rules leave black is seen to be.
sub colour {
    my ($k) = @_;
    return ($k & 255, 255 - ($k & 255), ($k >> 8) * 40 + 3);
}

# ---- the rules, worked out a second time ---------------------------------------

# What F2 leaves of pixels: one under half solid is clear and has no colour,
# and every other is wholly solid.
sub kept {
    my ($rgba) = @_;
    return join '', map { ord(substr $_, 3, 1) < 128 ? "\0\0\0\0" : substr($_, 0, 3) . "\xFF" } unpack '(a4)*', $rgba;
}

# The entries of a picture packed by the words of F7. Codes that begin one
# bit longer than the table needs. The code that clears first. A string is
# the longest run of pixels that has a number, and the pixel after it: when
# its code is written it is given the next number, and when that number is
# as many as the bits in use can count, one more bit is in use. The number
# 4,095 is never given: the code that clears is written in its place and
# the numbering begins again. After the last code the bits are counted up as
# though one more string had been numbered, and the code that ends is
# written.
#
# A string is kept here as the entries it is made of, where the C keeps the
# code before it and one pixel.
#
# watch, where it is given, is told of each pixel what would be so had the
# picture ended with it: the next number, the bits in use, whether that
# pixel made the list clear, and how many bits the picture would pack to.
sub packed_again {
    my ($entries, $least, $watch) = @_;
    my $clear = 1 << $least;
    my ($next, $size) = ($clear + 2, $least + 1);
    my ($held, $count, $bits, $out) = (0, 0, 0, '');
    my $put = sub {
        $held |= $_[0] << $count;
        $count += $size;
        $bits  += $size;
        while ($count >= 8) {
            $out .= chr($held & 255);
            $held >>= 8;
            $count -= 8;
        }
    };
    my $ending = sub { return $bits + $size + $size + ($next == 1 << $size ? 1 : 0) };
    my %number;
    my @entry = unpack 'C*', $entries;
    $put->($clear);
    my ($string, $code) = (chr $entry[0], $entry[0]);
    push @$watch, [ $next, $size, 0, $ending->() ] if $watch;
    for my $i (1 .. $#entry) {
        my $longer  = $string . chr $entry[$i];
        my $cleared = 0;
        if (defined $number{$longer}) {
            ($string, $code) = ($longer, $number{$longer});
        } else {
            $put->($code);
            if ($next == 4095) {
                $put->($clear);
                %number = ();
                ($next, $size, $cleared) = ($clear + 2, $least + 1, 1);
            } else {
                $number{$longer} = $next;
                $size++ if $next == 1 << $size;
                $next++;
            }
            ($string, $code) = (chr $entry[$i], $entry[$i]);
        }
        push @$watch, [ $next, $size, $cleared, $ending->() ] if $watch;
    }
    $put->($code);
    $size++ if $next == 1 << $size;
    $put->($clear + 1);
    $out .= chr($held & 255) if $count;
    return $out;
}

# The file the rules give for a table and the entries of the pixels: F1,
# F3, F4 and F7. table is the colours alone, and what is past them is black.
sub made_again {
    my ($wide, $high, $table, $clear, $entries) = @_;
    my $bits = 1;
    $bits++ while (1 << $bits) < @$table;
    my $least = $bits < 2 ? 2 : $bits;
    my $file  = 'GIF89a' . pack 'v v C C C', $wide, $high, 0x80 | (7 << 4) | ($bits - 1), 0, 0;
    $file .= join '', map { pack 'C3', @$_ } @$table;
    $file .= "\0" x (3 * ((1 << $bits) - @$table));
    $file .= pack 'C8', 0x21, 0xF9, 4, 1, 0, 0, 0, 0 if $clear;
    $file .= pack 'C v v v v C C', 0x2C, 0, 0, $wide, $high, 0, $least;
    my $data = packed_again($entries, $least);
    while (length $data) {
        my $block = substr $data, 0, 255, '';
        $file .= chr(length $block) . $block;
    }
    return $file . "\0;";
}

# ---- a reader ------------------------------------------------------------------

# A written file read from its first byte to its last, as a reader that
# holds a writer to the rules reads it. What comes back says what it found:
# the sides, the bits of the table, the table, whether a clear colour is
# named, the bits codes begin at less one, the length of each block, how
# often the code that clears was met, the entry of every pixel, and a list
# of everything that is not as the rules write it.
sub walked {
    my ($gif) = @_;
    my %is = (wrong => [], clear => 0, clears => 0, entries => '', blocks => [], table => []);
    my $wrong = $is{wrong};
    my $at    = 0;
    my $take  = sub {
        my ($n) = @_;
        die "it ends before it is whole\n" if $at + $n > length $gif;
        $at += $n;
        return substr $gif, $at - $n, $n;
    };
    my $done = eval {
        push @$wrong, 'does not begin as a GIF of 1989 does' if $take->(6) ne 'GIF89a';
        my ($wide, $high, $flags, $behind, $shape) = unpack 'v v C C C', $take->(7);
        @is{qw(wide high)} = ($wide, $high);
        die "it has no table for the whole file\n" unless $flags & 0x80;
        push @$wrong, 'says its colours had ' . ((($flags >> 4) & 7) + 1) . ' bits each and not 8' if (($flags >> 4) & 7) != 7;
        push @$wrong, 'says its table is in order of importance' if $flags & 0x08;
        push @$wrong, "says entry $behind is behind the picture" if $behind;
        push @$wrong, 'says something of the shape of a pixel' if $shape;
        $is{bits}  = ($flags & 7) + 1;
        $is{table} = [ map { [ unpack 'C3', $_ ] } unpack '(a3)*', $take->(3 << $is{bits}) ];

        # The one block there may be before the picture, and it is straight
        # before it: the one that names entry 0 as clear, with no wait and
        # nothing to be done when the picture has been shown.
        my $mark = ord $take->(1);
        if ($mark == 0x21) {
            die "it has a block before its picture that the rules do not write\n" if $take->(7) ne pack 'C7', 0xF9, 4, 1, 0, 0, 0, 0;
            $is{clear} = 1;
            $mark = ord $take->(1);
        }
        die "it has no picture where one must be\n" if $mark != 0x2C;
        my ($left, $top, $across, $down, $how) = unpack 'v v v v C', $take->(9);
        push @$wrong, "puts its picture at $left, $top" if $left || $top;
        push @$wrong, "has a picture of $across by $down on a screen of $wide by $high" if $across != $wide || $down != $high;
        push @$wrong, 'has a picture with a table of its own, or with its rows out of order' if $how;
        my $least = $is{least} = ord $take->(1);
        die "its codes begin at a length no reader takes\n" if $least < 2 || $least > 8;
        push @$wrong, 'has codes that begin at ' . ($least + 1) . ' bits for a table of ' . (1 << $is{bits}) if $least != ($is{bits} < 2 ? 2 : $is{bits});

        my $data = '';
        while ((my $len = ord $take->(1)) > 0) {
            push @{ $is{blocks} }, $len;
            $data .= $take->($len);
        }
        my @blocks = @{ $is{blocks} };
        push @$wrong, 'has no block of its picture' unless @blocks;
        push @$wrong, 'has a block that is not full before its last' if grep { $_ != 255 } @blocks[ 0 .. $#blocks - 1 ];
        push @$wrong, 'does not end as a GIF does' if $take->(1) ne ';';
        push @$wrong, 'has bytes after its end' if $at != length $gif;

        # The codes. A reader gives a string its number one code after the
        # writer did, so when it is about to give 4,095 the writer has
        # written the code that clears: nowhere else is that code, and there
        # it always is, unless the picture is done.
        my ($clear, $end) = (1 << $least, (1 << $least) + 1);
        my ($size, $next) = ($least + 1, $clear + 2);
        my ($held, $count, $from) = (0, 0, 0);
        my $code = sub {
            while ($count < $size) {
                die "its codes end before its pixels do\n" if $from >= length $data;
                $held |= ord(substr $data, $from++, 1) << $count;
                $count += 8;
            }
            my $got = $held & ((1 << $size) - 1);
            $held >>= $size;
            $count -= $size;
            return $got;
        };
        my $want = $wide * $high;
        my (@string, $before, $full);
        die "it does not begin its codes with the one that clears\n" if $code->() != $clear;
        $is{clears} = 1;
        while (length $is{entries} < $want) {
            my $got = $code->();
            if ($got == $clear) {
                push @$wrong, 'clears where its list of codes is not full' unless $full;
                $is{clears}++;
                ($size, $next, $before, $full) = ($least + 1, $clear + 2, undef, 0);
                next;
            }
            die "it goes on with a full list of codes and does not clear\n" if $full;
            die "the code that ends comes before its last pixel\n" if $got == $end;
            my $string;
            if ($got < $clear) {
                $string = chr $got;
            } elsif (defined $before && $got < $next) {
                $string = $string[$got];
            } elsif (defined $before && $got == $next) {
                $string = $before . substr $before, 0, 1;
            } else {
                die "it has a code whose number was never given\n";
            }
            if (defined $before) {
                $string[$next] = $before . substr $string, 0, 1;
                $next++;
                $size++ if $next == 1 << $size && $size < 12;
            }
            $is{entries} .= $string;
            $before = $string;
            $full   = $next == 4095 && length $is{entries} < $want;
        }
        push @$wrong, 'has a string of pixels that runs past its last pixel' if length $is{entries} > $want;
        push @$wrong, 'does not end its codes with the code that ends' if $code->() != $end;
        push @$wrong, 'has bits after the code that ends that are not noughts' if $held;
        push @$wrong, 'has bytes after the code that ends' if $from != length $data;
        1;
    };
    unless ($done) {
        chomp(my $why = $@);
        push @$wrong, "cannot be read on: $why";
        $is{stopped} = 1;
    }
    return \%is;
}

# What is wrong with a written file. It is walked. Its table is held to the
# one the second program makes from the pixels, with black after it to the
# fewest entries that hold it. The whole file is held to the one made here
# from that table and the entries read. decode must draw what the table and
# the entries say. And where the colours were few enough, that is the
# picture itself with nothing changed but what F2 changes.
#
# every => 1 holds each pixel's entry to the second program's as well,
# which for a picture of many colours is 256 sums a colour, in Perl.
sub complaints {
    my ($gif, $picture, %hold) = @_;
    my $read  = walked($gif);
    my @wrong = @{ $read->{wrong} };
    return @wrong if $read->{stopped};
    my $made  = $tabled->($picture->{rgba});
    my @table = @{ $made->{table} };
    my $size  = 2;
    $size *= 2 while $size < @table;
    push @wrong, "says it is $read->{wide} by $read->{high}" if $read->{wide} != $picture->{width} || $read->{high} != $picture->{height};
    push @wrong, 'has a table of ' . @{ $read->{table} } . " entries for " . @table . ' colours' if @{ $read->{table} } != $size;
    push @wrong, 'has not the table that the rules give, with black after its last colour'
        if join(' ', map { "@$_" } @{ $read->{table} }) ne join(' ', map { "@$_" } @table, ([ 0, 0, 0 ]) x ($size - @table));
    push @wrong, $read->{clear} ? 'names a clear colour and has no clear pixel' : 'has a clear pixel and names no clear colour' if $read->{clear} != $made->{clear};
    push @wrong, 'gives a pixel an entry past its last colour' if grep { $_ >= @table } unpack 'C*', $read->{entries};
    return @wrong if @wrong;

    push @wrong, 'is not the file the rules give for its table and its entries, made here a second time'
        if $gif ne made_again($picture->{width}, $picture->{height}, \@table, $made->{clear}, $read->{entries});
    my $shown = join '', map { $made->{clear} && !$_ ? "\0\0\0\0" : pack('C3', @{ $table[$_] }) . "\xFF" } unpack 'C*', $read->{entries};
    my $back  = decode($gif);
    push @wrong, 'is not drawn by decode as its table and its entries say'
        unless $back && $back->{format} eq 'gif' && $back->{width} == $picture->{width} && $back->{height} == $picture->{height} && $back->{rgba} eq $shown;
    my $left = kept($picture->{rgba});
    if (!$made->{cut}) {
        push @wrong, 'does not keep every pixel as it was' if $shown ne $left;
    } else {
        push @wrong, 'has a clear pixel where a solid one was, or a solid one where a clear one was'
            if join('', map { substr $_, 3, 1 } unpack '(a4)*', $shown) ne join('', map { substr $_, 3, 1 } unpack '(a4)*', $left);
    }
    if (!$made->{cut} || $hold{every}) {
        push @wrong, 'gives a pixel another entry than the rules give it'
            if $read->{entries} ne join '', map { chr $made->{entry}->($_) } unpack '(a4)*', $picture->{rgba};
    }
    return @wrong;
}

# ---- what it gives ---------------------------------------------------------------

my $small = decode_file('t/data/smoke/smoke.png') or die 'the small picture is not drawn';
{
    stand_by();
    my $gif = encode($small, format => 'gif');
    is(substr($gif, 0, 6), 'GIF89a', 'a picture is written as bytes that begin as a GIF does');
    ok(!utf8::is_utf8($gif), 'and they are plain bytes');
    is(substr($gif, -1), ';', 'which end as one does');
    is_deeply([ complaints($gif, $small, every => 1) ], [], 'a reader that holds a writer to the rules has nothing to say of it, and it is the file the rules give');
    my $back = decode($gif);
    is_deeply([ @$back{qw(format width height)} ], [ 'gif', @$small{qw(width height)} ], 'decode draws it as a GIF of the sides it was written with');
    is(encode($small, format => 'gif'), $gif, 'written again, it is the same bytes');
    my @all = encode($small, format => 'gif');
    is(scalar @all, 1, 'the bytes are all that is answered');
}

# ---- every picture that is drawn ----------------------------------------------

{
    stand_by();
    my (%kinds, %sizes);
    my ($exact, $same, $cut, $held) = (0, 0, 0, 0);
    for my $set ([ pictures => 200 ], [ pixels => 170 ]) {
        my ($name, $least) = @$set;
        my $dir = "t/data/$name";
        open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
        my (@wrong, @changed, $drawn);
        while (my $line = <$list>) {
            next if $line =~ /^#/;
            my ($file, $kind, $verdict) = split ' ', $line;
            next unless defined $verdict && $verdict eq 'drawn';
            stand_by();
            my $picture = decode_file("$dir/$file") or die "$dir/$file is not drawn";
            # What a file says beside its pixels is written again with them,
            # and t/78-meta-write.t holds that. Here it is set aside: this is
            # what the pixels alone are written as.
            delete $picture->{meta};
            my $gif  = encode($picture, format => 'gif');
            my $made = $tabled->($picture->{rgba});
            # Every entry of the first few whose colours are cut is held to
            # the second program. All of them would be minutes of sums.
            my $every = $made->{cut} && $held < 6 && ++$held;
            push @wrong, map { "$file $_" } complaints($gif, $picture, every => $every);
            if ($made->{cut}) {
                $cut++;
            } else {
                $exact++;
                # No pixel partly solid, and no clear pixel with a colour to
                # lose: such a picture comes back the very bytes it was.
                if (kept($picture->{rgba}) eq $picture->{rgba}) {
                    $same++;
                    push @changed, $file if decode($gif)->{rgba} ne $picture->{rgba};
                }
            }
            $sizes{ 3 * 2**walked($gif)->{bits} }++;
            $kinds{$kind}++;
            $drawn++;
        }
        close $list;
        is_deeply(\@wrong, [], "each of the $drawn pictures of t/data/$name that are drawn is written as a GIF that a reader has nothing to say of, with the table the second program makes, and is the file the rules give");
        is_deeply(\@changed, [], 'and each of them that has 256 colours or fewer, no pixel partly solid and no clear pixel with a colour, comes back the same, every byte');
        cmp_ok($drawn, '>=', $least, 'which is all of them');
    }
    is(join(' ', sort keys %kinds), 'bmp gif jpeg png webp', 'they had been read from files of all five kinds');
    cmp_ok($same, '>=', 150, "$same of them came back the very pixels they were");
    cmp_ok($exact, '>=', 200, "$exact had 256 colours or fewer, and kept every pixel but for what a GIF cannot hold");
    cmp_ok($cut, '>=', 150, "and $cut had more, which were cut to 256");
    is($held, 6, 'six of those had every entry held to the second program, pixel by pixel');
    is(join(' ', sort { $a <=> $b } keys %sizes), '6 12 24 48 96 192 384 768', 'tables of every size there is were written');
}

# ---- F2: which pixels are clear ------------------------------------------------

{
    stand_by();
    my @solid   = (0, 1, 127, 128, 254, 255);
    my $six     = picture(6, 1, sub { (10 + $_[0], 20 + $_[0], 30 + $_[0], $solid[ $_[0] ]) });
    my $gif     = encode($six, format => 'gif');
    my @back    = unpack '(H8)*', decode($gif)->{rgba};
    is_deeply(\@back, [ '00000000', '00000000', '00000000', '0d1721ff', '0e1822ff', '0f1923ff' ],
        'pixels 0, 1 and 127 solid come back clear and with no colour, and pixels 128, 254 and 255 solid come back solid and with their own');
    is_deeply([ complaints($gif, $six) ], [], 'in a file that is the one the rules give');

    my $degrees = picture(16, 16, sub { (200, 100, 50, $_[0]) });
    my @shown   = unpack '(H8)*', decode(encode($degrees, format => 'gif'))->{rgba};
    my @off     = grep { $shown[$_] ne ($_ < 128 ? '00000000' : 'c86432ff') } 0 .. 255;
    is_deeply(\@off, [], 'of every degree a pixel can be solid, those under 128 are clear and the rest are solid');
}

# ---- F3: the block that names a clear colour -----------------------------------

{
    stand_by();
    my $solid = picture(5, 4, sub { (colour($_[0] % 7), 255) });
    my $gif   = encode($solid, format => 'gif');
    my $read  = walked($gif);
    is_deeply([ $read->{clear}, @{ $read->{wrong} } ], [ 0 ], 'a picture with nothing clear has no block that names a clear colour: its picture comes straight after its table');
    is(length $gif, 13 + 24 + 11 + $read->{blocks}[0] + 3, 'and the file is its header, its table, its picture and its end, and nothing else');

    my @where;
    for my $place (0 .. 19) {
        my $one = { %$solid };
        substr($one->{rgba}, 4 * $place + 3, 1) = chr 0;
        my $with = walked(encode($one, format => 'gif'));
        push @where, $place if !$with->{clear} || @{ $with->{wrong} } || ord(substr $with->{entries}, $place, 1) != 0 || $with->{entries} =~ tr/\0// != 1;
    }
    is_deeply(\@where, [], 'with one pixel clear, wherever in the picture it is, the block is there, straight before the picture, and that pixel alone has entry 0');
    my $half = { %$solid };
    substr($half->{rgba}, 4 * 7 + 3, 1) = chr 128;
    is(walked(encode($half, format => 'gif'))->{clear}, 0, 'a pixel that is half solid is solid, and makes no such block');
}

# ---- F4: how large the table is ------------------------------------------------

{
    stand_by();
    my (@sizes, @wrong, @past, @begin);
    for my $colours (1, 3, 5, 9, 17, 33, 65, 129) {
        my $picture = picture($colours, 2, sub { (colour($_[0] % $colours), 255) });
        my $gif     = encode($picture, format => 'gif');
        my $read    = walked($gif);
        push @sizes, scalar @{ $read->{table} };
        push @begin, $read->{least} + 1;
        push @wrong, map { "$colours colours: $_" } complaints($gif, $picture);
        push @past, $colours if grep { "@$_" ne '0 0 0' } @{ $read->{table} }[ $colours .. $#{ $read->{table} } ];
        push @past, "$colours has a colour that is black" if grep { "@$_" eq '0 0 0' } @{ $read->{table} }[ 0 .. $colours - 1 ];
    }
    is("@sizes", '2 4 8 16 32 64 128 256', 'pictures of 1, 3, 5, 9, 17, 33, 65 and 129 colours have tables of 2, 4, 8, 16, 32, 64, 128 and 256');
    is_deeply(\@past, [], 'in each the entries past the last colour are black, and no colour is');
    is("@begin", '3 3 4 5 6 7 8 9', 'their codes begin one bit longer than the table needs, but for the table of two, whose codes begin at three bits and not at two');
    is_deeply(\@wrong, [], 'and each is the file the rules give');

    my @full = map { my $n = $_; scalar @{ walked(encode(picture($n, 1, sub { (colour($_[0]), 255) }), format => 'gif'))->{table} } } 2, 4, 8, 16, 32, 64, 128, 256;
    is("@full", '2 4 8 16 32 64 128 256', 'a table that its colours fill has no entry more: 2, 4, 8 and so on to 256 colours');
    my $clear = picture(4, 1, sub { (colour($_[0]), $_[0] ? 255 : 0) });
    is(scalar @{ walked(encode($clear, format => 'gif'))->{table} }, 4, 'clear is counted as a colour: three colours and clear fill a table of four');
    $clear = picture(5, 1, sub { (colour($_[0]), $_[0] ? 255 : 0) });
    is(scalar @{ walked(encode($clear, format => 'gif'))->{table} }, 8, 'and four colours and clear need one of eight');
    my $none = picture(3, 3, sub { (9, 9, 9, 0) });
    my $read = walked(encode($none, format => 'gif'));
    is_deeply([ scalar @{ $read->{table} }, $read->{clear}, $read->{entries} ], [ 2, 1, "\0" x 9 ], 'a picture in which every pixel is clear has a table of two, both black, and every pixel has entry 0');
}

# ---- F5: the order of the table ------------------------------------------------

{
    stand_by();
    my @a = (200, 10, 10);
    my @b = (10, 200, 10);
    my @c = (10, 10, 200);
    my @seen = (\@a, \@b, \@a, \@c, \@b, \@a, \@c, \@c);
    my $solid = picture(4, 2, sub { (@{ $seen[ $_[0] ] }, 255) });
    my $read  = walked(encode($solid, format => 'gif'));
    is(join(' | ', map { "@$_" } @{ $read->{table} }), '200 10 10 | 10 200 10 | 10 10 200 | 0 0 0', 'the table is in the order its colours are first met, reading rows from the top');
    is(join(' ', unpack 'C*', $read->{entries}), '0 1 0 2 1 0 2 2', 'and each pixel has the entry of its own colour');

    my $last = { %$solid };
    substr($last->{rgba}, 4 * 7, 4) = pack 'C4', 77, 77, 77, 0;
    $read = walked(encode($last, format => 'gif'));
    is(join(' | ', map { "@$_" } @{ $read->{table} }), '0 0 0 | 200 10 10 | 10 200 10 | 10 10 200', 'clear is the first entry, and black, though the clear pixel is the last one met');
    is(join(' ', unpack 'C*', $read->{entries}), '1 2 1 3 2 1 3 0', 'with every colour one entry later for it');
    is_deeply([ complaints(encode($last, format => 'gif'), $last) ], [], 'in the file the rules give');

    my $black = picture(3, 1, sub { $_[0] == 1 ? (0, 0, 0, 0) : (0, 0, 0, 255) });
    $read = walked(encode($black, format => 'gif'));
    is(join(' ', unpack('C*', $read->{entries}), scalar @{ $read->{table} }), '1 0 1 2', 'a solid black pixel has an entry of its own, which is not the clear one, black though both are');
    is(unpack('H*', decode(encode($black, format => 'gif'))->{rgba}), '000000ff00000000000000ff', 'and comes back solid');

    my $same = picture(2, 2, sub { (50, 60, 70, (255, 128, 200, 254)[ $_[0] ]) });
    $read = walked(encode($same, format => 'gif'));
    is(join(' ', unpack('C*', $read->{entries}), scalar @{ $read->{table} }), '0 0 0 0 2', 'pixels of one colour that are solid in different degrees are one colour');
}

# ---- 256 colours and one more --------------------------------------------------

{
    stand_by();
    my $fills = picture(32, 16, sub { (colour($_[0] % 256), 255) });
    my $gif   = encode($fills, format => 'gif');
    is_deeply([ complaints($gif, $fills) ], [], 'a picture of exactly 256 colours is written with an entry for each');
    is(decode($gif)->{rgba}, $fills->{rgba}, 'and comes back the same, every byte');

    my $with_clear = picture(32, 16, sub { $_[0] % 256 == 100 ? (0, 0, 0, 0) : (colour($_[0] % 256), 255) });
    $gif = encode($with_clear, format => 'gif');
    is_deeply([ complaints($gif, $with_clear) ], [], 'one of 255 colours and one clear is written with an entry for each');
    is(decode($gif)->{rgba}, $with_clear->{rgba}, 'and comes back the same, every byte');

    my $over = picture(32, 16, sub { (colour($_[0] % 257), 255) });
    $gif = encode($over, format => 'gif');
    is_deeply([ complaints($gif, $over, every => 1) ], [], 'one of 257 colours is written with the table and the entries the second program makes');
    my $back = decode($gif);
    isnt($back->{rgba}, $over->{rgba}, 'and does not come back the same');
    my %shown = map { $_ => 1 } unpack '(a4)*', $back->{rgba};
    is(scalar keys %shown, 256, 'every pixel of it comes back as one of 256 colours');
    my $near = grep { my @was = unpack 'C3', substr $over->{rgba}, 4 * $_, 3; my @is = unpack 'C3', substr $back->{rgba}, 4 * $_, 3; abs($was[0] - $is[0]) + abs($was[1] - $is[1]) + abs($was[2] - $is[2]) > 3 } 0 .. 511;
    is($near, 0, 'and none is more than a step or two from what it was');

    my $both = picture(32, 16, sub { $_[0] == 300 ? (1, 2, 3, 0) : (colour($_[0] % 256), 255) });
    $gif = encode($both, format => 'gif');
    is_deeply([ complaints($gif, $both, every => 1) ], [], 'one of 256 colours and one clear, which is 257, has its colours cut to 255');
    %shown = map { $_ => 1 } unpack '(a4)*', decode($gif)->{rgba};
    is_deeply([ scalar keys %shown, $shown{"\0\0\0\0"} ], [ 256, 1 ], 'and comes back as 255 colours and clear');
}

# ---- F6: the cut, held to the second program -----------------------------------

# Whether any pixel has an entry that is further from it than another is,
# or as far as one with a lower number. Worked out here and not by the
# second program, from what a reader finds in the file and from nothing
# else. The second number is how many colours had two entries as near as
# each other to choose between.
sub further {
    my ($picture, $read) = @_;
    my @table = @{ $read->{table} };
    my @entry = unpack 'C*', $read->{entries};
    my (%looked, $level);
    my ($off, $i) = (0, 0);
    for my $pixel (unpack '(a4)*', $picture->{rgba}) {
        my $own = $entry[ $i++ ];
        my ($red, $green, $blue, $solid) = unpack 'C4', $pixel;
        if ($solid < 128) {
            $off++ if $own != 0 || !$read->{clear};
            next;
        }
        next if $looked{"$red $green $blue $own"}++;
        my @far = map { ($red - $_->[0])**2 + ($green - $_->[1])**2 + ($blue - $_->[2])**2 } @table;
        my @as_near = grep { $far[$_] <= $far[$own] } $read->{clear} .. $#table;
        $off++ if $own < $read->{clear} || $as_near[0] != $own;
        $level++ if @as_near > 1;
    }
    return ($off, $level // 0);
}

{
    stand_by();
    # A colour that is unlike every other for as many as are asked for.
    my $apart = sub { my ($k) = @_; return (($k * 7) & 255, ($k >> 5) * 9 & 255, ($k * 3 + ($k >> 8) * 50) & 255) };
    my @made = (
        [ 'noise, every pixel a colour of its own', picture(24, 24, sub { (any(256), any(256), any(256), 255) }) ],
        [ 'red by green, a smooth slope each way', picture(32, 32, sub { (8 * ($_[0] % 32), 8 * int($_[0] / 32), 128, 255) }) ],
        [ 'a slope of greys with a little blue in it', picture(40, 16, sub { my $v = int($_[0] * 255 / 639); ($v, $v, ($v + $_[0] % 3) & 255, 255) }) ],
        [ 'one colour over half of it and noise near that colour', picture(40, 30, sub { $_[0] % 2 ? (100, 150, 200, 255) : (96 + any(9), 146 + any(9), 196 + any(9), 255) }) ],
        [ 'five knots of colour', picture(24, 24, sub { my $k = any(5); (40 * $k + any(12), 250 - 50 * $k + any(6), 30 + 20 * $k + any(20), 255) }) ],
        [ 'a heavy knot and a light one far from it', picture(24, 24, sub { $_[0] % 9 ? (20 + any(30), 20 + any(30), 20 + any(30), 255) : (220 + any(30), 200 + any(30), 10 + any(8), 255) }) ],
        [ 'a long thin box, all along blue', picture(20, 30, sub { ($_[0] % 3, int($_[0] / 300), $_[0] % 256, 255) }) ],
        [ 'three hundred colours, a few of them very many times', picture(40, 30, sub { ($apart->($_[0] < 300 ? $_[0] : any(12)), 255) }) ],
        [ 'exactly 257 colours, once each', picture(257, 1, sub { ($apart->($_[0]), 255) }) ],
        [ '257 colours, one of them on nine pixels in ten', picture(50, 60, sub { ($apart->($_[0] % 10 ? 77 : int($_[0] / 10) % 257), 255) }) ],
        [ 'the eight corners and noise between them', picture(24, 24, sub { $_[0] < 64 ? ((($_[0] & 1) * 255, (($_[0] >> 1) & 1) * 255, (($_[0] >> 2) & 1) * 255), 255) : (any(256), any(256), any(256), 255) }) ],
        [ 'a square of red by green, each colour once, so that sides and boxes are alike', picture(17, 17, sub { (15 * ($_[0] % 17), 15 * int($_[0] / 17), 0, 255) }) ],
        [ 'the same of green by blue', picture(17, 17, sub { (0, 15 * ($_[0] % 17), 15 * int($_[0] / 17), 255) }) ],
        [ 'the same of red by blue, each colour four times', picture(34, 34, sub { (15 * ($_[0] % 17), 0, 15 * (int($_[0] / 34) % 17), 255) }) ],
        [ 'one row of 600', picture(600, 1, sub { (any(256), any(64), any(256), 255) }) ],
        [ 'one column of 600', picture(1, 600, sub { (any(64), any(256), any(256), 255) }) ],
        [ 'three thousand colours', picture(64, 48, sub { (any(256), any(256), any(256), 255) }) ],
        [ 'noise with a clear pixel first', picture(24, 24, sub { $_[0] ? (any(256), any(256), any(256), 255) : (5, 6, 7, 0) }) ],
        [ 'a slope with a clear pixel last', picture(32, 32, sub { $_[0] == 1023 ? (0, 0, 0, 100) : (8 * ($_[0] % 32), 128, 8 * int($_[0] / 32), 255) }) ],
        [ 'noise, solid in every degree, so that half of it is clear', picture(30, 30, sub { (any(256), any(256), any(256), any(256)) }) ],
    );
    my (@wrong, @far, $with_clear, $level, $colours);
    for my $one (@made) {
        stand_by();
        my ($what, $picture) = @$one;
        my $made = $tabled->($picture->{rgba});
        die "$what was to have more colours than a table holds" unless $made->{cut};
        my $gif = encode($picture, format => 'gif');
        push @wrong, map { "$what: $_" } complaints($gif, $picture, every => 1);
        my ($off, $alike) = further($picture, walked($gif));
        push @far, "$what: $off" if $off;
        $level      += $alike;
        $with_clear += $made->{clear};
        my %seen = map { $_ => 1 } grep { ord(substr $_, 3, 1) >= 128 } unpack '(a4)*', $picture->{rgba};
        $colours += keys %seen;
    }
    is(scalar @made, 20, 'twenty pictures were made that each have more colours than a table holds');
    is($with_clear, 3, 'three of them with a clear pixel');
    is_deeply(\@wrong, [], "the table of each is the table the second program cuts from the words of the contract, and every pixel has the entry it gives: $colours colours in all");
    is_deeply(\@far, [], 'no pixel of any of them is given an entry that is further from it than another entry is');
    cmp_ok($level, '>=', 20, "$level of the colours had two entries as near as each other, and each took the one with the lower number");

    # What the cut counts is pixels and not colours.
    my ($what, $picture) = @{ $made[9] };
    my $read = walked(encode($picture, format => 'gif'));
    my @heavy = $apart->(77);
    is(scalar(grep { "@$_" eq "@heavy" } @{ $read->{table} }), 1, 'a colour on nine pixels in ten has an entry that is that colour and no other');
    my $back = decode(encode($picture, format => 'gif'))->{rgba};
    my @moved = grep { substr($picture->{rgba}, 4 * $_, 3) eq pack('C3', @heavy) && substr($back, 4 * $_, 4) ne pack('C4', @heavy, 255) } 0 .. 2999;
    is_deeply(\@moved, [], 'and every pixel of that colour comes back as it was');

    ($what, $picture) = @{ $made[3] };
    $read = walked(encode($picture, format => 'gif'));
    is(scalar(grep { "@$_" eq '100 150 200' } @{ $read->{table} }), 1, 'so has a colour on half the pixels, with noise all round it');
}

# ---- F7: the packing -------------------------------------------------------------

{
    stand_by();
    my $one = picture(400, 250, sub { (10, 200, 30, 255) });
    my $gif = encode($one, format => 'gif');
    my $read = walked($gif);
    is_deeply([ complaints($gif, $one) ], [], 'a picture of one colour and 100,000 pixels, whose strings are the longest there can be, is the file the rules give');
    is(decode($gif)->{rgba}, $one->{rgba}, 'and comes back the same');
    cmp_ok(length $gif, '<', 700, 'in ' . length($gif) . ' bytes, since each code holds one pixel more than the last');
    is($read->{clears}, 1, 'its list of codes is never full, so the code that clears is written the once');

    $state = 77;
    my $noise = picture(400, 250, sub { (colour(any(256)), 255) });
    $gif  = encode($noise, format => 'gif');
    $read = walked($gif);
    is_deeply([ complaints($gif, $noise) ], [], 'a picture of 100,000 pixels of 256 colours in no order is the file the rules give');
    is(decode($gif)->{rgba}, $noise->{rgba}, 'and comes back the same');
    cmp_ok($read->{clears}, '>=', 15, 'its list of codes was full ' . ($read->{clears} - 1) . ' times, and each time the code that clears was written where a reader looks for it');

    my $pair = picture(400, 250, sub { (colour(any(2)), 255) });
    $gif  = encode($pair, format => 'gif');
    $read = walked($gif);
    is_deeply([ complaints($gif, $pair) ], [], 'so is one of two colours in no order, whose codes begin at three bits');
    cmp_ok($read->{clears}, '>=', 2, 'and whose list was full ' . ($read->{clears} - 1) . ' times, with codes of every length from 3 bits to 12');

    my $turn = picture(400, 250, sub { (colour($_[0] % 2), 255) });
    $gif = encode($turn, format => 'gif');
    is_deeply([ complaints($gif, $turn) ], [], 'a picture of two colours in turn is the file the rules give');
    is(decode($gif)->{rgba}, $turn->{rgba}, 'and comes back the same');
}

{
    stand_by();
    # Where a picture ends decides how its last codes are written, so
    # pictures are made that end at each place that matters. A row of
    # entries is packed here with a watch on it, which says of every pixel
    # what would be so had the picture ended there.
    for my $kind ([ 256, 8, 7000 ], [ 2, 2, 60000 ], [ 16, 4, 12000 ]) {
        stand_by();
        my ($colours, $least, $long) = @$kind;
        $state = 1000 + $colours;
        my @row = map { any($colours) } 1 .. $long;
        # Every colour is in the first of them, so that a picture cut short
        # anywhere after has the same table.
        @row[ 0 .. $colours - 1 ] = 0 .. $colours - 1;
        my @watch;
        packed_again(pack('C*', @row), $least, \@watch);
        my $written = sub {
            my ($pixels) = @_;
            my $picture = picture($pixels, 1, sub { (colour($row[ $_[0] ]), 255) });
            my $gif = encode($picture, format => 'gif');
            return ($gif, $picture);
        };

        # The list is full on the last pixel: that pixel makes the writer
        # clear, and it is then the only code before the one that ends.
        my ($full) = grep { $watch[$_][2] } $colours .. $#watch;
        die "a row of $colours colours never filled its list" unless defined $full;
        my (@wrong, @ends);
        for my $pixels ($full, $full + 1, $full + 2) {
            my ($gif, $picture) = $written->($pixels);
            push @wrong, map { "$pixels pixels: $_" } complaints($gif, $picture);
            push @ends, walked($gif)->{clears};
        }
        is_deeply(\@wrong, [], "of $colours colours: a picture whose last pixel is the one that fills the list of codes, one a pixel shorter and one a pixel longer, are each the file the rules give");
        is("@ends", '1 2 2', 'the first of them clears once, at its beginning, and the other two a second time');

        # The list would be full had one more string been numbered: no code
        # that clears is written, since nothing follows but the end.
        my ($brim) = grep { $watch[$_][0] == 4095 && !$watch[$_][2] } 0 .. $#watch;
        my ($gif, $picture) = $written->($brim + 1);
        is_deeply([ complaints($gif, $picture), walked($gif)->{clears} ], [ 1 ], 'a picture that ends with every number given but the last does not clear before it ends');

        # The bits in use go up at the very end, for the code that ends.
        my (@steps, %stepped);
        for my $at (0 .. $#watch) {
            my ($next, $size) = @{ $watch[$at] };
            next unless $next == 1 << $size and !$stepped{$size}++;
            my ($file, $shown) = $written->($at + 1);
            push @steps, "$size bits: $_" for complaints($file, $shown);
        }
        is_deeply(\@steps, [], 'pictures that end just where a reader takes one bit more, at each length of code from ' . ($least + 1) . ' bits to 11, end with the code that ends at the longer length');
        is(join(' ', sort { $a <=> $b } keys %stepped), join(' ', $least + 1 .. 11), 'which was every length there is');

        # Blocks. The bytes a picture packs to are known from the watch, so
        # pictures are picked that fill their last block, miss it by a byte
        # and pass it by a byte.
        my (%by_bytes, @shapes, @off);
        for my $at ($colours - 1 .. $#watch) {
            my $bytes = int(($watch[$at][3] + 7) / 8);
            $by_bytes{$bytes} //= $at + 1;
        }
        for my $bytes (254, 255, 256, 509, 510, 511, 765) {
            my $pixels = $by_bytes{$bytes} or next;
            my ($file, $shown) = $written->($pixels);
            push @off, map { "$bytes bytes: $_" } complaints($file, $shown);
            push @shapes, "$bytes=" . join '+', @{ walked($file)->{blocks} };
        }
        is_deeply(\@off, [], 'pictures that pack to a little under, to just, and to a little over a whole number of blocks are each the file the rules give');
        my %shape = map { split /=/ } @shapes;
        is_deeply([ @shape{ grep { $shape{$_} } 255, 510, 765 } ], [ grep { defined } map { $shape{$_} && join '+', (255) x ($_ / 255) } 255, 510, 765 ],
            'one that packs to a whole number of blocks has every block full, and an empty block after them: ' . join(', ', @shapes));
        cmp_ok(scalar(grep { $shape{$_} } 255, 510, 765), '>=', 1, 'and at least one such was found');
    }

    # Every length of picture from one pixel up, so that there is no place
    # a picture can end at which was not tried.
    $state = 5;
    my @row = map { any(4) } 1 .. 400;
    @row[ 0 .. 3 ] = 0 .. 3;
    my @wrong;
    for my $pixels (1 .. 400) {
        stand_by();
        my $picture = picture($pixels, 1, sub { (colour($row[ $_[0] ]), 255) });
        push @wrong, map { "$pixels pixels: $_" } complaints(encode($picture, format => 'gif'), $picture);
    }
    is_deeply(\@wrong, [], 'pictures of every length from 1 pixel to 400 are each the file the rules give');
    is(length encode(picture(1, 1, sub { (1, 2, 3, 255) }), format => 'gif'), 35, 'the smallest GIF there is, one solid pixel, is 35 bytes');
    is(length encode(picture(1, 1, sub { (1, 2, 3, 0) }), format => 'gif'), 43, 'and one clear pixel is 43, with the block that says it is clear');
}

# ---- the sides ---------------------------------------------------------------------

{
    stand_by();
    for my $size ([ 1, 1 ], [ 1, 1000 ], [ 1000, 1 ], [ 7, 5 ], [ 255, 2 ], [ 257, 3 ], [ 65535, 1 ], [ 1, 65535 ]) {
        my ($wide, $high) = @$size;
        my $picture = { width => $wide, height => $high, rgba => pack('C4', 1, 2, 3, 255) x ($wide * $high) };
        substr($picture->{rgba}, -4) = pack 'C4', 200, 100, 50, 255;
        my $gif = encode($picture, format => 'gif');
        is_deeply([ complaints($gif, $picture) ], [], "a picture of $wide by $high is written, and is the file the rules give");
    }

    # A side one longer than the format can say. The pixels are handed in,
    # and none is looked at: no memory is asked for.
    for my $size ([ 65536, 1 ], [ 1, 65536 ]) {
        my ($wide, $high) = @$size;
        my $long = { width => $wide, height => $high, rgba => "\0" x (4 * 65536) };
        Image::Pixels::_allocator_hook(-1);
        my $got   = said(\&encode, $long, format => 'gif');
        my $asked = Image::Pixels::_allocator_calls();
        Image::Pixels::_allocator_restore();
        is($got, "died: encode: a picture of $wide by $high is too large to be a gif", "a picture of $wide by $high has a side longer than a GIF can say, and is refused in words");
        is($asked, 0, 'before any memory is asked for');
    }
}

# ---- the same bytes, whatever the memory ---------------------------------------

{
    stand_by();
    my (@differ, @held);
    $state = 31;
    my @pictures = (
        picture(13, 7, sub { (colour($_[0] % 9), 255) }),
        picture(13, 7, sub { (colour($_[0] % 9), $_[0] * 3 & 255) }),
        picture(40, 30, sub { (any(256), any(256), any(256), 255) }),
        picture(40, 30, sub { (any(256), any(256), any(256), any(256)) }),
        $small,
    );
    for my $picture (@pictures) {
        my $plain = encode($picture, format => 'gif');
        Image::Pixels::_allocator_hook(-1);
        my $patterned = encode($picture, format => 'gif');
        my $again     = encode($picture, format => 'gif');
        push @held, Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        push @differ, "$picture->{width} by $picture->{height}" if $patterned ne $plain || $again ne $plain;
    }
    is_deeply(\@differ, [], 'the same picture is the same bytes each time it is written, and in memory that comes full of a pattern, whether its colours are few or are cut');
    is("@held", '0 0 0 0 0', 'with nothing held once they are handed over');
}

# ---- memory that runs out ------------------------------------------------------

{
    stand_by();
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    my $to  = "$dir/starved.gif";
    $state = 41;
    for my $case (
        [ 'of few colours'                        => picture(40, 30, sub { (colour($_[0] % 50), 255) }) ],
        [ 'of few colours and a clear pixel'      => picture(40, 30, sub { (colour($_[0] % 50), $_[0] % 7 ? 255 : 0) }) ],
        [ 'whose colours are cut'                 => picture(40, 30, sub { (any(256), any(256), any(256), 255) }) ],
        [ 'whose colours are cut, with clear'     => picture(40, 30, sub { (any(256), any(256), any(256), any(256)) }) ],
        [ 'of 5,000 colours, which are counted in room that grows' => picture(100, 50, sub { (any(256), any(256), any(256), 255) }) ],
    ) {
        my ($what, $picture) = @$case;
        for my $way ([ 'encode' => sub { encode($picture, format => 'gif') } ], [ 'encode_file' => sub { encode_file($to, $picture); slurp($to) } ]) {
            my ($name, $call) = @$way;
            unlink $to;
            Image::Pixels::_allocator_hook(-1);
            my $whole = $call->();
            my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
            Image::Pixels::_allocator_restore();
            unlink $to;
            my @wrong;
            for my $room (0 .. $calls - 1) {
                Image::Pixels::_allocator_hook($room);
                my $got  = said($call);
                my $left = Image::Pixels::_allocator_live();
                Image::Pixels::_allocator_restore();
                push @wrong, "after $room: $got" if $got ne "died: $no_memory";
                push @wrong, "after $room: $left held" if $left != 0;
                push @wrong, "after $room: the directory holds " . names_in($dir) if names_in($dir) ne '';
            }
            Image::Pixels::_allocator_hook($calls);
            my $again = said($call);
            Image::Pixels::_allocator_restore();
            push @wrong, "with memory for all $calls it is other bytes, or none" if $again ne 'gave ' . unpack 'H*', $whole;
            is_deeply(\@wrong, [], "$name of a picture $what, with memory that ran out at each of its $calls askings in turn: each time the words are the words for no memory, nothing is held and no file is left");
            cmp_ok($calls, '>=', 4, 'which asked for memory for its colours, its entries, its strings and its bytes') if $name eq 'encode';
            is($live, 0, 'and held none when it was done') if $name eq 'encode';
        }
    }
}

# ---- a file ----------------------------------------------------------------------

{
    stand_by();
    my $dir   = File::Temp::tempdir(CLEANUP => 1);
    my $clear = picture(9, 4, sub { (colour($_[0]), 255 - 7 * $_[0]) });
    my $gif   = encode($small, format => 'gif');

    is(said(\&encode_file, "$dir/a.gif", $small), 'gave', 'encode_file writes a picture to a path that ends as a GIF does, and answers nothing');
    is(slurp("$dir/a.gif"), $gif, 'in the bytes encode gives for a GIF');
    is(decode_file("$dir/a.gif")->{rgba}, decode($gif)->{rgba}, 'which decode_file draws as decode draws those bytes');
    encode_file("$dir/B.GIF", $clear);
    is(slurp("$dir/B.GIF"), encode($clear, format => 'gif'), 'an ending in large letters names a GIF as well');
    encode_file("$dir/c.png", $small, format => 'gif');
    is(slurp("$dir/c.png"), $gif, 'and where the kind is named, a GIF is written whatever the path ends as');
    encode_file("$dir/d.gif", $small, format => 'png');
    is(substr(slurp("$dir/d.gif"), 0, 4), "\x89PNG", 'either way round');
    is(names_in($dir), 'B.GIF a.gif c.png d.gif', 'and nothing is left beside them');
}

# ---- what a GIF has no use for ---------------------------------------------------

{
    stand_by();
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    for my $setting ([ quality => 85 ], [ colour => 'full' ], [ over => [ 255, 255, 255 ] ]) {
        is(said(\&encode, $small, format => 'gif', @$setting), "died: encode: a gif has no use for $setting->[0]", "a GIF has no use for $setting->[0]: it has no setting at all");
        is(said(\&encode_file, "$dir/e.gif", $small, @$setting), "died: encode_file: a gif has no use for $setting->[0]", 'nor has one that is named by its ending');
    }
    is(names_in($dir), '', 'and none of those made a file');
}

done_testing;
