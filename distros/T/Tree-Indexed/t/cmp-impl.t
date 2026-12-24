use strict;
use warnings;
use Test::More;

# Load both implementations
use Tree::Indexed::PP;
use Tree::Indexed::XS;

subtest 'Structure Parity' => sub {
    my $pp = Tree::Indexed::PP->new();
    my $xs = Tree::Indexed::XS->new();

    # 1. Test Node Creation
    my $root_pp = $pp->add_node(); # 1
    my $root_xs = $xs->add_node(); # 1
    is($root_pp, $root_xs, "First node index matches");

    # 2. Test Add Child
    my $child_pp = $pp->add_child($root_pp);
    my $child_xs = $xs->add_child($root_xs);
    is($child_pp, $child_xs, "Child node index matches");

    # 3. Test Parent/Child relationships
    is($pp->parent($child_pp), $root_pp, "PP parent correct");
    is($xs->parent($child_xs), $root_xs, "XS parent correct");

    # 4. Test is_root / is_leaf
    ok($pp->is_root($root_pp), "PP root identification");
    ok($xs->is_root($root_xs), "XS root identification");
    ok($pp->is_leaf($child_pp), "PP leaf identification");
    ok($xs->is_leaf($child_xs), "XS leaf identification");
};

subtest 'Depth and Traversal' => sub {
    my $pp = Tree::Indexed::PP->new();
    my $xs = Tree::Indexed::XS->new();

    # Create a deeper tree: 1 -> 2 -> 3
    my $r1 = $pp->add_node(); my $r2 = $xs->add_node();
    my $c1 = $pp->add_child($r1); my $c2 = $xs->add_child($r2);
    my $g1 = $pp->add_child($c1); my $g2 = $xs->add_child($c2);

    is($pp->depth($g1), 2, "PP depth correct");
    is($xs->depth($g2), 2, "XS depth correct");
};

subtest 'Remove Node' => sub {
    my $pp = Tree::Indexed::PP->new();
    my $xs = Tree::Indexed::XS->new();

    my $root = $pp->add_node(); $xs->add_node();
    my $c1 = $pp->add_child($root); $xs->add_child($root);
    
    $pp->remove_node($c1);
    $xs->remove_node($c1);

    ok($pp->is_leaf($root), "PP node removed, now leaf");
    ok($xs->is_leaf($root), "XS node removed, now leaf");
};

subtest 'Complex Sibling Order' => sub {
    my $pp = Tree::Indexed::PP->new();
    my $xs = Tree::Indexed::XS->new();

    my $root = $pp->add_node(); $xs->add_node();
    
    # Add children at specific positions
    my $n1_pp = $pp->insert_at($root, 0);
    my $n1_xs = $xs->insert_at($root, 0);
    
    my $n2_pp = $pp->insert_at($root, 1);
    my $n2_xs = $xs->insert_at($root, 1);

    is($pp->next_sibling($n1_pp), $n2_pp, "PP sibling order correct");
    is($xs->next_sibling($n1_xs), $n2_xs, "XS sibling order correct");
};

done_testing();
