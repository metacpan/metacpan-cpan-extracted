#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Image::Pixels qw(decode_file encode encode_file);

# A WebP that this module writes, read by programs that are not this module.
#
#   dwebp      the reader of the library the format comes from, which must
#              give back every pixel that went in, the colour of a pixel
#              that is wholly clear among them
#   webpinfo   of the same library, which holds a file to the format and
#              must find nothing wrong with it
#   sips       Apple's reader, which must give the size of every one, and
#              the pixels of some
#   cwebp      the writer of that library, which packs the same pixels its
#              own way
#
# A picture can be written three ways: with a table of its colours, where
# it has 256 or fewer, with no pixel guessed from its neighbours, and with
# every one. encode gives one of them. All that a picture has are handed to
# the readers, since a reader must take any.
#
# How long cwebp's file is stands beside how long this module's is. Nothing
# is held to that: that library looks for far more in a picture than this
# writer does and is expected to be the shorter. The lengths are said so
# that they are known. With IMGPIX_SIZES set they are said for every file.

my %tool;
for my $name (qw(dwebp webpinfo cwebp sips)) {
    ($tool{$name}) = grep { defined && -x } $ENV{ uc $name }, map { File::Spec->catfile($_, $name) } File::Spec->path;
}
plan skip_all => 'dwebp is not here to read a WebP from outside' unless $tool{dwebp};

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

# What a program writes to its output, both kinds together.
sub from {
    my (@command) = @_;
    my $pid = open my $out, '-|';
    die "cannot run $command[0]: $!" unless defined $pid;
    if (!$pid) {
        open STDERR, '>&', \*STDOUT or die;
        exec { $command[0] } @command or die "cannot run $command[0]: $!";
    }
    binmode $out;
    local $/;
    my $got = <$out>;
    close $out;
    return $got // '';
}

# The pixels dwebp reads from a file, as four bytes a pixel.
sub by_dwebp {
    my ($path) = @_;
    my $to = "$path.pam";
    unlink $to;
    from($tool{dwebp}, '-quiet', '-pam', $path, '-o', $to);
    return undef unless -s $to;
    my $pam = slurp($to);
    unlink $to;
    my ($head) = $pam =~ /\A(P7\n.*?\nENDHDR\n)/s or return undef;
    return undef unless $head =~ /^DEPTH 4$/m && $head =~ /^MAXVAL 255$/m;
    return substr $pam, length $head;
}

