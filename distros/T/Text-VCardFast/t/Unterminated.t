use strict;
use warnings;

use Test::More;
use File::Temp qw(tempfile);
use Text::VCardFast qw(vcard2hash);

# The C parser stops at a NUL, so it must never be handed a string with
# none after it.  A string mapped from a file (File::Map) has none: when
# the file fills its last page exactly, the byte after it is unmapped,
# and reading it kills the process.  16384 bytes fills whole pages of
# 4 KB or 16 KB.

eval { require File::Map; 1 } or plan skip_all => 'File::Map not installed';

my $size = 16384;
my $head = "BEGIN:VCARD\nNOTE:";
my $tail = "\nEND:VCARD";
my $card = $head . ('x' x ($size - length($head) - length($tail))) . $tail;
is(length $card, $size, 'card fills the pages');

my ($fh, $file) = tempfile(UNLINK => 1);
binmode $fh;
print $fh $card;
close $fh;

File::Map::map_file(my $map, $file, '<');
my $hash = eval { vcard2hash($map) };
is($@, '', 'parses');
is(length $hash->{objects}[0]{properties}{note}[0]{value}, $size - length($head) - length($tail), 'whole value read');

# and a value running to the end of the map, without END: no reading
# past it to find one
my $open = "BEGIN:VCARD\nNOTE:" . ('y' x ($size - 17));
($fh, $file) = tempfile(UNLINK => 1);
binmode $fh;
print $fh $open;
close $fh;
File::Map::map_file(my $map2, $file, '<');
ok(!eval { vcard2hash($map2); 1 }, 'unclosed card: error, not a crash');
like($@, qr/not completed/, 'unclosed card: says so');

done_testing;
