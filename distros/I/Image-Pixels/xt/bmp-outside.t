#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Image::Pixels qw(decode_file encode encode_file);

# A BMP that this module writes, read by programs that are no part of it.
# That decode draws what encode wrote is one program agreeing with itself.
# Here every drawn picture of t/data/pictures is written as a BMP and handed
# to ImageMagick, which must give back the pixels that went in, and to sips,
# which is Apple's reader and must give its size. sips also turns some of
# them into a PNG, which is read here.
#
# sips is the reader that decided what the header of 108 bytes says of its
# colours. It opens one that says 0 there, which is the one value the format
# gives a header of that length, and it opens no other. The last check here
# is of that, so that the day it changes is seen.

my %tool;
for my $name (qw(magick sips)) {
    ($tool{$name}) = grep { defined && -x } $ENV{ uc $name }, map { File::Spec->catfile($_, $name) } File::Spec->path;
}
plan skip_all => 'neither magick nor sips is here to read a BMP from outside' unless grep { defined } values %tool;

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

my $kept = 't/data/pictures';
my $dir  = File::Temp::tempdir(CLEANUP => 1);
my (@written, %forms);
{
    open my $list, '<', "$kept/manifest.txt" or die "cannot read $kept/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^#/;
        my ($file, $kind, $verdict) = split ' ', $line;
        next unless defined $verdict && $verdict eq 'drawn';
        my $picture = decode_file("$kept/$file") or die "$kept/$file is not drawn";
        my $path = File::Spec->catfile($dir, sprintf 'written-%03d.bmp', scalar @written);
        encode_file($path, $picture);
        my $bits = unpack 'v', substr slurp($path), 28, 2;
        $forms{$bits}++;
        push @written, { from => $file, path => $path, picture => $picture, bits => $bits };
    }
    close $list;
}
cmp_ok(scalar @written, '>=', 200, scalar(@written) . ' pictures were written as BMPs to be read from outside');
ok($forms{24} && $forms{32}, "$forms{24} of them at 24 bits a pixel and $forms{32} at 32 with masks");

SKIP: {
    skip 'magick is not here', 1 unless $tool{magick};
    my ($version) = (from($tool{magick}, '-version'))[0] =~ /\AVersion: (ImageMagick \S+)/;
    my @wrong;
    for my $one (@written) {
        my ($rgba, $failed) = from($tool{magick}, "$one->{path}\[0]", '-depth', 8, 'RGBA:-');
        push @wrong, "$one->{from} at $one->{bits} bits: " . ($failed || 'other pixels') if $failed || $rgba ne $one->{picture}{rgba};
    }
    is_deeply(\@wrong, [], ($version // 'ImageMagick') . ' reads back from each the pixels that were handed in, every byte of every one');
}

SKIP: {
    skip 'sips is not here', 3 unless $tool{sips};
    # One run for all of them. It names each file and then gives its sides.
    my ($said) = from($tool{sips}, '-g', 'pixelWidth', '-g', 'pixelHeight', map { $_->{path} } @written);
    my %sides;
    # It may name a file by another path to the same place, so each is
    # known by the last part of its name.
    while ($said =~ m{^\S[^\n]*?([^/\n]+\.bmp)\n\s+pixelWidth: (\S+)\n\s+pixelHeight: (\S+)$}mg) {
        $sides{$1} = "$2 by $3";
    }
    my $last = sub { return (File::Spec->splitpath($_[0]{path}))[2] };
    my @wrong = map { "$_->{from} at $_->{bits} bits: " . ($sides{ $last->($_) } // q{nothing said}) }
        grep { ($sides{ $last->($_) } // q{}) ne "$_->{picture}{width} by $_->{picture}{height}" } @written;
    is_deeply(\@wrong, [], 'sips reads the size of every one');

    # Some of each form turned into a PNG by sips and read here. The colour
    # of every solid pixel and how solid every pixel is must be as they were
    # handed in. What it makes of the colour of a pixel that is not solid is
    # counted and not held, since a reader may keep such a colour as it
    # likes.
    my (%taken, @differ, $turned);
    my ($kept_clear, $clear) = (0, 0);
    for my $one (@written) {
        next if $taken{ $one->{bits} }++ >= 12;
        my $png = "$one->{path}.png";
        from($tool{sips}, '-s', 'format', 'png', $one->{path}, '--out', $png);
        my $back = -s $png ? decode_file($png) : undef;
        unless ($back && $back->{width} == $one->{picture}{width} && $back->{height} == $one->{picture}{height}) {
            push @differ, "$one->{from} at $one->{bits} bits: sips made no picture of it";
            next;
        }
        $turned++;
        my @ours   = unpack '(a4)*', $one->{picture}{rgba};
        my @theirs = unpack '(a4)*', $back->{rgba};
        my $off = grep { substr($ours[$_], 3, 1) ne substr($theirs[$_], 3, 1) || (substr($ours[$_], 3, 1) eq "\xFF" && $ours[$_] ne $theirs[$_]) } 0 .. $#ours;
        push @differ, "$one->{from} at $one->{bits} bits: $off pixels come back otherwise" if $off;
        for my $i (grep { substr($ours[$_], 3, 1) ne "\xFF" } 0 .. $#ours) {
            $clear++;
            $kept_clear++ if $ours[$i] eq $theirs[$i];
        }
    }
    is_deeply(\@differ, [], "and of $turned that it turned into a PNG, every solid pixel has its colour and every pixel is as solid as it was");
    note("of $clear pixels that were not solid, sips kept the colour of $kept_clear as it was");

    # The header of 108 bytes with the four letters of sRGB where it says
    # what its colours are. A longer header may say that. This one may not,
    # and sips will not open it.
    my ($masked) = grep { $_->{bits} == 32 } @written;
    my $bmp = encode($masked->{picture}, format => 'bmp');
    substr($bmp, 70, 4) = pack 'V', 0x73524742;
    my $named = File::Spec->catfile($dir, 'named.bmp');
    open my $to, '>:raw', $named or die "cannot write $named: $!";
    print {$to} $bmp;
    close $to or die "cannot write $named: $!";
    my ($answer) = from($tool{sips}, '-g', 'pixelWidth', $named);
    unlike($answer, qr/pixelWidth: \d/, 'and the same file with a name for its colours in the header of 108 bytes is one sips does not open, which is why none is written')
        or diag('sips opens it now. What the header says of its colours could be looked at again: see B4 of the contract.');
}

done_testing;
