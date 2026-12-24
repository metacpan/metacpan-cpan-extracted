use strict;
use warnings;
use Test::More tests => 6;

use_ok('Tree::Indexed::Data');
Tree::Indexed::Data::set_custom_fields("color","weight");
my $tree1 = Tree::Indexed::Data->new();
my $tree2 = Tree::Indexed::Data->new();

my $node1 = $tree1->root();
my $node2 = $tree2->root();

# 1. Test data isolation
$node1->set_field('color', 'blue');
$node2->set_field('weight', 50);

is($node1->get_field('color'), 'blue', 'Node 1 data retrieved');
is($node2->get_field('weight'), 50, 'Node 2 data retrieved');
is($node1->get_field('weight'), undef, 'Node 1 does not have Node 2 data');

# 2. Defensive structural test
my $child = $tree1->add_child($node1);
ok(defined $child, 'Child was created');
my $parent = $child->parent();
ok(defined $parent && $parent->id == $node1->id, 'Child parent is correct');