my ($version) = from($tool{dwebp}, '-version') =~ /\A(\S+)/;
note('held to the programs of libwebp ' . ($version // 'of a version it does not say'));

my $state = 20261202;
sub draw { $state = ($state * 1664525 + 1013904223) % 4294967296; return int($state / 65536) % $_[0] }
sub made {
    my ($wide, $high, $pixel) = @_;
    return { width => $wide, height => $high, rgba => join '', map { my $y = $_; map { pack 'C4', $pixel->($_, $y) } 0 .. $wide - 1 } 0 .. $high - 1 };
}

# Every drawn picture of both lists, and pictures made here: each kind of
# table, no table, pixels clear to every degree, the longest sides, a
# picture made for each of the fourteen ways of guessing, and a picture
# large enough that the place a run was last seen is long gone.
my @pictures;
for my $kept ('t/data/pictures', 't/data/pixels') {
    open my $list, '<', "$kept/manifest.txt" or die "cannot read $kept/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^#/;
        my ($file, $kind, $verdict) = split ' ', $line;
        next unless defined $verdict && $verdict eq 'drawn';
        push @pictures, [ "$kept/$file", pixels_of(decode_file("$kept/$file")) || die "$kept/$file is not drawn" ];
    }
    close $list;
}
my $listed = @pictures;
my $by_way = do './t/webp-ways.pl' or die 'cannot load t/webp-ways.pl: ' . ($@ || $!);
my @row    = map { [ draw(256), draw(256), draw(256), 255 ] } 1 .. 300;
push @pictures,
    [ 'one colour, 200 by 150'            => made(200, 150, sub { (9, 99, 199, 255) }) ],
    [ 'two colours, 33 by 17'             => made(33, 17, sub { ($_[0] + $_[1]) & 1 ? (255, 0, 255, 255) : (0, 255, 0, 255) }) ],
    [ 'four colours, 33 by 17'            => made(33, 17, sub { (draw(2) * 255, draw(2) * 255, 9, 255) }) ],
    [ 'sixteen colours, 33 by 17'         => made(33, 17, sub { (draw(16) * 16, 3, 200, 255) }) ],
    [ 'seventeen colours, 33 by 17'       => made(33, 17, sub { (draw(17) * 15, 3, 200, 255) }) ],
    [ '256 colours, 64 by 64'             => made(64, 64, sub { my $c = draw(256); ($c, 255 - $c, ($c * 7) & 255, $c & 1 ? 255 : $c) }) ],
    [ '257 colours, 64 by 64'             => made(64, 64, sub { my $c = draw(257); ($c & 255, $c >> 8, ($c * 7) & 255, 255) }) ],
    [ 'noise that is clear to a degree'   => made(100, 75, sub { (draw(256), draw(256), draw(256), draw(256)) }) ],
    [ 'solid noise'                       => made(100, 75, sub { (draw(256), draw(256), draw(256), 255) }) ],
    [ 'wholly clear, each its own colour' => made(40, 40, sub { (draw(256), draw(256), draw(256), 0) }) ],
    [ 'a slope of colour'                 => made(200, 150, sub { (($_[0] * 3) & 255, ($_[1] * 5) & 255, ($_[0] + $_[1]) & 255, 255) }) ],
    [ 'a slope that is clear to a degree' => made(120, 90, sub { ($_[0] * 2, $_[1] * 2, $_[0] + $_[1], ($_[0] * 2 + $_[1]) & 255) }) ],
    [ 'near grey'                         => made(100, 75, sub { my $g = draw(250); ($g + draw(3), $g, $g + draw(4), 255) }) ],
    [ '100 rows that are all the same'    => made(300, 100, sub { @{ $row[ $_[0] ] } }) ],
    [ '16,383 across'                     => made(16383, 1, sub { ($_[0] & 255, $_[0] >> 8, 7, 255) }) ],
    [ '16,383 down'                       => made(1, 16383, sub { ($_[1] & 255, $_[1] >> 8, 7, $_[1] % 3 ? 255 : 200) }) ],
    [ '16,384 across'                     => made(16384, 1, sub { ($_[0] & 255, $_[0] >> 8, 7, 255) }) ],
    [ '16,384 down'                       => made(1, 16384, sub { ($_[1] & 255, $_[1] >> 8, 7, $_[1] % 3 ? 255 : 200) }) ],
    [ 'one pixel'                         => made(1, 1, sub { (1, 2, 3, 4) }) ],
    [ 'a row again, far further back than a run is kept' => made(1024, 1100, sub { $_[1] == 0 || $_[1] == 1099 ? @{ $row[ $_[0] % 300 ] } : (($_[0] * 7 + $_[1]) & 255, ($_[1] * 3) & 255, ($_[0] ^ $_[1]) & 255, 255) }) ],
    @$by_way;

# Each picture as encode writes it, and written in each other way it has:
# every file there is of it.
my @HOW = ('a table of colours', 'no pixel guessed', 'every pixel guessed');
my $dir = File::Temp::tempdir(CLEANUP => 1);
my (@files, %chosen);
for my $i (0 .. $#pictures) {
    my ($name, $picture) = @{ $pictures[$i] };
    my $webp = encode($picture, format => 'webp');
    my @ways = map { Image::Pixels::_webp_one($picture, $_) } 0 .. 2;
    my ($kept) = grep { defined $ways[$_] && $ways[$_] eq $webp } 0 .. 2;
    die "$name is written by encode in none of the three ways" unless defined $kept;
    $chosen{ $HOW[$kept] }++;
    push @files, { name => $name, picture => $picture, how => "as encode writes it, with $HOW[$kept]", is_chosen => 1, listed => $i < $listed,
                   path => spill(File::Spec->catfile($dir, sprintf 'written-%03d.webp', $i), $webp) };
    for my $other (grep { defined $ways[$_] && $_ != $kept } 0 .. 2) {
        push @files, { name => $name, picture => $picture, how => "with $HOW[$other], which encode did not keep",
                       path => spill(File::Spec->catfile($dir, sprintf 'other-%03d-%d.webp', $i, $other), $ways[$other]) };
    }
}
cmp_ok($listed, '>=', 380, "$listed pictures of the two lists and " . (@pictures - $listed) . ' made here are written as WebPs to be read from outside, ' . scalar(@files) . ' files in all');
note(join ', ', map { "$chosen{$_} with $_" } sort keys %chosen);
cmp_ok(scalar(grep { !$_->{is_chosen} } @files), '>=', 500, 'every way encode did not keep is written for each picture as well, and is read');

# ---- the library the format comes from -----------------------------------------

{
    my (@other, @unsound);
    for my $file (@files) {
        my $back = by_dwebp($file->{path});
        push @other, "$file->{name}, $file->{how}" unless defined $back && $back eq $file->{picture}{rgba};
        next unless $tool{webpinfo};
        my $said = from($tool{webpinfo}, $file->{path});
        push @unsound, "$file->{name}, $file->{how}: " . join ' ', grep { /rror|arning/ } split /\n/, $said
            unless $said =~ /^No error detected\.$/m && $said !~ /warning/i;
    }
    is_deeply(\@other, [], 'dwebp reads back from each the pixels that were handed in, every byte of every one');
  SKIP: {
        skip 'webpinfo is not here', 1 unless $tool{webpinfo};
        is_deeply(\@unsound, [], 'and webpinfo finds nothing wrong with any of them');
    }
}

# ---- Apple's reader ------------------------------------------------------------

SKIP: {
    skip 'sips is not here', 5 unless $tool{sips};
    # sips opens no WebP with a side of 16,384, which is the longest the
    # format has. Those are left out here and looked at by themselves below.
    my @asked = grep { $_->{picture}{width} <= 16383 && $_->{picture}{height} <= 16383 } @files;
    my (%sides, @wrong);
    while (my @some = splice @asked, 0, 100) {
        my ($said) = from($tool{sips}, '-g', 'pixelWidth', '-g', 'pixelHeight', map { $_->{path} } @some);
        my $at;
        for my $line (split /\n/, $said) {
            if    ($line =~ m{([^/]+\.webp)\s*\z})          { $at = $1 }
            elsif ($line =~ /pixel(Width|Height): (\d+)/) { $sides{ $at // '' }{$1} = $2 }
        }
        for my $file (@some) {
            my $got = $sides{ (File::Spec->splitpath($file->{path}))[2] } || {};
            push @wrong, "$file->{name}, $file->{how}: " . ($got->{Width} // 'none') . ' by ' . ($got->{Height} // 'none')
                unless ($got->{Width} // 0) == $file->{picture}{width} && ($got->{Height} // 0) == $file->{picture}{height};
        }
    }
    cmp_ok(scalar(keys %sides), '>=', 900, 'sips is asked for the size of ' . scalar(keys %sides) . ' of the files, all that have no side over 16,383');
    is_deeply(\@wrong, [], 'and reads the size of every one');

    # Some of them turned into a PNG by sips and read here. A pixel that is
    # solid must come back as it was, and every pixel as solid as it was.
    # What colour sips leaves a pixel that is not solid is its own affair,
    # and is said and not held.
    my (@differ, $turned, $clear, $kept_clear);
    for my $file (grep { my $n = $_->{name}; $n =~ /colours, |noise|slope|clear|near grey|the way numbered (?:0|5|11|13)\z/ } @files) {
        my $png = File::Spec->catfile($dir, 'by-sips.png');
        unlink $png;
        from($tool{sips}, '-s', 'format', 'png', $file->{path}, '--out', $png);
        my $back = -s $png ? decode_file($png) : undef;
        $turned++;
        if (!$back || length $back->{rgba} != length $file->{picture}{rgba}) {
            push @differ, "$file->{name}, $file->{how}: sips made no picture of it";
            next;
        }
        my @was = unpack '(a4)*', $file->{picture}{rgba};
        my @is  = unpack '(a4)*', $back->{rgba};
        my $off = 0;
        for my $i (0 .. $#was) {
            if (substr($was[$i], 3, 1) eq "\xFF") { $off++ if $is[$i] ne $was[$i]; next }
            $clear++;
            $off++ if substr($is[$i], 3, 1) ne substr($was[$i], 3, 1);
            $kept_clear++ if $is[$i] eq $was[$i];
        }
        push @differ, "$file->{name}, $file->{how}: $off pixels" if $off;
    }
    is_deeply(\@differ, [], "$turned of them turned into PNGs by sips are, in every solid pixel, the pixels that were handed in, and every pixel is as solid as it was");
    note("of $clear pixels that were not solid, sips kept the colour of $kept_clear as it was") if $clear;

    my %reads;
    for my $file (grep { $_->{is_chosen} && $_->{name} =~ /\A16,38[34] (?:across|down)\z/ } @files) {
        my ($answer) = from($tool{sips}, '-g', 'pixelWidth', '-g', 'pixelHeight', $file->{path});
        my ($side) = $file->{name} =~ /\A(\S+)/;
        $reads{$side} .= $answer =~ /pixelWidth: (\d+).*pixelHeight: (\d+)/s ? " $1 by $2" : ' not opened';
    }
    is($reads{'16,383'}, ' 16383 by 1 1 by 16383', 'a row and a column of 16,383 pixels are each read by sips');
    is($reads{'16,384'}, ' not opened not opened', 'and one of 16,384, the longest side the format has, is a file sips does not open: its limit is a pixel under the format\'s')
        or diag('sips opens it now. The line in the documentation that warns of readers with a shorter limit could be looked at again.');
}

# ---- how long, beside the library's own writer ------------------------------------

SKIP: {
    skip 'cwebp is not here to pack the same pixels', 3 unless $tool{cwebp};
    my (%ours, %theirs, %as_png, @missing, @refused);
    for my $file (grep { $_->{is_chosen} } @files) {
        my ($name, $picture) = @{$file}{qw(name picture)};
        my $png = File::Spec->catfile($dir, 'same.png');
        encode_file($png, $picture);
        my $ref = File::Spec->catfile($dir, 'theirs.webp');
        unlink $ref;
        from($tool{cwebp}, '-quiet', '-lossless', '-exact', $png, '-o', $ref);
        $ours{$name}   = -s $file->{path};
        $as_png{$name} = -s $png;
        $theirs{$name} = -s $ref;
        my $longest = $picture->{width} > 16383 || $picture->{height} > 16383;
        push @refused, $name if $longest && !$theirs{$name};
        push @missing, $name if !$longest && !$theirs{$name};
        # What cwebp wrote is the same pixels, read by this module.
        push @missing, "$name: cwebp's file is other pixels here" if $theirs{$name} && (decode_file($ref) || { rgba => '' })->{rgba} ne $picture->{rgba};
    }
    is_deeply(\@missing, [], 'cwebp packs every one of them that has no side over 16,383, from the same pixels, and this module reads its file as those pixels');
    is(join(', ', @refused), '16,384 across, 16,384 down', 'a side of 16,384 is one cwebp will not write, though dwebp and webpinfo take the file written here: the library writes a pixel less than the format holds')
        or diag('cwebp writes it now. The line in the documentation that warns of readers with a shorter limit could be looked at again.');

    my ($sum_ours, $sum_theirs, $sum_png, $sum_pixels, $shorter, $longer, $as_long) = (0) x 7;
    for my $file (grep { $_->{is_chosen} } @files) {
        my ($name, $picture) = @{$file}{qw(name picture)};
        if ($file->{listed}) {
            $sum_ours   += $ours{$name};
            $sum_theirs += $theirs{$name} // 0;
            $sum_png    += $as_png{$name};
            $sum_pixels += length $picture->{rgba};
            $ours{$name} < $as_png{$name} ? $shorter++ : $ours{$name} > $as_png{$name} ? $longer++ : $as_long++;
            note(sprintf '%-50s %8d bytes here, %8d by cwebp, %8d as a PNG', $name, $ours{$name}, $theirs{$name} // 0, $as_png{$name}) if $ENV{IMGPIX_SIZES};
            next;
        }
        note(sprintf '%-50s %9d bytes of pixels: %8d here, %8d by cwebp, %8d as this module\'s PNG', $name, length $picture->{rgba}, $ours{$name}, $theirs{$name} // 0, $as_png{$name});
    }
    note(sprintf 'the %d pictures of the two lists, %d bytes of pixels: %d bytes here, %d by cwebp -lossless, %d as this module\'s PNGs', $listed, $sum_pixels, $sum_ours, $sum_theirs, $sum_png);
    note("as a WebP $shorter of them are shorter than as this module's PNG, $longer are longer and $as_long are as long");
    cmp_ok($sum_ours, '<', $sum_png, 'together the pictures of the two lists are fewer bytes as WebPs than as this module\'s PNGs');
}

done_testing;
