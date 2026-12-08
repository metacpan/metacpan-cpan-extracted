#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Digest::SHA ();
use File::Spec ();
use File::Temp ();
use Image::Pixels qw(decode decode_file encode);

# A JPEG that this module writes, held to the common JPEG library's own two
# programs. A JPEG does not keep its pixels, so nothing this module reads
# back from one says the writer is right. Two things from outside do.
#
# The reference: djpeg reads every written file to exactly the pixels that
# decode reads from it, so the file is one that both readers take alike.
#
# The aim: cjpeg, handed the same pixels at the same settings, writes the
# very bytes this module writes. Where that holds, every step of the writer
# has been laid beside the library's: the laying of a pixel on a colour is
# done here before cjpeg sees it, and all the rest is cjpeg's.
#
# The aim is libjpeg-turbo's bytes, as its version 3.2.0 wrote them. Another
# library, or another version, may write others for the same picture, and
# where the cjpeg that is here does not say it is libjpeg-turbo the aim is
# not tried.

my @homes = grep { -d } map { "$_/jpeg-turbo/bin" } '/opt/homebrew/opt', '/usr/local/opt';
my %tool;
for my $name (qw(cjpeg djpeg)) {
    ($tool{$name}) = grep { defined && -x } $ENV{ uc $name }, map { File::Spec->catfile($_, $name) } File::Spec->path, @homes;
    plan skip_all => "$name is not here to hold a JPEG to" unless $tool{$name};
}

# A picture with what its file said beside its pixels set aside. That is
# written again with the pixels, and t/78-meta-write.t holds it. What is
# held here is what the pixels alone are written as.
sub pixels_of { my ($picture) = @_; delete $picture->{meta} if $picture; return $picture }

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

sub spill {
    my ($path, $bytes) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!";
    return $path;
}

# What a program writes to its output.
sub from {
    my (@command) = @_;
    open my $out, '-|', @command or die "cannot run $command[0]: $!";
    binmode $out;
    local $/;
    my $got = <$out>;
    close $out;
    return $got // '';
}

my ($version) = `"$tool{cjpeg}" -version 2>&1` =~ /(libjpeg-turbo version \S+)/;
my $dir = File::Temp::tempdir(CLEANUP => 1);

# J4, worked here: a pixel that is not solid, laid on a colour.
sub laid { my ($value, $solid, $beneath) = @_; return int(($value * $solid + $beneath * (255 - $solid) + 127) / 255) }

# The pixels of a picture as the common library's programs take them: three
# bytes a pixel, or one where every pixel is grey, each laid on the colour
# first. With them, whether the picture is grey.
sub handed {
    my ($picture, @over) = @_;
    @over = (255, 255, 255) unless @over;
    my @pixels = map {
        my ($r, $g, $b, $solid) = unpack 'C4', $_;
        $solid == 255 ? [ $r, $g, $b ] : [ laid($r, $solid, $over[0]), laid($g, $solid, $over[1]), laid($b, $solid, $over[2]) ];
    } unpack '(a4)*', $picture->{rgba};
    my $grey = !grep { $_->[0] != $_->[1] || $_->[1] != $_->[2] } @pixels;
    my $head = ($grey ? 'P5' : 'P6') . "\n$picture->{width} $picture->{height}\n255\n";
    return ($head . join('', map { $grey ? chr $_->[0] : pack 'C3', @$_ } @pixels), $grey);
}

