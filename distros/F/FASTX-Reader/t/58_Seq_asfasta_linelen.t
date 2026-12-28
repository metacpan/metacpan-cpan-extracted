use strict;
use warnings;
use Test::More;
use FASTX::Seq;

# J: asfasta() must respect the line_len stored in the object

# 12-char sequence, stored line_len=4 → header + 3 seq lines = 4 total
my $seq = FASTX::Seq->new(-seq => 'ACGTACGTACGT', -id => 'test', -line_len => 4);
my @lines = split /\n/, $seq->asfasta();
is(scalar @lines, 4, "asfasta() uses stored line_len=4: got " . scalar(@lines) . " lines");

# explicit arg overrides stored line_len (6 → 2 seq lines)
my @lines6 = split /\n/, $seq->asfasta(6);
is(scalar @lines6, 3, "asfasta(6) overrides stored line_len: got " . scalar(@lines6) . " lines");

# default line_len=0 → sequence on a single line → 2 lines total
my $seq0 = FASTX::Seq->new(-seq => 'ACGTACGTACGT', -id => 'test');
my @lines0 = split /\n/, $seq0->asfasta();
is(scalar @lines0, 2, "asfasta() with default line_len=0: single-line seq: got " . scalar(@lines0) . " lines");

done_testing();
