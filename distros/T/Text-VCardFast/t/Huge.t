use strict;
use warnings;

use Test::More;
use Text::VCardFast qw(vcard2hash);

# Input past 2 GB: positions in it don't fit an int, and a name that long
# can't be a hash key.  Each case needs several GB of memory, so these
# only run when asked for.
plan skip_all => 'set TEST_HUGE=1 to run (needs about 5 GB of memory)'
  unless $ENV{TEST_HUGE};

my $big = 2**31;

# $before, $big times $char, $after: built in place, as a 2 GB temporary
# would be kept by the op that made it
sub huge {
  my ($before, $char, $after) = @_;
  my $s = $before;
  my $chunk = $char x 2**20;
  $s .= $chunk for 1 .. $big / 2**20;
  $s .= $after;
  return \$s;
}

# an error past 2 GB, in an item that starts past 2 GB (blank lines cost
# the parser nothing)
{
  my $card = huge("BEGIN:VCARD\n", "\n", "noname");
  ok(!eval { vcard2hash($$card); 1 }, 'error past 2 GB: refused');
  my $line = $big + 2;
  like($@, qr/End of data while parsing entry name at line $line char 6: /, '... at the right place');
  like($@, qr/ ---> noname <---/, '... quoting the item');
  cmp_ok(length $@, '<', 400, '... in a short message');
}

# an error past 2 GB, in an item that starts at the top
{
  my $card = huge("BEGIN:VCARD\n", "\n", "END:VTHING\n");
  ok(!eval { vcard2hash($$card); 1 }, 'mismatched END past 2 GB: refused');
  my $line = $big + 3;
  like($@, qr/Closed a different card name than opened at line $line char 0: /, '... at the right place');
  like($@, qr/\(started at line 3 char 0\)/, '... and where it started');
  cmp_ok(length $@, '<', 400, '... in a short message');
}

# names past 2 GB
for my $case (['property name', '', ':v'], ['group', '', '.fn:v'], ['parameter name', 'fn;', '=v:v']) {
  my ($what, $before, $after) = @$case;
  my $card = huge("BEGIN:VCARD\n$before", "x", "$after\nEND:VCARD\n");
  ok(!eval { vcard2hash($$card); 1 }, "$what past 2 GB: refused");
  like($@, qr/Name too long/, '... as too long');
  cmp_ok(length $@, '<', 400, '... in a short message');
}

done_testing;
