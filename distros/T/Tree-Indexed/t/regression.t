use strict;
use warnings;
use Test::More;
use Tree::Indexed::PP;
use Tree::Indexed::XS;

for my $class (qw(Tree::Indexed::PP Tree::Indexed::XS)) {
    my $t = $class->new;
    my $a = $t->add_child(1);
    my $b = $t->add_child($a);
    for my $case ([$b, $a, 'below own descendant'], [$a, $a, 'to itself']) {
        ok(!eval { $t->attach_child($case->[0], $case->[1], -1); 1 }, "$class: no attach $case->[2]");
    }
    ok(!eval { $t->attach_child($a, 1, -1); 1 }, "$class: root cannot become a child");
    is($t->depth($b), 2, "$class: tree intact");
}

my $x = Tree::Indexed::XS->new;
for my $bad (-5, 0, 100_000_000) {
    ok(!eval { $x->parent($bad); 1 },       "XS get rejects id $bad");
    ok(!eval { $x->parent($bad, 1); 1 },    "XS set rejects id $bad");
    ok(!eval { $x->add_child($bad); 1 },    "XS add_child rejects id $bad");
    ok(!eval { $x->depth($bad); 1 },        "XS depth rejects id $bad");
}
is($x->next_index, 2, 'next_index returns the counter; failed calls allocate nothing');
$x->add_child(1) for 1 .. 5000;
is($x->size(1), 5001, 'growth past initial capacity');

my @seen;
$x->traverse($x->root, sub { push @seen, $_[0]; return 'ABORT' if @seen == 3 });
is(scalar @seen, 3, 'XS traverse supports ABORT');

done_testing;
