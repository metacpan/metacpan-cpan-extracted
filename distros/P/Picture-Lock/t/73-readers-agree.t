#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Picture::Lock;

# Clicks are counted on the size this module reads of a picture, and it
# reads that for itself. What draws the picture is Image::Pixels, which has
# a reader of sizes of its own that began as a copy of this one. Should the
# two ever part, a picture would be drawn at one size and clicked on at
# another, and nothing would say so. This holds them together over every
# file of t/data/images, which was made to be hard to measure.

plan skip_all => 'Image::Pixels is not here to be held to' unless eval { require Image::Pixels; 1 };

my $dir = 't/data/images';
opendir my $handle, $dir or die "cannot read $dir: $!";
my @names = sort grep { -f "$dir/$_" && $_ ne 'manifest.txt' } readdir $handle;
closedir $handle;
cmp_ok(scalar @names, '>=', 250, 'there are ' . scalar(@names) . ' files to read');

my (%tally, @apart);
for my $name (@names) {
    open my $in, '<:raw', "$dir/$name" or die "cannot read $dir/$name: $!";
    my $bytes = do { local $/; <$in> } // '';
    close $in;
    my %mine  = Picture::Lock::picture(image_bytes => $bytes);
    my $other = Image::Pixels::info($bytes);
    if (!$other) {
        $tally{'no size by either'}++;
        push @apart, "$name has no size there and is $mine{width} by $mine{height} here" if $mine{width} || $mine{height};
        next;
    }
    $tally{'a size by both'}++;
    my $here  = join ' ', @mine{qw(format width height orientation)};
    my $there = join ' ', @$other{qw(format width height turned)};
    push @apart, "$name is $here here and $there there" if $here ne $there;
}
is(join('; ', @apart), '', 'each has the kind, the width, the height and the turn here that it has there, or no size in either');
cmp_ok($tally{'a size by both'} // 0, '>', 100, join(', ', map { "$tally{$_} with $_" } sort keys %tally));

done_testing;
