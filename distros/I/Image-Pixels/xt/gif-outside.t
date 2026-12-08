#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Image::Pixels qw(decode decode_file encode);

# A GIF that this module writes, read by programs that are no part of it.
# That decode draws what encode wrote is one program agreeing with itself.
# Here every drawn picture of t/data/pictures is written as a GIF, and so
# are pictures made to try the packing: strings as long as there can be, a
# list of codes that fills many times, and rows that end at each place
# among the codes, the place where the list first fills among them. Each
# file is handed to four readers:
#
#   magick     ImageMagick, which must give back the pixels decode draws
#   giftext    of giflib, which gives the entry of every pixel as it reads
#              them: put through the file's own table they must be those
#              pixels too
#   gifbuild   of giflib, which writes a file down as words and makes a file
#              of such words again, with giflib's own writer: that file
#              must be this module's, byte for byte, but for one byte
#   gif2webp   of libwebp, which reads with giflib and writes a WebP that
#              keeps every pixel: decode must draw the same from both
#   sips       Apple's reader, which must give the size of every one, and
#              turns some into PNGs that are read here
#
# A writer that clears its list of codes a code too early or too late is
# read rightly by some readers and as noise by others, which is why there
# are four.

my @homes = grep { -d } map { ("$_/giflib/bin", "$_/webp/bin") } '/opt/homebrew/opt', '/usr/local/opt';
my %tool;
for my $name (qw(magick giftext gifbuild gif2webp sips)) {
    ($tool{$name}) = grep { defined && -x } $ENV{ uc $name }, map { File::Spec->catfile($_, $name) } File::Spec->path, @homes;
}
plan skip_all => 'none of magick, giftext, gif2webp and sips is here to read a GIF from outside' unless grep { defined } values %tool;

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

# What a program writes to its output, and whether it ended well.
sub from {
    my (@command) = @_;
    open my $out, '-|', @command or return (undef, "cannot run $command[0]: $!");
    binmode $out;
    local $/;
    my $got = <$out>;
    close $out;
    return ($got // '', $? == 0 ? '' : "$command[0] ended with $?");
}

# Numbers that are the same on every perl.
my $state = 20261129;
sub any {
    my ($under) = @_;
    $state = ($state * 1664525 + 1013904223) % 4294967296;
    return int($state / 65536) % $under;
}

sub picture {
    my ($wide, $high, $pixel) = @_;
    return { width => $wide, height => $high, rgba => join '', map { pack 'C4', $pixel->($_) } 0 .. $wide * $high - 1 };
}

sub colour {
    my ($k) = @_;
    return ($k & 255, 255 - ($k & 255), ($k * 13) & 255);
}

# The parts of a file this module wrote, found where it puts them: the
# table, whether a clear colour is named, and the bytes of the picture with
# the lengths of their blocks taken out.
sub parts {
    my ($gif) = @_;
    my $bits  = (ord(substr $gif, 10, 1) & 7) + 1;
    my @table = unpack '(a3)*', substr $gif, 13, 3 << $bits;
    my $at    = 13 + (3 << $bits);
    my $clear = substr($gif, $at, 2) eq "\x21\xF9" ? 1 : 0;
    $at += 8 * $clear + 10;
    my $least = ord substr $gif, $at++, 1;
    my $data  = '';
    while ((my $len = ord substr $gif, $at++, 1) > 0) {
        $data .= substr $gif, $at, $len;
        $at += $len;
    }
    return (\@table, $clear, $least, $data);
}

# How often the code that clears is met among the codes of a picture, read
# as any reader reads them.
sub clears {
    my ($gif, $pixels) = @_;
    my (undef, undef, $least, $data) = parts($gif);
    my $clear = 1 << $least;
    my ($size, $next, $met, $have, $held, $count, $from, $before) = ($least + 1, $clear + 2, 0, 0, 0, 0, 0);
    my @long;
    while ($have < $pixels) {
        while ($count < $size) {
            $held |= ord(substr $data, $from++, 1) << $count;
            $count += 8;
        }
        my $code = $held & ((1 << $size) - 1);
        $held >>= $size;
        $count -= $size;
        if ($code == $clear) {
            $met++;
            ($size, $next, $before) = ($least + 1, $clear + 2, undef);
            next;
        }
        my $length = $code < $clear ? 1 : $code < $next ? $long[$code] : $before + 1;
        if (defined $before) {
            $long[ $next++ ] = $before + 1;
            $size++ if $next == 1 << $size && $size < 12;
        }
        $have += $length;
        $before = $length;
    }
    return $met;
}

# ---- the files ------------------------------------------------------------------

my $kept = 't/data/pictures';
my $dir  = File::Temp::tempdir(CLEANUP => 1);
my @written;
my $write = sub {
    my ($what, $picture) = @_;
    my $path = File::Spec->catfile($dir, sprintf 'written-%03d.gif', scalar @written);
    my $gif  = encode($picture, format => 'gif');
    open my $to, '>:raw', $path or die "cannot write $path: $!";
    print {$to} $gif;
    close $to or die "cannot write $path: $!";
    my $drawn = decode($gif) or die "$what is not drawn by decode";
    push @written, { what => $what, path => $path, gif => $gif, drawn => $drawn };
    return $written[-1];
};

my ($cut, $with_clear) = (0, 0);
{
    open my $list, '<', "$kept/manifest.txt" or die "cannot read $kept/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^#/;
        my ($file, $kind, $verdict) = split ' ', $line;
        next unless defined $verdict && $verdict eq 'drawn';
        my $picture = pixels_of(decode_file("$kept/$file")) or die "$kept/$file is not drawn";
        my $one = $write->($file, $picture);
        my %colours = map { $_ => 1 } grep { ord(substr $_, 3, 1) >= 128 } unpack '(a4)*', $picture->{rgba};
        $cut++ if keys %colours > 256;
        $with_clear++ if (parts($one->{gif}))[1];
    }
    close $list;
}
my $from_list = @written;
cmp_ok($from_list, '>=', 200, "$from_list pictures were written as GIFs to be read from outside");
ok($cut >= 50 && $with_clear >= 20, "$cut of them with their colours cut to a table, and $with_clear with a clear colour named");

