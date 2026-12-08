#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Digest::SHA ();
use File::Temp ();
use Image::Pixels qw(decode decode_file info encode encode_file);

# A JPEG as it is written. It is the one kind that does not keep the pixels
# it is given, so that a picture comes back from one says little. What is
# held here, with nothing from outside:
#
#   every mark of the file, in its order, and that there is no other
#   the divisors in the file for every quality, worked out here by the rule
#   the tables of codes, which are the standard's
#   the frame: one component for a grey picture and three for any other
#   that a pixel which is not solid is laid on a colour as the rule says
#   that what is read back is near what went in, by a measure
#
# The bytes themselves are held to another program's in xt/jpeg-outside.t.
# A few of them are kept here by their digests, as that program wrote them,
# so that a machine which writes other bytes is seen on the day it does.

eval { alarm 600 };

my %words     = Image::Pixels::_errors();
my $no_memory = $words{IMGPIX_E_MEMORY};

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

# Numbers drawn by sums that give the same on every perl.
my $state = 20261130;
sub draw { $state = ($state * 1664525 + 1013904223) % 4294967296; return int($state / 65536) % $_[0] }

# A picture of so many pixels a side, each made by a function of where it
# is.
sub made {
    my ($wide, $high, $pixel) = @_;
    return { width => $wide, height => $high, rgba => join '', map { my $y = $_; map { pack 'C4', $pixel->($_, $y) } 0 .. $wide - 1 } 0 .. $high - 1 };
}

# ---- the rules, worked out a second time -------------------------------------

# J4: one of red, green and blue of a pixel, laid on the same of a colour.
sub laid { my ($value, $solid, $beneath) = @_; return int(($value * $solid + $beneath * (255 - $solid) + 127) / 255) }

# A picture with every pixel laid on a colour, and so solid.
sub laid_on {
    my ($picture, @over) = @_;
    @over = (255, 255, 255) unless @over;
    my $rgba = join '', map {
        my ($r, $g, $b, $solid) = unpack 'C4', $_;
        $solid == 255 ? $_ : pack 'C4', laid($r, $solid, $over[0]), laid($g, $solid, $over[1]), laid($b, $solid, $over[2]), 255;
    } unpack '(a4)*', $picture->{rgba};
    return { %$picture, rgba => $rgba };
}

# The order the 64 values of a block are written in, from the corner out.
my @ORDER = (0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
             35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63);

# The divisors of the standard's Annex K, for brightness and for colour, a
# row at a time.
my @DIVISORS = (
    [ 16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, 14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62,
      18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92, 49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99 ],
    [ 17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, 24, 26, 56, 99, 99, 99, 99, 99, 47, 66, (99) x 6, (99) x 32 ],
);

# J3: the divisors a quality gives, in the order they are written in.
sub divisors_for {
    my ($which, $quality) = @_;
    my $scale = $quality < 50 ? int(5000 / $quality) : 200 - 2 * $quality;
    my @scaled = map { my $d = int(($_ * $scale + 50) / 100); $d < 1 ? 1 : $d > 255 ? 255 : $d } @{ $DIVISORS[$which] };
    return pack 'C*', @scaled[@ORDER];
}

# The tables of codes of Annex K, each as it lies in the file: how many
# codes there are of each length from 1 bit to 16, and then the values.
my %CODES = (
    '00' => '00010501010101010100000000000000' . '000102030405060708090a0b',
    '01' => '00030101010101010101010000000000' . '000102030405060708090a0b',
    '10' => '0002010303020403050504040000017d'
          . '01020300041105122131410613516107227114328191a1082342b1c11552d1f02433627282090a161718191a25262728292a3435363738393a43444546474849'
          . '4a535455565758595a636465666768696a737475767778797a838485868788898a92939495969798999aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4c5'
          . 'c6c7c8c9cad2d3d4d5d6d7d8d9dae1e2e3e4e5e6e7e8e9eaf1f2f3f4f5f6f7f8f9fa',
    '11' => '00020102040403040705040400010277'
          . '000102031104052131061241510761711322328108144291a1b1c109233352f0156272d10a162434e125f11718191a262728292a35363738393a434445464748'
          . '494a535455565758595a636465666768696a737475767778797a82838485868788898a92939495969798999aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3'
          . 'c4c5c6c7c8c9cad2d3d4d5d6d7d8d9dae2e3e4e5e6e7e8e9eaf2f3f4f5f6f7f8f9fa',
);

