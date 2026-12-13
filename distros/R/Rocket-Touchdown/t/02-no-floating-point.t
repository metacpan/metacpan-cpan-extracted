#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

# The engine has no floating point in it, and nothing else that differs from
# one machine to the next. A wide integer is where there is one, and what is there
# instead is held to the same bits by xt/engine.t.

my @header = glob('include/rt/*.h');
plan skip_all => 'run from the distribution' unless @header;
cmp_ok(scalar @header, '>=', 6, 'the headers are there');

for my $file (@header) {
    open my $fh, '<', $file or die "cannot read $file: $!";
    my $text = do { local $/; <$fh> };
    $text =~ s{/\*.*?\*/}{}gs;                              # what is said about it
    $text =~ s{^#ifdef RT_CHECKED.*?^#endif}{}gms;          # what proves it fits
    $text =~ s{^#ifdef RT_WIDE.*?^#else}{}gms;              # the same, sooner
    my @found = $text =~ m/\b(float|double|long double|__int128|NV|time|clock|rand|getenv|math\.h|malloc|pthread\w*)\b/g;
    is_deeply(\@found, [], "$file has none of it");
}

done_testing;
