use strict;
use warnings;
use Test::More tests => 28;
use Data::Dumper;

# 1. Module Loading
use_ok('Tree::Indexed::Data');

warn "SETUP: Custom Fields";
eval { Tree::Indexed::Data::set_custom_fields('name', 'weight', 'color') };
ok(!$@, 'Successfully set custom fields before first initialization');

warn "TEST 2: tree->new";
my $tree1 = Tree::Indexed::Data->new();
my $tree2 = Tree::Indexed::Data->new();

isa_ok($tree1, 'Tree::Indexed::Data', 'Tree 1 instantiated');
isa_ok($tree2, 'Tree::Indexed::Data', 'Tree 2 instantiated');
isnt("$tree1", "$tree2", 'Tree 1 and Tree 2 are distinct objects in memory');

# Test lockout of custom fields after instantiation
eval { Tree::Indexed::Data::set_custom_fields('fail') };
ok($@, 'Cannot modify custom fields after a tree has been instantiated');

warn "TEST 2: tree->root";
#warn Dumper $tree1;
my $root1 = $tree1->root();
my $root2 = $tree2->root();

is($root1->id, 1, 'Tree 1 Root gets ID 1');
is($root2->id, 1, 'Tree 2 Root gets ID 1');
ok($tree1->is_root($root1), 'Tree 1 recognizes its root');
ok($tree2->is_root($root2), 'Tree 2 recognizes its root');

# ---------------------------------------------------------
warn "TEST 3: Store Accessors";
# ---------------------------------------------------------
warn "set root1";
$root1->set_field('name', 'Yggdrasil');
$root1->set_field('weight', 9000);

warn "set root2";
$root2->set_field('name', 'Bonsai');
$root2->set_field('weight', 5);

warn "get name";
is($root1->get_field('name'), 'Yggdrasil', 'Tree 1 Root stored custom name');
is($root2->get_field('name'), 'Bonsai', 'Tree 2 Root stored different custom name');

# ---------------------------------------------------------
warn "TEST 4: Tree Building & Relationships";
# ---------------------------------------------------------

my $t1_child1 = $tree1->add_child($root1);
my $t1_child2 = $tree1->add_child($root1);
$t1_child1->set_field('name', 'Branch A');
$t1_child2->set_field('name', 'Branch B');

# Parent / Child checks
is($tree1->parent($t1_child1)->id, $root1->id, 'Child 1 parent points to Root');
is($tree1->first_child($root1), $t1_child1, 'Root first child is Child 1');
is($tree1->last_child($root1), $t1_child2, 'Root last child is Child 2');

# Sibling pointers
is($tree1->next_sibling($t1_child1), $t1_child2, 'Next sibling of Child 1 is Child 2');
is($tree1->prev_sibling($t1_child2), $t1_child1, 'Prev sibling of Child 2 is Child 1');

# ---------------------------------------------------------
# TEST 5: The Undef Context Fix
# ---------------------------------------------------------
# In list context, an empty return from the wrapper used to collapse arrays.
# We test that it explicitly returns a single undef now.
my @parents = $tree1->parent($root1);
is(scalar @parents, 1, 'Calling parent on root returns exactly 1 item in list context');
is($parents[0], undef, 'That item is correctly undef');

my $no_sibling = $tree1->next_sibling($t1_child2);
is($no_sibling, undef, 'Next sibling of the last child is undef in scalar context');

# ---------------------------------------------------------
# TEST 6: Tree Traversal Logic
# ---------------------------------------------------------
# Children array mapping
my @children = $tree1->children($root1);
is(scalar @children, 2, 'Root has 2 children mapped correctly');
is($children[0], $t1_child1, 'Array index 0 matches Child 1');
is($children[1], $t1_child2, 'Array index 1 matches Child 2');

# Depth and Leaves
ok($tree1->is_leaf($t1_child1), 'Child 1 is a leaf');
ok(!$root1->is_leaf(), 'Root is not a leaf');

# Depending on your implementation, depth of root is either 0 or -1.
# We test relative depth to be safe.
my $root_depth = $root1->depth($root1);
my $child_depth = $t1_child1->depth();
is($child_depth - $root_depth, 1, 'Child is exactly 1 depth level below Root');

# ---------------------------------------------------------
# TEST 7: Node Removal & Re-stitching
# ---------------------------------------------------------
my $t1_child3 = $tree1->insert_at($root1, 1); # Insert between 1 and 2
$t1_child3->set_field("name", 'Branch Middle');

# Verify it inserted correctly
is($tree1->next_sibling($t1_child1), $t1_child3, 'Middle node inserted correctly');

# Remove it and check if 1 and 2 stitched back together
$tree1->remove_node($t1_child3);
is($tree1->next_sibling($t1_child1), $t1_child2, 'Sibling chain stitched back together after removal');
