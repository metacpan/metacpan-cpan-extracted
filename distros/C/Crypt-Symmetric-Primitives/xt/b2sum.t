#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Crypt::Symmetric::Primitives;

my ($tool) = grep { -x } map { "$_/b2sum" } split /:/, $ENV{PATH} // '';
plan skip_all => 'b2sum is not on the path' unless $tool;

my $dir = File::Temp::tempdir(CLEANUP => 1);
my @bad;
for my $round (1 .. 200) {
    my $length = int rand 5000;
    my $bytes  = (8, 20, 32, 48, 64)[int rand 5];
    my $data   = Crypt::Symmetric::Primitives::random_bytes($length);
    my $file   = "$dir/in";
    open my $out, '>:raw', $file or die "cannot write $file: $!";
    print {$out} $data;
    close $out;
    my ($theirs) = `"$tool" -l @{[ 8 * $bytes ]} "$file"` =~ /\A([0-9a-f]+)/;
    my $ours = unpack 'H*', Crypt::Symmetric::Primitives::blake2b($data, $bytes);
    push @bad, "round $round: $length bytes in, $bytes out" if !defined $theirs || $theirs ne $ours;
}
is_deeply(\@bad, [], '200 random inputs agree with b2sum');

done_testing;
