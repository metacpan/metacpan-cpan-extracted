#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels;

# One small picture of each of the five kinds, and a WebP of each of its two
# kinds, read with decode. The pixels they are held to are in
# t/data/smoke/manifest.txt, where a tool from outside this dist put them:
# tools/smoke-pictures.pl says how. This is a smoke test and no more: that
# each decoder is reached, and draws a small plain picture as another program
# draws it.

my $dir = 't/data/smoke';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

my (@pictures, %kinds);
open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
while (my $line = <$list>) {
    next if $line =~ /^#/;
    chomp $line;
    my ($name, $kind, $wide, $high, $hex) = split / /, $line;
    push @pictures, { name => $name, kind => $kind, wide => $wide, high => $high,
                      rgba => pack('H*', $hex), bytes => slurp("$dir/$name") };
    $kinds{$kind}++;
}
close $list;

is(scalar @pictures, 6, 'there are six small pictures');
is(join(' ', sort keys %kinds), 'bmp gif jpeg png webp', 'of the five kinds');

my $too_many = qr/\Amore pixels than were allowed, or no memory for them at /;

# What decode says: a hash, undef for what is no picture, or the words it
# croaks with.
sub answered {
    my @given = @_;
    my $got;
    return $@ unless eval { $got = Image::Pixels::decode(@given); 1 };
    return $got;
}

for my $picture (@pictures) {
    my ($name, $bytes) = @$picture{qw(name bytes)};
    my $count = $picture->{wide} * $picture->{high};

    my $got = answered($bytes);
    is(ref $got, 'HASH', "$name is read, and the answer is a hash") or next;
    is(join(' ', sort keys %$got), 'format height meta rgba width', "$name: of its kind, its two sides and its pixels");
    is($got->{format}, $picture->{kind}, "$name is a $picture->{kind}");
    is("$got->{width} by $got->{height}", "$picture->{wide} by $picture->{high}", "$name is as wide and as high as it is");
    is(length $got->{rgba}, $count * 4, "$name has four bytes a pixel");
    is(unpack('H*', $got->{rgba}), unpack('H*', $picture->{rgba}), "$name has the pixels a tool from outside reads");
    ok(!utf8::is_utf8($got->{rgba}), 'which are bytes');

    is(ref answered($bytes, most => $count), 'HASH', "$name is read when exactly its pixels are allowed");
    like(answered($bytes, most => $count - 1), $too_many, 'and is too many when one fewer is');

    for my $kept (0, 1, int(length($bytes) / 2)) {
        is(answered(substr $bytes, 0, $kept), undef,
            "$name cut to $kept of its " . length($bytes) . ' bytes is not a picture');
    }

    is_deeply(Image::Pixels::decode_file("$dir/$name"), $got, "$name is the same picture read from its file");
    is_deeply([ Image::Pixels::decode($bytes) ], [$got], 'and in a list it is one thing');
}

for my $begins ('', 'not a picture', "\x89PNG\r\n\x1a\n", "\xFF\xD8\xFF", 'GIF89a', 'GIF87a', 'BM', "RIFF\0\0\0\0WEBP") {
    is(answered($begins), undef,
        'how a picture begins is not a picture: ' . (length $begins ? unpack('H*', $begins) : 'nothing at all'));
    is_deeply([ Image::Pixels::decode($begins) ], [undef], 'and in a list it is one undef');
}

# The allocator's doors, through a reading that asks for memory. Every
# allocation of every decoder is made to fail in turn elsewhere. Here it is
# only that the doors count, fail and are put back.
for my $picture (@pictures) {
    my ($name, $bytes) = @$picture{qw(name bytes)};

    Image::Pixels::_allocator_hook(-1);
    my $got = answered($bytes);
    my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
    Image::Pixels::_allocator_restore();
    is(unpack('H*', ref $got ? $got->{rgba} : ''), unpack('H*', $picture->{rgba}), "$name has the same pixels through an allocator that counts");
    cmp_ok($calls, '>=', 1, "$name asks for memory");
    is($live, 0, 'and gives back all that it was given, the pixels among it: what the caller holds is a copy');

    Image::Pixels::_allocator_hook(0);
    my $none = answered($bytes);
    $live = Image::Pixels::_allocator_live();
    Image::Pixels::_allocator_restore();
    like($none, $too_many, "$name is not read when no memory can be had");
    is($live, 0, 'and then nothing is left held');
    is(ref answered($bytes), 'HASH', 'and the next reading works');
}

done_testing;
