#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels;

# Bytes that may be anything. Every picture of t/data/pictures is read cut
# short at 32 places and with a byte changed at 32 more, and then with one
# to four bytes of it given any value, ten times over. Then how a picture of
# each kind begins is read with nothing behind it that was ever a picture.
# Whatever is given, the answer is pixels, or undef for what is no picture,
# or the words for too many pixels: never anything else, and never no answer.
# And whatever is given, info answers too, and where both answer they say the
# same kind and the same size.
#
# What is random is drawn from a seed, by sums that give the same numbers on
# every perl. The seed is printed, and IMGPIX_SEED in the environment gives
# another. `make ctest` does the same at every place of every picture, with
# no perl, when it is asked to.

eval { alarm 900 };

my $dir  = 't/data/pictures';
my $most = 1 << 18;

my $state = ($ENV{IMGPIX_SEED} // 20261129) % 4294967296;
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

my $too_many = qr/\Amore pixels than were allowed, or no memory for them at /;
my %kind     = map { $_ => 1 } qw(png jpeg gif bmp webp);

my (%answers, %told, @other, @apart);
sub read_as_anything {
    my ($what, $bytes) = @_;
    my ($got, $about);
    my $lived = eval { $got = Image::Pixels::decode($bytes, most => $most); 1 };
    my $why   = $@;
    if ($lived && ref $got eq 'HASH' && join(' ', sort keys %$got) eq 'format height meta rgba width'
        && $kind{ $got->{format} } && $got->{width} > 0 && $got->{height} > 0
        && $got->{width} * $got->{height} <= $most && length($got->{rgba}) == $got->{width} * $got->{height} * 4
        && ref $got->{meta} eq 'HASH' && !grep { !/\A(?:exif|icc|xmp|text)\z/ } keys %{ $got->{meta} }) {
        $answers{pixels}++;
    } elsif ($lived && !defined $got) {
        $answers{'no picture'}++;
    } elsif (!$lived && $why =~ $too_many) {
        $answers{'too many'}++;
    } else {
        push @other, "$what: " . ($lived ? (defined $got ? "gave $got" : 'gave undef') : "died: $why");
    }

    # info reads the same bytes, and either tells of a picture or does not.
    if (!eval { $about = Image::Pixels::info($bytes); 1 }) {
        push @other, "$what: info died: $@";
    } elsif (!defined $about) {
        $told{nothing}++;
        $told{'nothing of what was drawn'}++ if ref $got;
    } elsif (ref $about eq 'HASH' && join(' ', sort keys %$about) eq 'format height turned width' && $kind{ $about->{format} }
        && $about->{width} >= 1 && $about->{width} <= 16777216 && $about->{height} >= 1 && $about->{height} <= 16777216
        && $about->{turned} =~ /\A[0-8]\z/) {
        $told{'a size'}++;
        push @apart, "$what: info says $about->{format} $about->{width} by $about->{height}, decode drew $got->{format} $got->{width} by $got->{height}"
            if ref $got && "@{$about}{qw(format width height)}" ne "@{$got}{qw(format width height)}";
    } else {
        push @other, "$what: info gave " . (ref $about eq 'HASH' ? join(' ', map { "$_=$about->{$_}" } sort keys %$about) : $about);
    }
    return;
}

my @names;
open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
while (my $line = <$list>) {
    next if $line =~ /^#/;
    push @names, (split ' ', $line)[0];
}
close $list;
cmp_ok(scalar @names, '>=', 200, 'there are two hundred pictures and more to spoil');

my $nth = 0;
for my $name (@names) {
    my $bytes = slurp("$dir/$name");
    my $n     = length $bytes;
    my $step  = int(($n + 31) / 32) || 1;
    my $from  = ++$nth % $step;

    read_as_anything("$name cut to nothing", '');
    for (my $at = 1 + $from; $at <= $n; $at += $step) {
        read_as_anything("$name cut to $at", substr $bytes, 0, $at);
    }
    for (my $at = $from; $at < $n; $at += $step) {
        my $changed = $bytes;
        substr($changed, $at, 1) = chr(ord(substr $bytes, $at, 1) ^ (0xFF, 0x01, 0x80)[ $nth % 3 ]);
        read_as_anything("$name with byte $at changed", $changed);
    }
    for my $time (1 .. 10) {
        my $changed = $bytes;
        my @where;
        for (1 .. 1 + number() % 4) {
            push @where, number() % $n;
            substr($changed, $where[-1], 1) = chr(number() & 255);
        }
        read_as_anything("$name with bytes @where given other values", $changed);
    }
}

my @begins = ("\x89PNG\r\n\x1a\n", "\xFF\xD8\xFF", 'GIF89a', 'GIF87a', 'BM',
              "RIFF\x40\0\0\0WEBPVP8 ", "RIFF\x40\0\0\0WEBPVP8L", "RIFF\x40\0\0\0WEBPVP8X");
for my $begin (@begins) {
    for my $time (1 .. 100) {
        my $tail = join '', map { chr(number() & 255) } 1 .. number() % 300;
        read_as_anything('what begins ' . unpack('H*', $begin) . " and goes on for " . length($tail), $begin . $tail);
    }
}

my $total = 0;
$total += $_ for values %answers;
is_deeply(\@other, [], "each of $total readings of what may be anything gave pixels, undef or the words for too many pixels");
cmp_ok($total, '>', 10_000, 'and there were more than ten thousand of them');
cmp_ok($answers{$_} // 0, '>', 100, "more than a hundred were answered with $_: $answers{$_}") for 'pixels', 'no picture';

is(($told{'a size'} // 0) + ($told{nothing} // 0), $total, 'info answered every one of them as well, with a size or with undef');
cmp_ok($told{$_} // 0, '>', 100, "more than a hundred were told of with $_: $told{$_}") for 'a size', 'nothing';
is_deeply(\@apart, [], 'wherever info told of a size and decode drew, it was the same kind and the same size');
note('decode drew ' . ($told{'nothing of what was drawn'} // 0) . ' that info told nothing of');

Image::Pixels::_allocator_hook(-1);
Image::Pixels::_allocator_restore();
is(Image::Pixels::_allocator_live(), 0, 'and afterwards the door still stands');
is(ref Image::Pixels::decode(slurp("$dir/$names[0]")), 'HASH', 'and a whole picture is still read');

done_testing;