$write->('one colour, 100,000 pixels', picture(400, 250, sub { (10, 200, 30, 255) }));
my $noise = $write->('256 colours in no order, 100,000 pixels', picture(400, 250, sub { (colour(any(256)), 255) }));
my $pair  = $write->('two colours in no order, 100,000 pixels', picture(400, 250, sub { (colour(any(2)), 255) }));
$write->('two colours in turn, 100,000 pixels', picture(400, 250, sub { (colour($_[0] % 2), 255) }));
$write->('every colour its own, with clear pixels among them', picture(200, 150, sub { (any(256), any(256), any(256), any(8) ? 255 : 0) }));
$write->('no pixel solid', picture(9, 7, sub { (1, 2, 3, 0) }));
$write->('one solid pixel', picture(1, 1, sub { (1, 2, 3, 255) }));
$write->('one clear pixel', picture(1, 1, sub { (1, 2, 3, 0) }));
cmp_ok(clears($noise->{gif}, 100_000), '>=', 15, 'one of them fills its list of codes ' . (clears($noise->{gif}, 100_000) - 1) . ' times');
cmp_ok(clears($pair->{gif}, 100_000), '>=', 2, 'and one whose codes run from 3 bits to 12 fills it too');

# Rows that end at every place among their first codes, and rows either
# side of the length at which the list of codes first fills, which is found
# by halving.
my @fills;
for my $colours (2, 4, 256) {
    $state = 500 + $colours;
    my @row = map { any($colours) } 1 .. 65535;
    @row[ 0 .. $colours - 1 ] = 0 .. $colours - 1;
    my $row = sub { my ($pixels) = @_; return picture($pixels, 1, sub { (colour($row[ $_[0] ]), 255) }) };
    $write->("a row of $_ pixels of $colours colours", $row->($_)) for $colours == 256 ? (255 .. 258, 600, 601) : 1 .. 40;
    my ($short, $long) = (1, 65535);
    die "a row of $colours colours never fills its list" if clears(encode($row->($long), format => 'gif'), $long) < 2;
    while ($long - $short > 1) {
        my $middle = $short + int(($long - $short) / 2);
        if (clears(encode($row->($middle), format => 'gif'), $middle) >= 2) { $long = $middle } else { $short = $middle }
    }
    push @fills, "$long of $colours colours";
    $write->("a row of $_ pixels of $colours colours, which is where the list fills or beside it", $row->($_)) for $long - 2 .. $long + 2;
}
my $made = @written - $from_list;
note("and $made more were made to try the packing: the list of codes first fills on the last pixel of a row of " . join(', ', @fills));

# ---- the readers ------------------------------------------------------------------

# Whether two readings of one picture are alike where it counts: every pixel
# as solid as it was drawn, and every solid pixel its colour. What a reader
# makes of the colour of a clear pixel is its own.
sub differs {
    my ($ours, $theirs) = @_;
    return 'another number of pixels' if length $ours != length $theirs;
    my @ours   = unpack '(a4)*', $ours;
    my @theirs = unpack '(a4)*', $theirs;
    my $off = grep { substr($ours[$_], 3, 1) ne substr($theirs[$_], 3, 1) || (substr($ours[$_], 3, 1) eq "\xFF" && $ours[$_] ne $theirs[$_]) } 0 .. $#ours;
    return $off ? "$off pixels come back otherwise" : '';
}

