use strict;
use warnings;
use Test::More;
use Digest::SHA;
my %sha = (
    'xcb.h' => '70218365dcfd8b2e9202b145e9bafbaba042872eae046888680bf58c38cf30e6',
    'xcbext.h' => 'b101d53f1bed75e659e7469f0b7a3eb213bf1cf228f821580c7020b8e70be647',
    'xproto.h' => '6f45223c52dc24621e7b307b26d39e4d7c884dc08900be619361e076fcac40ec',
);
for my $file (sort keys %sha) {
    open my $fh, '<:raw', "vendor/xcb/$file" or die $!;
    is(Digest::SHA->new(256)->addfile($fh)->hexdigest, $sha{$file}, "$file matches recorded upstream output");
}
for my $file (qw(vendor/README.md vendor/COPYING.libxcb vendor/COPYING.xcb-proto vendor/COPYING.xproto)) {
    ok(-s $file, "$file included");
}
done_testing;