# What cjpeg writes for a picture at this module's settings: the whole
# number transform, divisors of 8 bits, and colour whole where that is asked.
sub by_cjpeg {
    my ($picture, %how) = @_;
    my ($pnm, $grey) = handed($picture, @{ $how{over} || [] });
    my $path = spill(File::Spec->catfile($dir, $grey ? 'in.pgm' : 'in.ppm'), $pnm);
    my @whole = !$grey && ($how{colour} // 'half') eq 'full' ? ('-sample', '1x1') : ();
    return from($tool{cjpeg}, '-quality', $how{quality} // 85, '-dct', 'int', '-baseline', @whole, $path);
}

# The pixels djpeg reads from a file, as four bytes a pixel: with the whole
# number transform, and with colour that was halved doubled by repeating it.
sub by_djpeg {
    my ($jpeg) = @_;
    my $pnm = from($tool{djpeg}, '-dct', 'int', '-nosmooth', '-pnm', spill(File::Spec->catfile($dir, 'out.jpg'), $jpeg));
    my ($kind, $wide, $high, $most) = $pnm =~ /\A(P[56])\s+(\d+)\s+(\d+)\s+(\d+)\s/ or return undef;
    my $data = substr $pnm, $+[0];
    return undef unless $most == 255 && length $data == $wide * $high * ($kind eq 'P6' ? 3 : 1);
    return join '', map { ($kind eq 'P6' ? $_ : $_ x 3) . "\xFF" } unpack($kind eq 'P6' ? '(a3)*' : '(a1)*', $data);
}

# Where two files first part: the mark that holds the first byte that
# differs, and where in it.
sub parted {
    my ($ours, $theirs) = @_;
    my $at = 0;
    $at++ while $at < length $ours && $at < length $theirs && substr($ours, $at, 1) eq substr($theirs, $at, 1);
    my %name = (0xE0 => 'the block that names the kind', 0xDB => 'the divisors', 0xC0 => 'the frame', 0xC4 => 'a table of codes', 0xDA => 'the scan');
    my ($here, $mark) = (2, $at < 2 ? 'the start' : 'the scan');
    while ($at >= 2 && $here + 4 <= length $ours) {
        my ($ff, $which, $len) = unpack 'C C n', substr $ours, $here, 4;
        last unless $ff == 0xFF;
        my $end = $which == 0xDA ? length $ours : $here + 2 + $len;
        if ($at < $end) {
            $mark = $name{$which} // sprintf 'mark %02X', $which;
            last;
        }
        $here = $end;
    }
    return sprintf 'ours is %d bytes and theirs %d, and they part at byte %d, in %s', length $ours, length $theirs, $at, $mark;
}

my $made = do './t/jpeg-pictures.pl' or die 'cannot load t/jpeg-pictures.pl: ' . ($@ || $!);
my @twelve = @{ $made->{pictures} };

# Every drawn picture of the list, with where it came from.
my @listed;
{
    my $kept = 't/data/pictures';
    open my $list, '<', "$kept/manifest.txt" or die "cannot read $kept/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^#/;
        my ($file, $kind, $verdict) = split ' ', $line;
        next unless defined $verdict && $verdict eq 'drawn';
        push @listed, [ $file, pixels_of(decode_file("$kept/$file")) || die "$kept/$file is not drawn" ];
    }
    close $list;
}
cmp_ok(scalar @listed, '>=', 200, scalar(@listed) . ' pictures of the list, and twelve that are made, are written as JPEGs to be held to the library\'s programs');

# ---- the reference: both readers take a written file alike -------------------

{
    my (@wrong, $read);
    for my $one (@listed, @twelve) {
        my ($name, $picture) = @$one;
        for my $how ([], [ quality => 40, colour => 'full' ]) {
            my $jpeg  = encode($picture, format => 'jpeg', @$how);
            my $ours  = decode($jpeg);
            my $other = by_djpeg($jpeg);
            $read++;
            push @wrong, "$name @$how" unless $ours && defined $other && $ours->{rgba} eq $other;
        }
    }
    is_deeply(\@wrong, [], "djpeg reads each of $read written files to exactly the pixels decode reads from it");
}

# ---- the aim: the bytes are cjpeg's -------------------------------------------

SKIP: {
    skip 'the cjpeg that is here does not say it is libjpeg-turbo, whose bytes are the aim', 5 unless $version;
    note("held to $version");

    # Every picture of the list, as it is written when nothing is asked, and
    # with colour whole at another quality.
    my (@differ, $same);
    for my $one (@listed) {
        my ($name, $picture) = @$one;
        for my $how ([], [ quality => 60, colour => 'full' ]) {
            my ($ours, $theirs) = (encode($picture, format => 'jpeg', @$how), by_cjpeg($picture, @$how));
            if ($ours eq $theirs) { $same++ }
            else { push @differ, "$name @$how: " . parted($ours, $theirs) }
        }
    }
    is_deeply(\@differ, [], "$same files written from the pictures of the list are byte for byte what cjpeg writes for the same pixels");

    # The twelve, at six qualities, with colour halved and whole.
    (@differ, $same) = ();
    for my $one (@twelve) {
        my ($name, $picture) = @$one;
        for my $quality (1, 25, 50, 75, 85, 100) {
            for my $colour (qw(half full)) {
                my @how = (quality => $quality, colour => $colour);
                my ($ours, $theirs) = (encode($picture, format => 'jpeg', @how), by_cjpeg($picture, @how));
                if ($ours eq $theirs) { $same++ }
                else { push @differ, "$name @how: " . parted($ours, $theirs) }
            }
        }
    }
    is_deeply(\@differ, [], "$same files written from the twelve made pictures, at six qualities and with colour halved and whole, are cjpeg's bytes");

    # The edges: sides that end inside a block, and inside a unit of four.
    (@differ, $same) = ();
    my @sides = (1, 7, 8, 9, 15, 16, 17, 33);
    for my $wide (@sides) {
        for my $high (@sides) {
            my $picture = { width => $wide, height => $high,
                            rgba => join '', map { my $y = $_; map { pack 'C4', (40 + $_ * 5 + $y * 31) & 255, (60 + $y * 5 + $_ * 17) & 255, (100 + ($_ + $y) * 2) & 255, 255 } 0 .. $wide - 1 } 0 .. $high - 1 };
            for my $colour (qw(half full)) {
                my @how = (colour => $colour);
                my ($ours, $theirs) = (encode($picture, format => 'jpeg', @how), by_cjpeg($picture, @how));
                if ($ours eq $theirs) { $same++ }
                else { push @differ, "$wide by $high @how: " . parted($ours, $theirs) }
            }
        }
    }
    is_deeply(\@differ, [], "$same files with sides of 1, 7, 8, 9, 15, 16, 17 and 33, each way round, are cjpeg's bytes: the edges are filled as the library fills them");

    # Pixels that are not solid, laid here on the colour before cjpeg sees
    # them, and by this module as it writes.
    (@differ, $same) = ();
    my ($clear) = map { $_->[1] } grep { $_->[0] eq 'clear to a degree' } @twelve;
    for my $over ([], [ 0, 0, 0 ], [ 10, 200, 90 ], [ 128, 128, 128 ]) {
        my @how = (quality => 90, @$over ? (over => $over) : ());
        my ($ours, $theirs) = (encode($clear, format => 'jpeg', @how), by_cjpeg($clear, @how));
        if ($ours eq $theirs) { $same++ }
        else { push @differ, "over @$over: " . parted($ours, $theirs) }
    }
    is_deeply(\@differ, [], "$same files of a picture that is clear to a degree, laid on white, on black, on a colour and on a grey, are cjpeg's bytes for the pixels laid here by the rule");

    # The five that t/74-jpeg-write.t keeps by their digests: what cjpeg
    # writes for each has that digest.
    my %by_name = map { $_->[0] => $_->[1] } @twelve;
    my @other = map { $_->[0] } grep { Digest::SHA::sha256_hex(by_cjpeg($by_name{ $_->[0] }, @{ $_->[1] })) ne $_->[2] } @{ $made->{kept} };
    is_deeply(\@other, [], 'and the five digests that are kept for every machine are the digests of what cjpeg writes');
}

done_testing;
