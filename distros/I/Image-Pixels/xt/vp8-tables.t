#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

# include/imgpix/vp8tables.h is written by tools/vp8-tables.pl from the text
# of RFC 6386, which is not kept in this dist. Given that text, the header is
# written again here and held to the one that ships. tools/ is kept beside
# the source and is not in the tarball.

my $script = 'tools/vp8-tables.pl';
my $kept   = 'include/imgpix/vp8tables.h';
my $rfc    = $ENV{RFC6386} // '';

plan skip_all => "$script is not here" unless -f $script;
plan skip_all => 'RFC6386 does not name the text of the RFC, as the RFC editor serves it in rfc6386.txt'
    unless length $rfc && -f $rfc;

open my $from, '-|', $^X, $script, $rfc or die "cannot run $script: $!";
binmode $from;
my $written = do { local $/; <$from> } // '';
close $from;
is($?, 0, "$script runs");

open my $in, '<:raw', $kept or die "cannot read $kept: $!";
my $shipped = do { local $/; <$in> } // '';
close $in;

cmp_ok(length $shipped, '>', 10_000, "$kept is the size of a header full of tables");
ok($written eq $shipped, "and the tool writes it as it ships, byte for byte")
    or diag sprintf 'the tool wrote %d bytes and the header is %d', length $written, length $shipped;

done_testing;
