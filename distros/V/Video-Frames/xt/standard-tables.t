#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

# The tables typed into the encoder are held to the text of the standard,
# and the decoder's tables are what that holding writes. The standard is
# not shipped: this runs where H264_TEXT names ITU-T H.264 (08/2021) as
# text, a page after another.

my $text = $ENV{H264_TEXT};
plan skip_all => 'H264_TEXT does not name the text of the standard' unless $text && -f $text;
plan skip_all => 'run from the dist\'s own directory, with its tools' unless -f 'tools/standard-tables.pl';

my $made = `"$^X" tools/standard-tables.pl "$text" 2>&1 1>/dev/null`;
my $header = `"$^X" tools/standard-tables.pl "$text" 2>/dev/null`;
is($?, 0, 'every row typed is the standard\'s') or diag($made);
like($made, qr/^(\d+) rows and numbers are the standard's$/m, 'and the tool says how many');
open my $in, '<', 'include/vidfrm/decode_tables.h' or die "cannot read the decoder's tables: $!";
my $kept = do { local $/; <$in> };
is($header, $kept, 'the decoder\'s tables in the tree are the ones the text of the standard gives');

done_testing;
