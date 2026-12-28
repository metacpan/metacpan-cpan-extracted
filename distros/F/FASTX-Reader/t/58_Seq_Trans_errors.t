use strict;
use warnings;
use Test::More;
use FASTX::Seq;

my $seq = FASTX::Seq->new(-seq => 'ATGATG', -id => 'seq1');

# G: out-of-range code number
eval { $seq->translate(99) };
ok($@, "translate(99): out-of-range code raises error");

eval { $seq->translate(0) };
ok($@, "translate(0): zero is out of range");

# H: unassigned/retired genetic codes
for my $code (7, 8, 17, 18, 19, 20) {
    eval { $seq->translate($code) };
    ok($@, "translate($code): unassigned code raises error");
}

# I: lowercase nucleotide input translates correctly (not '-' per base)
my $lower = FASTX::Seq->new(-seq => 'atgatg', -id => 'lower');
my $orf = $lower->translate(11);
is($orf->seq, 'MM', "translate() on lowercase 'atgatg' gives 'MM': got '" . $orf->seq . "'");

my $mixed = FASTX::Seq->new(-seq => 'AtGaTg', -id => 'mixed');
my $orf2 = $mixed->translate(11);
is($orf2->seq, 'MM', "translate() on mixed-case 'AtGaTg' gives 'MM': got '" . $orf2->seq . "'");

done_testing();