# The marks of a file, in their order, each with what it holds. The scan is
# everything after its head. undef, with a reason, where the bytes are not
# laid out as marks are.
sub marks {
    my ($jpeg) = @_;
    my ($at, @marks) = (0);
    while ($at < length $jpeg) {
        my ($ff, $mark) = unpack 'C C', substr $jpeg, $at, 2;
        return (undef, "no mark at $at") unless defined $mark && $ff == 0xFF;
        if ($mark == 0xD8) { push @marks, [ SOI => '' ]; $at += 2; next }
        return (undef, "the file stops inside a mark at $at") if length($jpeg) - $at < 4;
        my $len = unpack 'n', substr $jpeg, $at + 2, 2;
        return (undef, "a mark at $at runs past the end") if $len < 2 || $at + 2 + $len > length $jpeg;
        my %name = (0xE0 => 'APP0', 0xDB => 'DQT', 0xC0 => 'SOF0', 0xC4 => 'DHT', 0xDA => 'SOS');
        push @marks, [ $name{$mark} // sprintf('mark %02X', $mark), substr $jpeg, $at + 4, $len - 2 ];
        $at += 2 + $len;
        if ($mark == 0xDA) {
            push @marks, [ scan => substr $jpeg, $at ];
            last;
        }
    }
    return \@marks;
}

# What is wrong with a written file, held to the picture and the settings
# it was written from: every mark in its order and no other, the divisors
# the quality gives, the frame, the tables of codes, and a scan that holds
# no mark but the one that ends the file.
sub complaints {
    my ($jpeg, $picture, %how) = @_;
    my $quality = $how{quality} // 85;
    my $solid   = laid_on($picture, @{ $how{over} || [] });
    my $grey    = !grep { substr($_, 0, 1) ne substr($_, 1, 1) || substr($_, 1, 1) ne substr($_, 2, 1) } unpack '(a4)*', $solid->{rgba};
    my $halved  = !$grey && ($how{colour} // 'half') eq 'half';
    my ($marks, $why) = marks($jpeg);
    return $why unless $marks;
    my @wrong;
    my @want = ('SOI', 'APP0', ('DQT') x ($grey ? 1 : 2), 'SOF0', ('DHT') x ($grey ? 2 : 4), 'SOS', 'scan');
    my @got  = map { $_->[0] } @$marks;
    return "has the marks @got and not @want" if "@got" ne "@want";
    my %held;
    push @{ $held{ $_->[0] } }, $_->[1] for @$marks;
    push @wrong, 'does not say it is a JFIF of version 1.01 with no units, 1 by 1, and no small picture'
        if $held{APP0}[0] ne "JFIF\0" . pack 'C2 C n n C2', 1, 1, 0, 1, 1, 0, 0;
    for my $which (0 .. $#{ $held{DQT} }) {
        push @wrong, "has other divisors than quality $quality gives, in table $which" if $held{DQT}[$which] ne chr($which) . divisors_for($which, $quality);
    }
    my @parts = $grey ? ([ 1, 0x11, 0 ]) : ([ 1, $halved ? 0x22 : 0x11, 0 ], [ 2, 0x11, 1 ], [ 3, 0x11, 1 ]);
    push @wrong, 'has a frame of ' . unpack('H*', $held{SOF0}[0])
        if $held{SOF0}[0] ne pack('C n n C', 8, $picture->{height}, $picture->{width}, scalar @parts) . join '', map { pack 'C3', @$_ } @parts;
    my @tables = $grey ? qw(00 10) : qw(00 10 01 11);
    for my $i (0 .. $#tables) {
        push @wrong, "has a table of codes $tables[$i] that is not the standard's, or is out of its place"
            if unpack('H*', $held{DHT}[$i]) ne $tables[$i] . $CODES{ $tables[$i] };
    }
    push @wrong, 'has a scan headed ' . unpack('H*', $held{SOS}[0])
        if $held{SOS}[0] ne chr(scalar @parts) . join('', map { pack 'C2', $_->[0], $_->[2] ? 0x11 : 0 } @parts) . pack 'C3', 0, 63, 0;
    my $scan = $held{scan}[0];
    push @wrong, 'does not end with the mark that ends a JPEG' if substr($scan, -2) ne "\xFF\xD9";
    (my $body = substr $scan, 0, -2) =~ s/\xFF\x00//g;
    push @wrong, 'has a mark inside its scan' if $body =~ /\xFF/;
    push @wrong, 'has a scan that holds nothing' if !length $body;
    my $about = info($jpeg);
    push @wrong, 'has no size that info reads' unless $about && $about->{format} eq 'jpeg' && $about->{width} == $picture->{width} && $about->{height} == $picture->{height};
    my $back = decode($jpeg);
    push @wrong, 'is not drawn as a JPEG of the sides that went in'
        unless $back && $back->{format} eq 'jpeg' && $back->{width} == $picture->{width} && $back->{height} == $picture->{height};
    return @wrong;
}

# How far what a file is drawn as lies from the pixels it was written from,
# once those are laid on the colour: the mean distance of a sample, and the
# greatest. A sample is one of red, green and blue of one pixel.
sub distance {
    my ($jpeg, $picture, @over) = @_;
    my $back = decode($jpeg) or return (999, 999);
    my @was = map { (unpack 'C4', $_)[ 0 .. 2 ] } unpack '(a4)*', laid_on($picture, @over)->{rgba};
    my @is  = map { (unpack 'C4', $_)[ 0 .. 2 ] } unpack '(a4)*', $back->{rgba};
    return (999, 999) if @was != @is;
    my ($sum, $worst) = (0, 0);
    for my $i (0 .. $#was) {
        my $off = abs($is[$i] - $was[$i]);
        $sum += $off;
        $worst = $off if $off > $worst;
    }
    return ($sum / @was, $worst);
}

# The components of a file, as its frame gives them: how many, and how many
# of each there are to a unit, across and down.
sub frame {
    my ($jpeg) = @_;
    my ($marks) = marks($jpeg);
    my ($frame) = map { $_->[1] } grep { $_->[0] eq 'SOF0' } @{ $marks || [] };
    return 'no frame' unless defined $frame;
    return join ' ', map { sprintf '%02x', (unpack 'C3', substr $frame, 6 + 3 * $_, 3)[1] } 0 .. ord(substr $frame, 5, 1) - 1;
}

# ---- what it gives -------------------------------------------------------------

my $small = decode_file('t/data/smoke/smoke.png') or die 'the small picture is not drawn';
{
    my $jpeg = encode($small, format => 'jpeg');
    is(substr($jpeg, 0, 2), "\xFF\xD8", 'a picture is written as bytes that begin as a JPEG does');
    ok(!utf8::is_utf8($jpeg), 'and they are plain bytes');
    is(substr($jpeg, -2), "\xFF\xD9", 'that end as one does');
    my @all = encode($small, format => 'jpeg');
    is(scalar @all, 1, 'the bytes are all that is answered');
    is_deeply([ complaints($jpeg, $small) ], [], 'and they are laid out as the rules say, mark by mark');
    is(encode($small, format => 'jpeg'), $jpeg, 'written again, it is the same bytes');
    is(encode($small, format => 'jpeg', quality => 85), $jpeg, 'a quality of 85 is the quality where none is asked for');
    is(encode($small, format => 'jpeg', colour => 'half'), $jpeg, 'colour at half size is the colour where none is asked for');
    is(encode($small, format => 'jpeg', over => [ 255, 255, 255 ]), $jpeg, 'and white is what pixels are laid on where no colour is given');
    isnt(encode($small, format => 'jpeg', quality => 84), $jpeg, 'a quality of 84 is other bytes');
}

# ---- every picture that is drawn ----------------------------------------------

{
    my (%parts, %kinds, $drawn);
    for my $set ([ pictures => 200 ], [ pixels => 170 ]) {
        my ($name, $least) = @$set;
        my $dir = "t/data/$name";
        open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
        my (@wrong, $here);
        while (my $line = <$list>) {
            next if $line =~ /^#/;
            my ($file, $kind, $verdict) = split ' ', $line;
            next unless defined $verdict && $verdict eq 'drawn';
            my $picture = decode_file("$dir/$file") or die "$dir/$file is not drawn";
            # What a file says beside its pixels is written again with them,
            # and t/78-meta-write.t holds that. Here it is set aside: this is
            # what the pixels alone are written as.
            delete $picture->{meta};
            my $jpeg = encode($picture, format => 'jpeg');
            push @wrong, map { "$file $_" } complaints($jpeg, $picture);
            $parts{ scalar(() = frame($jpeg) =~ /\S+/g) }++;
            $kinds{$kind}++;
            $here++;
        }
        close $list;
        is_deeply(\@wrong, [], "each of the $here pictures of t/data/$name that are drawn is written as a JPEG that is laid out as the rules say, and is drawn again at its own size");
        cmp_ok($here, '>=', $least, 'which is all of them');
    }
    is(join(' ', sort keys %kinds), 'bmp gif jpeg png webp', 'they had been read from files of all five kinds');
    is(join(' ', sort keys %parts), '1 3', 'and some were grey and are written with brightness alone, and the rest with colour');
    cmp_ok($parts{1}, '>=', 30, "$parts{1} of them with one component") and cmp_ok($parts{3}, '>=', 100, "and $parts{3} with three");
}

# ---- near enough ---------------------------------------------------------------

# Twelve made pictures of 48 by 40. For each, at each of six qualities, the
# mean distance of a sample from the one handed in, as it was measured on
# the day the writer was held to another program's bytes. A file is right
# here when it is no further than that, with a fifth more and a half for
# room: the writer may come to do better, and must not come to do worse.
my $made_for_both = do './t/jpeg-pictures.pl' or die 'cannot load t/jpeg-pictures.pl: ' . ($@ || $!);
my @twelve = @{ $made_for_both->{pictures} };
is(scalar @twelve, 12, 'twelve made pictures, which another test hands to another program');
my @qualities = (1, 25, 50, 75, 85, 100);
my %measured = (
    half => {
        'noise in colour'    => [ 64.03, 57.06, 51.52, 46.11, 44.61, 43.73 ],
        'a slope of colour'  => [ 19.20, 3.31, 2.52, 2.16, 1.78, 1.52 ],
        'one colour'         => [ 15.33, 0.67, 1.00, 0.00, 0.00, 0.00 ],
        'noise in grey'      => [ 49.89, 27.35, 14.43, 7.45, 4.49, 0.09 ],
        'a slope of grey'    => [ 10.99, 1.67, 1.13, 0.33, 0.30, 0.01 ],
        'squares'            => [ 17.62, 6.88, 5.03, 1.12, 1.44, 0.00 ],
        'a harsh chequer'    => [ 136.19, 134.23, 134.06, 135.04, 135.28, 135.00 ],
        'stripes down'       => [ 28.25, 9.04, 7.38, 2.71, 2.21, 0.17 ],
        'stripes across'     => [ 23.74, 14.08, 5.33, 2.90, 1.70, 0.50 ],
        'steps'              => [ 14.69, 4.65, 3.53, 2.51, 2.39, 0.33 ],
        'marks on white'     => [ 34.90, 15.73, 8.00, 4.15, 2.56, 0.03 ],
        'clear to a degree'  => [ 40.66, 28.97, 22.35, 18.70, 16.93, 15.12 ],
    },
    full => {
        'noise in colour'    => [ 62.50, 48.79, 28.89, 15.14, 9.32, 0.47 ],
        'a slope of colour'  => [ 15.50, 3.16, 1.65, 1.14, 0.98, 0.40 ],
        'one colour'         => [ 15.33, 0.67, 1.00, 0.00, 0.00, 0.00 ],
        'noise in grey'      => [ 49.89, 27.35, 14.43, 7.45, 4.49, 0.09 ],
        'a slope of grey'    => [ 10.99, 1.67, 1.13, 0.33, 0.30, 0.01 ],
        'squares'            => [ 17.62, 6.88, 5.03, 1.12, 1.44, 0.00 ],
        'a harsh chequer'    => [ 16.02, 9.10, 11.59, 2.99, 4.84, 0.33 ],
        'stripes down'       => [ 25.83, 9.17, 7.25, 3.21, 2.50, 0.17 ],
        'stripes across'     => [ 23.29, 8.58, 6.25, 4.71, 2.21, 0.50 ],
        'steps'              => [ 12.21, 1.61, 0.94, 0.48, 0.33, 0.33 ],
        'marks on white'     => [ 34.90, 15.73, 8.00, 4.15, 2.56, 0.03 ],
        'clear to a degree'  => [ 40.71, 28.27, 20.69, 13.54, 8.89, 0.48 ],
    },
);
my %worst_at_100;
for my $colour (qw(half full)) {
    my (@far, @laid_out, @no_nearer, @sums);
    for my $one (@twelve) {
        my ($name, $picture) = @$one;
        my @means;
        for my $i (0 .. $#qualities) {
            my $jpeg = encode($picture, format => 'jpeg', quality => $qualities[$i], colour => $colour);
            push @laid_out, map { "$name at $qualities[$i] $_" } complaints($jpeg, $picture, quality => $qualities[$i], colour => $colour);
            my ($mean, $worst) = distance($jpeg, $picture);
            push @means, $mean;
            $sums[$i] += $mean;
            my $bound = $measured{$colour}{$name}[$i] * 1.2 + 0.5;
            push @far, sprintf '%s at %d: %.2f, and %.2f was measured', $name, $qualities[$i], $mean, $measured{$colour}{$name}[$i] if $mean > $bound;
            $worst_at_100{$colour}{$name} = $worst if $qualities[$i] == 100;
        }
        note(sprintf "%-18s colour %s: %s", $name, $colour, join ' ', map { sprintf '%6.2f', $_ } @means) if $ENV{IMGPIX_MEASURE};
        push @no_nearer, sprintf '%s: %.2f at 100 and %.2f at 1', $name, $means[-1], $means[0] if $means[-1] > $means[0];
    }
    is_deeply(\@laid_out, [], "twelve made pictures at six qualities, colour $colour: each file is laid out as the rules say");
    is_deeply(\@far, [], 'and each is drawn no further from what went in than was measured, with a fifth more and a half for room');
    is_deeply(\@no_nearer, [], 'each is nearer at a quality of 100 than at 1, or as near');
    my @rises = grep { $sums[$_] > $sums[ $_ - 1 ] } 1 .. $#sums;
    is_deeply([ map { $qualities[$_] } @rises ], [], 'and the twelve together are nearer at each quality than at the one below it: '
        . join ', ', map { sprintf '%.1f', $_ / @twelve } @sums);
}
{
    # With colour kept whole and nothing divided by more than 1, every
    # sample is close to what went in. The most it was off, on the day, was 4.
    my @off = map { "$_: $worst_at_100{full}{$_}" } grep { $worst_at_100{full}{$_} > 5 } sort keys %{ $worst_at_100{full} };
    is_deeply(\@off, [], 'at a quality of 100 with colour whole, no sample of any of the twelve is more than 5 from what went in');
    my ($most) = sort { $b <=> $a } values %{ $worst_at_100{full} };
    cmp_ok($most, '>=', 1, "the most that one is off is $most, which is not nothing: a JPEG does not keep its pixels");
}

# ---- the edges ---------------------------------------------------------------

{
    # Sides of one block less one, a block, and a block more one, and of two
    # blocks likewise: where a picture ends inside a block, or inside a unit
    # of four. A slope is written, which a JPEG holds well, so a side that
    # was filled out wrongly would show.
    my @sides = (1, 7, 8, 9, 15, 16, 17, 33);
    my (@wrong, $worst_mean, $written);
    $worst_mean = 0;
    for my $wide (@sides) {
        for my $high (@sides) {
            my $picture = made($wide, $high, sub { (40 + $_[0] * 5, 60 + $_[1] * 5, 100 + ($_[0] + $_[1]) * 2, 255) });
            for my $colour (qw(half full)) {
                my $jpeg = encode($picture, format => 'jpeg', colour => $colour);
                push @wrong, map { "$wide by $high, colour $colour: $_" } complaints($jpeg, $picture, colour => $colour);
                my ($mean) = distance($jpeg, $picture);
                $worst_mean = $mean if $mean > $worst_mean;
                push @wrong, sprintf '%d by %d, colour %s: a mean of %.2f from what went in', $wide, $high, $colour, $mean if $mean > 3;
                $written++;
            }
        }
    }
    is_deeply(\@wrong, [], "$written pictures with sides of 1, 7, 8, 9, 15, 16, 17 and 33, each way round and with colour halved and whole, are each laid out as the rules say and drawn near what went in");
    cmp_ok($worst_mean, '<=', 3, sprintf 'the furthest of them is a mean of %.2f from what went in', $worst_mean);
}

# ---- one component or three ---------------------------------------------------

{
    my $grey = made(20, 12, sub { my $g = ($_[0] * 11 + $_[1] * 7) & 255; ($g, $g, $g, 255) });
    is(frame(encode($grey, format => 'jpeg')), '11', 'a picture that is grey in every pixel has one component, by its frame');
    is(encode($grey, format => 'jpeg', colour => 'full'), encode($grey, format => 'jpeg'), 'and is the same bytes whatever is asked of its colour, since it has none');
    my (@not_three, @other);
    for my $place (0, 119, 239) {
        for my $part (0 .. 2) {
            my $nearly = { %$grey };
            my $value  = ord substr $nearly->{rgba}, 4 * $place + $part, 1;
            substr($nearly->{rgba}, 4 * $place + $part, 1) = chr($value ? $value - 1 : 1);
            push @not_three, "pixel $place, part $part" if frame(encode($nearly, format => 'jpeg')) ne '22 11 11';
            push @other, "pixel $place, part $part" if frame(encode($nearly, format => 'jpeg', colour => 'full')) ne '11 11 11';
        }
    }
    is_deeply(\@not_three, [], 'with one of red, green and blue of one pixel off grey by one, wherever the pixel is, it has three, and four blocks of brightness to one of each colour');
    is_deeply(\@other, [], 'and with colour kept whole it has three with one block of each');

    # A pixel that is not grey until it is laid on white, and one that is
    # grey until it is.
    my $clear = { width => 2, height => 1, rgba => pack 'C8', 90, 90, 90, 255, 12, 200, 77, 0 };
    is(frame(encode($clear, format => 'jpeg')), '11', 'a pixel of a colour that is wholly clear is the white it is laid on, and the picture is grey');
    is(frame(encode($clear, format => 'jpeg', over => [ 1, 2, 3 ])), '22 11 11', 'and laid on a colour it is not');
}

# ---- what a pixel that is not solid is laid on --------------------------------

{
    my $picture = made(21, 13, sub { (draw(256), draw(256), draw(256), ($_[0] * 13 + $_[1] * 29) & 255) });
    my @differ;
    for my $over ([], [ 255, 255, 255 ], [ 0, 0, 0 ], [ 10, 200, 90 ], [ 255, 0, 128 ]) {
        for my $colour (qw(half full)) {
            my @given = (format => 'jpeg', quality => 90, colour => $colour, @$over ? (over => $over) : ());
            push @differ, "over @$over, colour $colour" if encode($picture, @given) ne encode(laid_on($picture, @$over), format => 'jpeg', quality => 90, colour => $colour);
        }
    }
    is_deeply(\@differ, [], 'a picture with pixels of every degree of solid, laid on white, on black and on two colours, is the bytes of the picture laid on each here by the rule and handed in solid');

    my $solid = laid_on($picture);
    my $plain = encode($solid, format => 'jpeg');
    my @read = grep { encode($solid, format => 'jpeg', over => $_) ne $plain } [ 0, 0, 0 ], [ 1, 2, 3 ], [ 255, 255, 254 ];
    is_deeply(\@read, [], 'and the colour is looked at only where a pixel is not solid: a solid picture is the same bytes whatever it is');

    # A picture that is wholly clear is the colour it is laid on. Where
    # that is a grey it comes back exactly, at a quality of 100.
    my $none = made(16, 16, sub { (draw(256), draw(256), draw(256), 0) });
    my @off;
    for my $over ([ 255, 255, 255 ], [ 0, 0, 0 ], [ 77, 77, 77 ]) {
        my $back = decode(encode($none, format => 'jpeg', quality => 100, over => $over));
        push @off, "@$over" if $back->{rgba} ne pack('C4', @$over, 255) x 256;
    }
    is_deeply(\@off, [], 'a picture that is wholly clear, laid on white, on black and on a grey, is drawn as exactly that at a quality of 100');
    my ($mean, $worst) = distance(encode($none, format => 'jpeg', quality => 100, colour => 'full', over => [ 10, 200, 90 ]), $none, 10, 200, 90);
    cmp_ok($worst, '<=', 2, "and laid on a colour it is drawn within $worst of it");

    # A grey pixel at 128 solid on a grey: the mix of the rule, exactly.
    my $half = made(8, 8, sub { (200, 200, 200, 128) });
    my $mix  = laid(200, 128, 40);
    is($mix, 120, 'by the rule, 200 at 128 solid on 40 is 120');
    is(decode(encode($half, format => 'jpeg', quality => 100, over => [ 40, 40, 40 ]))->{rgba}, pack('C4', $mix, $mix, $mix, 255) x 64,
        'and that is what a picture of such pixels is drawn as');
    is(decode(encode($half, format => 'jpeg', quality => 100))->{rgba}, pack('C4', (laid(200, 128, 255)) x 3, 255) x 64, 'on white, where no colour is given, it is 227');
}

# ---- the divisors, for every quality -------------------------------------------

{
    my $picture = made(9, 9, sub { (draw(256), draw(256), draw(256), 255) });
    my (@wrong, %seen);
    for my $quality (1 .. 100) {
        my $jpeg = encode($picture, format => 'jpeg', quality => $quality);
        my ($marks) = marks($jpeg);
        my @tables = map { $_->[1] } grep { $_->[0] eq 'DQT' } @{ $marks || [] };
        push @wrong, $quality unless @tables == 2 && $tables[0] eq "\0" . divisors_for(0, $quality) && $tables[1] eq "\1" . divisors_for(1, $quality);
        $seen{"@tables"}++;
    }
    is_deeply(\@wrong, [], 'for every quality from 1 to 100 the divisors in the file are those the rule gives, worked out here: the standard\'s, scaled, none under 1 and none over 255');
    is(scalar keys %seen, 100, 'and no two qualities have the same');
    is(divisors_for(0, 50), pack('C*', @{ $DIVISORS[0] }[@ORDER]), 'at a quality of 50 they are the standard\'s own');
    is(divisors_for(0, 100) . divisors_for(1, 100), "\1" x 128, 'at 100 every one is 1');
    is(divisors_for(1, 1), "\xFF" x 64, 'and at 1 every one for colour is 255, which is as large as this kind of JPEG has');
}

# ---- the largest values a block can hold ---------------------------------------

{
    # A block whose pixels are black and white by the sign of one wave of
    # the transform has the largest value that wave can have, which takes
    # the longest code there is. And a white block beside a black one has
    # the largest step between two first values.
    my @sign  = (1, -1, -1, 1, 1, -1, -1, 1);
    my $wave  = made(8, 8, sub { my $v = $sign[ $_[0] ] * $sign[ $_[1] ] > 0 ? 255 : 0; ($v, $v, $v, 255) });
    my $steps = made(32, 8, sub { my $v = ($_[0] >> 3) & 1 ? 0 : 255; ($v, $v, $v, 255) });
    for my $case ([ 'a block of the harshest wave' => $wave ], [ 'white blocks and black by turns' => $steps ]) {
        my ($what, $picture) = @$case;
        my $jpeg = encode($picture, format => 'jpeg', quality => 100);
        is_deeply([ complaints($jpeg, $picture, quality => 100) ], [], "$what is written at a quality of 100");
        my ($mean, $worst) = distance($jpeg, $picture);
        cmp_ok($worst, '<=', 2, "and is drawn within $worst of what went in");
    }
}

# ---- a side ----------------------------------------------------------------------

{
    my $long = { width => 65535, height => 1, rgba => pack('C4', 9, 9, 9, 255) x 65535 };
    my $jpeg = encode($long, format => 'jpeg');
    is_deeply([ complaints($jpeg, $long) ], [], 'a picture of 65,535 across, which is the longest side a JPEG has, is written');
    my $tall = { width => 1, height => 65535, rgba => $long->{rgba} };
    is_deeply([ complaints(encode($tall, format => 'jpeg'), $tall) ], [], 'and so is one of 65,535 down');
    for my $sides ([ 65536, 1 ], [ 1, 65536 ]) {
        my $over = { width => $sides->[0], height => $sides->[1], rgba => pack('C4', 9, 9, 9, 255) x 65536 };
        Image::Pixels::_allocator_hook(-1);
        my $got   = said(\&encode, $over, format => 'jpeg');
        my $asked = Image::Pixels::_allocator_calls();
        Image::Pixels::_allocator_restore();
        is("$got, $asked asked for", "died: encode: a picture of $sides->[0] by $sides->[1] is too large to be a jpeg, 0 asked for",
            "a side of 65,536 is too large for one, and is refused before any memory is asked for: $sides->[0] by $sides->[1]");
    }
}

# ---- settings out of their range ---------------------------------------------

{
    local $SIG{__WARN__} = sub { };
    my @wrong;
    for my $quality (0, 101, -1, 85.5, '85.5', 'high', '', ' ', '8e1', 1000, 4294967296, [ 85 ], \85) {
        my $got = said(\&encode, $small, format => 'jpeg', quality => $quality);
        push @wrong, (ref $quality ? ref $quality : "'$quality'") . ": $got" if $got ne 'died: encode: quality is a whole number from 1 to 100';
    }
    is_deeply(\@wrong, [], 'a quality is a whole number from 1 to 100 and nothing else: not 0, not 101, no fraction, no word and no reference');
    my @taken = grep { said(\&encode, $small, format => 'jpeg', quality => $_) !~ /\Agave ffd8/ } 1, 100, '50', ' 50', '50.0', 50.0, '+7';
    is_deeply(\@taken, [], 'and a whole number is one however it is spelt');

    @wrong = ();
    for my $colour ('', 'whole', 'FULL', 'Half', 'full ', "full\0", '4:4:4', 0, 1) {
        my $got = said(\&encode, $small, format => 'jpeg', colour => $colour);
        push @wrong, "'$colour': $got" if $got ne 'died: encode: colour is half or full';
    }
    is_deeply(\@wrong, [], 'colour is half or full, in those letters, and nothing else');
    is(said(\&encode, $small, format => 'jpeg', colour => [ 'full' ]), 'died: a reference is not bytes', 'nor a reference');

    @wrong = ();
    my $not_over = 'died: encode: over is three whole numbers from 0 to 255: red, green and blue';
    for my $over ([ 1, 2 ], [ 1, 2, 3, 4 ], [], [ 1, 2, 256 ], [ -1, 2, 3 ], [ 1, 2.5, 3 ], [ 1, 'two', 3 ], [ 1, undef, 3 ], [ 1, [ 2 ], 3 ], 'white', 16777215, { red => 1 }, \'1 2 3') {
        my $got = said(\&encode, $small, format => 'jpeg', over => $over);
        push @wrong, (ref $over eq 'ARRAY' ? '[' . join(' ', map { $_ // 'undef' } @$over) . ']' : ref $over || "'$over'") . ": $got" if $got ne $not_over;
    }
    is_deeply(\@wrong, [], 'over is a list of three whole numbers from 0 to 255 and nothing else: not two, not four, not 256, no fraction, no word, and not a word in place of the list');
    like(said(\&encode, $small, format => 'jpeg', over => bless([ 1, 2, 3 ], 'Image::Pixels::AColour')), qr/\Agave ffd8/, 'a list that is an object is a list');
    {
        # A list whose numbers are fetched when they are read: each is
        # fetched once, and the bytes are those of the plain list.
        no strict 'refs';
        my $counted = 'Image::Pixels::CountedList';
        *{"${counted}::TIEARRAY"}  = sub { my ($class, @values) = @_; return bless { values => [@values], fetched => [ (0) x @values ] }, $class };
        *{"${counted}::FETCH"}     = sub { $_[0]{fetched}[ $_[1] ]++; return $_[0]{values}[ $_[1] ] };
        *{"${counted}::FETCHSIZE"} = sub { return scalar @{ $_[0]{values} } };
        my $clear = $twelve[11][1];
        tie my @tied, $counted, 10, 200, 90;
        is(encode($clear, format => 'jpeg', over => \@tied), encode($clear, format => 'jpeg', over => [ 10, 200, 90 ]), 'a list whose numbers are fetched as they are read is the list of what is fetched');
        is("@{ tied(@tied)->{fetched} }", '1 1 1', 'and each of the three is fetched once');
        tie my @short, $counted, 10, 200;
        is(said(\&encode, $clear, format => 'jpeg', over => \@short), $not_over, 'such a list of two is refused as any list of two is');
    }
    is(said(\&encode, $small, format => 'jpeg', quality => undef, colour => undef, over => undef), 'gave ' . unpack('H*', encode($small, format => 'jpeg')),
        'and a setting given as undef is a setting not given');
}

# ---- the same bytes, whatever the memory ---------------------------------------

{
    my (@differ, @held);
    for my $case ([ $twelve[0][1] ], [ $twelve[0][1], colour => 'full' ], [ $twelve[3][1] ], [ $twelve[11][1], over => [ 3, 30, 200 ] ], [ made(17, 9, sub { (draw(256), 5, 250, 255) }) ]) {
        my ($picture, @how) = @$case;
        my $plain = encode($picture, format => 'jpeg', @how);
        Image::Pixels::_allocator_hook(-1);
        my $patterned = encode($picture, format => 'jpeg', @how);
        push @held, Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        push @differ, "$picture->{width} by $picture->{height} @how" if $patterned ne $plain;
    }
    is_deeply(\@differ, [], 'the same picture is the same bytes in memory that comes full of a pattern: nothing is read that was not written');
    is("@held", '0 0 0 0 0', 'with nothing held once they are handed over');
}

# ---- memory that runs out ------------------------------------------------------

{
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    my $to  = "$dir/starved.jpg";
    for my $case ([ 'in colour' => $twelve[1][1] ], [ 'with colour kept whole' => $twelve[1][1], colour => 'full' ], [ 'in grey' => $twelve[4][1] ]) {
        my ($what, $picture, @how) = @$case;
        for my $way ([ 'encode' => sub { encode($picture, format => 'jpeg', @how) } ], [ 'encode_file' => sub { encode_file($to, $picture, @how); slurp($to) } ]) {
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
            push @wrong, "$live held when it was done" if $live != 0;
            is_deeply(\@wrong, [], "$name of a picture $what, with memory that ran out at each of its $calls askings in turn: each time the words are the words for no memory, nothing is held and no file is left");
            cmp_ok($calls, '>=', 3, 'which asked for memory for its work, for its rows and for the bytes') if $name eq 'encode';
        }
    }
}

# ---- a file ----------------------------------------------------------------------

{
    my $dir  = File::Temp::tempdir(CLEANUP => 1);
    my $jpeg = encode($small, format => 'jpeg');

    for my $ending (qw(jpg jpeg JPG Jpeg)) {
        is(said(\&encode_file, "$dir/a.$ending", $small) . ' ' . (slurp("$dir/a.$ending") eq $jpeg ? 'the same' : 'other bytes'), 'gave the same',
            "encode_file writes a JPEG to a path that ends .$ending, in the bytes encode gives for one");
    }
    is_deeply(decode_file("$dir/a.jpg"), decode($jpeg), 'which decode_file draws as decode draws the bytes');
    encode_file("$dir/b.jpg", $small, quality => 30, colour => 'full', over => [ 9, 9, 9 ]);
    is(slurp("$dir/b.jpg"), encode($small, format => 'jpeg', quality => 30, colour => 'full', over => [ 9, 9, 9 ]), 'the settings are a file\'s as they are the bytes\'');
    encode_file("$dir/c.png", $small, format => 'jpeg');
    is(slurp("$dir/c.png"), $jpeg, 'and where the kind is named, a JPEG is written whatever the path ends as');
    is(said(\&encode_file, "$dir/d.jpg", $small, quality => 0), 'died: encode_file: quality is a whole number from 1 to 100', 'a quality out of its range is refused under the file\'s own name');
    is(said(\&encode_file, "$dir/d.jpg", $small, format => 'jpg'), "died: encode_file does not know the format 'jpg'", 'and jpg, which is an ending, is still no name of a kind');
    ok(!-e "$dir/d.jpg", 'neither of which made a file');
}

# ---- the bytes, as another program wrote them --------------------------------

{
    # The SHA-256 of what is written for five of the twelve, each at one
    # setting. They are kept in t/jpeg-pictures.pl, which says whose bytes
    # they were on the day. A machine that writes other bytes for the same
    # pixels is seen here, with nothing from outside.
    my %by_name = map { $_->[0] => $_->[1] } @twelve;
    my @other;
    for my $kept (@{ $made_for_both->{kept} }) {
        my ($name, $how, $digest) = @$kept;
        push @other, $name if Digest::SHA::sha256_hex(encode($by_name{$name}, format => 'jpeg', @$how)) ne $digest;
    }
    is(scalar @{ $made_for_both->{kept} }, 5, 'five of the twelve are kept by the digest of what they are written as');
    is_deeply(\@other, [], 'and each is written here in the very bytes it was written in on the day, which were another program\'s too');
}

done_testing;
