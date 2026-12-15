package main;
use strict;
use warnings;

use Math::RiceMath::GraphInvariants qw(
    spanning_tree_count chromatic_polynomial independence_number labeled_tree_count diameter
);
use Math::RiceMath::GraphInvariants::Graph ();

my $graph = Math::RiceMath::GraphInvariants::Graph->cycle(4);
printf "spanning_tree_count: %s\n",    spanning_tree_count($graph);
printf "chromatic_polynomial: %s\n",   join q{ }, @{ chromatic_polynomial($graph)->coefficients };
printf "independence_number: %s\n",    independence_number($graph);
printf "labeled_tree_count(10): %s\n", labeled_tree_count(10);
printf "diameter: %s\n",               diameter($graph);

my $error;
eval { diameter( Math::RiceMath::GraphInvariants::Graph->empty(0) ); 1; } or $error = $@;
if ( ref $error && $error->isa('Math::RiceMath::GraphInvariants::Error::NoValue') ) {
    printf "diameter(empty): %s %s\n", $error->kind, $error->reason;
}
else {
    die "Expected a NoValue error\n";
}
1;