SKIP: {
    skip 'magick is not here', 1 unless $tool{magick};
    my ($version) = (from($tool{magick}, '-version'))[0] =~ /\AVersion: (ImageMagick \S+)/;
    my @wrong;
    for my $one (@written) {
        my ($rgba, $failed) = from($tool{magick}, "$one->{path}\[0]", '-depth', 8, 'RGBA:-');
        $failed ||= differs($one->{drawn}{rgba}, $rgba);
        push @wrong, "$one->{what}: $failed" if $failed;
    }
    is_deeply(\@wrong, [], ($version // 'ImageMagick') . ' reads from each the pixels that decode draws: every pixel as solid, and every solid pixel its colour');
}

SKIP: {
    skip 'giftext is not here', 2 unless $tool{giftext};
    # It says which it is on the way to saying how it is used, and nowhere else.
    my ($version) = qx{"$tool{giftext}" -h 2>&1} =~ /(Version [\d.]+)/;
    my (@wrong, @told);
    for my $one (@written) {
        my ($entries, $failed) = from($tool{giftext}, '-r', $one->{path});
        my ($table, $clear) = parts($one->{gif});
        my $rgba = $failed ? '' : join '', map { $clear && !$_ ? "\0\0\0\0" : $table->[$_] . "\xFF" } unpack 'C*', $entries;
        push @wrong, "$one->{what}: " . ($failed || 'other pixels') if $failed || $rgba ne $one->{drawn}{rgba};
        my ($text) = from($tool{giftext}, $one->{path});
        my $want = "$one->{drawn}{width} by $one->{drawn}{height}, clear " . ($clear ? 'yes' : 'no');
        my $got  = join '', ($text =~ /Screen Size - Width = (\d+), Height = (\d+)/ ? "$1 by $2" : 'no size'), ', clear ', ($text =~ /Transparency on: yes/ ? 'yes' : 'no');
        push @told, "$one->{what}: $got" if $got ne $want || $text !~ /GIF file terminated normally/ || $text !~ /Image is Non Interlaced/;
    }
    is_deeply(\@wrong, [], 'giftext of giflib ' . ($version // '') . ' reads the entry of every pixel of each, and through the file\'s own table they are the pixels decode draws, every byte');
    is_deeply(\@told, [], 'and it says of each its size, whether a clear colour is named, that its rows are in order and that it ends as a GIF does');
}

SKIP: {
    skip 'gifbuild is not here', 2 unless $tool{gifbuild};
    # giflib's own writer, handed the table and the entries that giflib's
    # reader took from each file. It packs them as this module does, to the
    # byte: the same codes at the same lengths, the code that clears in the
    # same places, the same blocks. The one byte that differs is the fifth,
    # where a file says which year's GIF it is. giflib says 87 of a file in
    # which nothing is from 89, which is one with no clear colour named.
    # This module says 89 of every file it writes.
    my (@wrong, %says);
    for my $one (@written) {
        my $words = "$one->{path}.txt";
        system qq{"$tool{gifbuild}" -d "$one->{path}" > "$words" 2>/dev/null};
        my ($theirs, $failed) = $? == 0 ? from($tool{gifbuild}, $words) : ('', 'gifbuild could not write it down');
        unlink $words;
        if ($failed || length $theirs < 6) {
            push @wrong, "$one->{what}: " . ($failed || 'gifbuild made no file of it');
            next;
        }
        my $clear = (parts($one->{gif}))[1];
        $says{ substr($theirs, 0, 6) . ($clear ? ' with a clear colour' : ' with none') }++;
        substr($theirs, 4, 1) = '9';
        push @wrong, "$one->{what}: giflib packs it into other bytes" if $theirs ne $one->{gif};
    }
    is_deeply(\@wrong, [], 'gifbuild of giflib makes of each, with its own writer, the file this module wrote: every byte but the one that says which year\'s GIF it is');
    is(join(', ', map { "$_: $says{$_}" } sort keys %says), 'GIF87a with none: ' . ($says{'GIF87a with none'} // 0) . ', GIF89a with a clear colour: ' . ($says{'GIF89a with a clear colour'} // 0),
        'where giflib says 87 of each of the ' . ($says{'GIF87a with none'} // 0) . ' files with no clear colour and 89 of each of the '
            . ($says{'GIF89a with a clear colour'} // 0) . ' with one, and this module says 89 of them all');
}

SKIP: {
    skip 'gif2webp is not here', 2 unless $tool{gif2webp};
    # A WebP has no side over 16,383, so a GIF with a longer one is not for
    # this reader. What it makes of the colour of a clear pixel is its own:
    # it keeps how solid every pixel is and the colour of every solid one.
    my (@wrong, $long);
    for my $one (@written) {
        if ($one->{drawn}{width} > 16383 || $one->{drawn}{height} > 16383) {
            $long++;
            next;
        }
        my $webp = "$one->{path}.webp";
        system $tool{gif2webp}, '-quiet', $one->{path}, '-o', $webp;
        my $back   = $? == 0 && -s $webp ? eval { decode_file($webp) } : undef;
        my $failed = !$back ? 'no picture was made of it' : differs($one->{drawn}{rgba}, $back->{rgba});
        push @wrong, "$one->{what}: $failed" if $failed;
        unlink $webp;
    }
    is_deeply(\@wrong, [], 'gif2webp of libwebp turns each into a WebP in which every pixel is as solid as decode draws it and every solid pixel has its colour');
    cmp_ok($long // 0, '>=', 5, "but for $long with a side longer than a WebP has, which it is not asked for");
}

SKIP: {
    skip 'sips is not here', 5 unless $tool{sips};
    # sips opens no GIF with a side of 32,768 or more. The format keeps a
    # side in 16 bits and has no sign for it, so 65,535 is the longest one
    # it can say, and the other readers here read such a file. That limit
    # is this reader's own. The files it is asked for are the ones under
    # it, and the limit is held at the foot of this block, so that the day
    # it moves is seen.
    my @all = @written;
    @written = grep { $_->{drawn}{width} <= 32767 && $_->{drawn}{height} <= 32767 } @all;
    cmp_ok(@all - @written, '>=', 5, (@all - @written) . ' of the files have a side over 32,767, which sips is not asked for');
    # One run for all of them. It names each file and then gives its sides.
    my ($said) = from($tool{sips}, '-g', 'pixelWidth', '-g', 'pixelHeight', map { $_->{path} } @written);
    my %sides;
    # It may name a file by another path to the same place, so each is
    # known by the last part of its name.
    while ($said =~ m{^\S[^\n]*?([^/\n]+\.gif)\n\s+pixelWidth: (\S+)\n\s+pixelHeight: (\S+)$}mg) {
        $sides{$1} = "$2 by $3";
    }
    my $last = sub { return (File::Spec->splitpath($_[0]{path}))[2] };
    my @wrong = map { "$_->{what}: " . ($sides{ $last->($_) } // q{nothing said}) }
        grep { ($sides{ $last->($_) } // q{}) ne "$_->{drawn}{width} by $_->{drawn}{height}" } @written;
    is_deeply(\@wrong, [], 'sips reads the size of every one');

    # Some of them turned into a PNG by sips and read here: the first few
    # with a clear colour and the first few without, and all that were made.
    my (%taken, @differ, $turned);
    for my $n (0 .. $#written) {
        my $one = $written[$n];
        next if $n < $from_list && $taken{ (parts($one->{gif}))[1] }++ >= 12;
        next if $n >= $from_list && $one->{what} =~ /\Aa row of (?:[2-9]|[1-3]\d) pixels/;
        my $png = "$one->{path}.png";
        from($tool{sips}, '-s', 'format', 'png', $one->{path}, '--out', $png);
        my $back = -s $png ? eval { decode_file($png) } : undef;
        my $failed = !$back ? 'sips made no picture of it' : differs($one->{drawn}{rgba}, $back->{rgba});
        push @differ, "$one->{what}: $failed" if $failed;
        $turned++;
        unlink $png;
    }
    is_deeply(\@differ, [], "and of $turned that it turned into a PNG, every pixel is as solid as decode draws it and every solid pixel has its colour");

    # Where its limit is: a row and a column of 32,767 are read, and one of
    # 32,768 is not opened, though it is a GIF as sound as the other.
    my %reads;
    for my $side (32767, 32768) {
        for my $shape ([ $side, 1 ], [ 1, $side ]) {
            my $path = File::Spec->catfile($dir, 'limit.gif');
            open my $to, '>:raw', $path or die "cannot write $path: $!";
            print {$to} encode({ width => $shape->[0], height => $shape->[1], rgba => pack('C4', 9, 8, 7, 255) x $side }, format => 'gif');
            close $to or die "cannot write $path: $!";
            my ($answer) = from($tool{sips}, '-g', 'pixelWidth', '-g', 'pixelHeight', $path);
            $reads{$side} .= $answer =~ /pixelWidth: (\d+)\n\s+pixelHeight: (\d+)/ ? " $1 by $2" : ' not opened';
        }
    }
    is($reads{32767}, ' 32767 by 1 1 by 32767', 'a row and a column of 32,767 pixels are each read by sips');
    is($reads{32768}, ' not opened not opened', 'and one of 32,768 is a file sips does not open, which is its own limit and not the format\'s')
        or diag('sips opens it now. The line in the documentation that warns of readers with a shorter limit could be looked at again.');
    @written = @all;
}

done_testing;
