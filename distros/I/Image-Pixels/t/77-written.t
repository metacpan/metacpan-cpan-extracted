#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Digest::SHA ();
use Image::Pixels qw(decode_file encode);

# The bytes this module writes, held to a list of what they are.
#
# The same pixels and the same settings give the same bytes on every
# machine and under every compiler, for one version of the module. The
# list, t/data/written/manifest.txt, is that made into a test: for forty
# pictures of the two lists and four larger ones that t/written-pictures.pl
# makes, the SHA-256 of what encode gives in each of the five kinds. A
# machine either writes those bytes or fails here.
#
# The list was written by the code it now holds, in another build of it.
# So it shows that the bytes have not changed and that this machine writes
# what that one wrote. It does not show the bytes are right: the tests of
# each writer and the readers from outside in xt/ do that.
#
# Another version may pack a picture into other bytes, which read back as
# the same pixels. The list is then written again, by
# tools/writer-oracle.pl --written t/data/written, and says which version
# wrote it.

my $list  = 't/data/written/manifest.txt';
my @KINDS = qw(png bmp jpeg gif webp);

my $made = do './t/written-pictures.pl' or die 'cannot load t/written-pictures.pl: ' . ($@ || $!);

open my $in, '<', $list or die "cannot read $list: $!";
my ($by, %picture, %seen, %wrong, %names, @other_pixels, @odd);
while (my $line = <$in>) {
    $by = $1 if $line =~ /^# Written by \S+ with Image::Pixels (\S+)\. /;
    next if $line =~ /^#/ || $line !~ /\S/;
    my ($name, $kind, $bytes, $digest, @more) = split ' ', $line;
    if (@more || !defined $digest || $bytes !~ /\A\d+\z/ || $digest !~ /\A[0-9a-f]{64}\z/) {
        push @odd, $line;
        next;
    }
    my $picture = $picture{$name} //= $name =~ m{\Amade/(.+)\z} ? $made->{$1} : decode_file("t/data/$name");
    if (!$picture) {
        push @odd, "$name is no picture that is here";
        next;
    }
    # What a made picture is, before what it is written as: a perl that
    # made other pixels is not a writer that wrote other bytes.
    if ($kind eq 'pixels') {
        push @other_pixels, $name unless length $picture->{rgba} == $bytes && Digest::SHA::sha256_hex($picture->{rgba}) eq $digest;
        next;
    }
    $names{$name} = 1;
    $seen{$kind}++;
    my $file = encode($picture, format => $kind);
    push @{ $wrong{$kind} }, "$name: " . length($file) . " bytes where the list has $bytes"
        unless length $file == $bytes && Digest::SHA::sha256_hex($file) eq $digest;
}
close $in;

is_deeply(\@odd, [], 'every line of the list is a picture that is here, a kind, a length and a digest');
ok(defined $by, 'the list says which version wrote it: ' . ($by // 'it does not'));
is(scalar(grep { m{\Amade/} } keys %names), 4, 'four of its pictures are made here, each larger than any of the two lists')
    and is_deeply(\@other_pixels, [], 'and each is, pixel for pixel, the picture the list was written from');
is(scalar(grep { !m{\Amade/} } keys %names), 40, 'forty are pictures of the two lists');
# What a file says beside its pixels is written again with them, in bytes
# that the list has no line for. So the forty are pictures that say nothing.
is_deeply([ grep { %{ $picture{$_}{meta} || {} } } sort keys %names ], [], 'and none of them says anything beside its pixels, so what is written is what its pixels alone are written as');
for my $kind (@KINDS) {
    is_deeply($wrong{$kind} || [], [], 'each of ' . ($seen{$kind} // 0) . " is written as a $kind in the very bytes the list has")
        or diag("The list was written by version $by, and this is $Image::Pixels::VERSION. Where this one is meant to pack a picture otherwise,\n",
                "the list is written again with: perl -Mblib tools/writer-oracle.pl --written t/data/written\n");
}
is(join(' ', map { $seen{$_} // 0 } @KINDS), '44 44 44 44 44', 'and every picture is there in each of the five kinds');

done_testing;
