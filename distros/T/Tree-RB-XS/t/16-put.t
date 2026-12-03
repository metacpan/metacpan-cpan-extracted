#!/usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use Tree::RB::XS qw( :cmp );
use Time::HiRes 'time';

subtest int_tree => sub {
	my $tree= Tree::RB::XS->new(compare_fn => CMP_INT);
	is( $tree->put(1 => 1), undef, 'put new key returns undef' );
	is( $tree->size, 1, 'size=1' );
	is( $tree->put(2 => 2), undef, 'put new key returns undef' );
	is( $tree->size, 2, 'size=2' );
	is( $tree->put(1 => 5), 1, 'put existing key returns old value' );
	is( $tree->put(1 => 2), 5, 'put existing key returns old value' );
	is( $tree->size, 2, 'size=2' );
	ok(eval { $tree->_assert_structure; 1 }, 'structure OK' )
		or diag $@;
	undef $tree; # test destructor
};

subtest float_tree => sub {
	my $tree= Tree::RB::XS->new(compare_fn => CMP_FLOAT);
	is( $tree->put(.50 => 1), undef, 'put new key returns undef' );
	is( $tree->size, 1, 'size=1' );
	is( $tree->put(.75 => 2), undef, 'put new key returns undef' );
	is( $tree->size, 2, 'size=2' );
	is( $tree->put(.50 => 5), 1, 'put existing key returns old value' );
	is( $tree->put(.50 => 2), 5, 'put existing key returns old value' );
	is( $tree->size, 2, 'size=2' );
	ok(eval { $tree->_assert_structure; 1 }, 'structure OK' )
		or diag $@;
	undef $tree; # test destructor
};

subtest str_tree => sub {
	my $tree= Tree::RB::XS->new(compare_fn => CMP_MEMCMP);
	is( $tree->put(x => 1), undef, 'put new key returns undef' );
	is( $tree->size, 1, 'size=1' );
	is( $tree->put(y => 2), undef, 'put new key returns undef' );
	is( $tree->size, 2, 'size=2' );
	is( $tree->put(x => 5), 1, 'put existing key returns old value' );
	is( $tree->put(x => 2), 5, 'put existing key returns old value' );
	is( $tree->size, 2, 'size=2' );
	ok(eval { $tree->_assert_structure; 1 }, 'structure OK' )
		or diag $@;
	undef $tree; # test destructor
};

subtest foldcase_tree => sub {
	my $tree= Tree::RB::XS->new(compare_fn => CMP_FOLDCASE);
	is( $tree->put(M => 1), undef, 'put new key returns undef' );
	is( $tree->size, 1, 'size=1' );
	is( $tree->put(f => 1), undef, 'put new key returns undef' );
	is( $tree->size, 2, 'size=2' );
	is( [ $tree->keys ], [ 'f', 'M' ], 'Keys are sorted case-insensitive' );

	is( $tree->put(m => 5), 1, 'put existing key returns old value' );
	is( $tree->size, 2, 'size=2' );
	is( [ $tree->keys ], [ 'f', 'm' ], 'Keys are sorted case-insensitive, and in same case as last inserted' );
	ok(eval { $tree->_assert_structure; 1 }, 'structure OK' )
		or diag $@;
	undef $tree; # test destructor
};

subtest custom_tree => sub {
	my $tree= Tree::RB::XS->new(compare_fn => sub { $_[0][0] <=> $_[1][0] });
	is( $tree->put([1] => 1), undef, 'put new key returns undef' );
	is( $tree->size, 1, 'size=1' );
	is( $tree->put([2] => 2), undef, 'put new key returns undef' );
	is( $tree->size, 2, 'size=2' );
	is( $tree->put([1] => 5), 1, 'put existing key returns old value' );
	is( $tree->put([1] => 2), 5, 'put existing key returns old value' );
	is( $tree->size, 2, 'size=2' );
	ok(eval { $tree->_assert_structure; 1 }, 'structure OK' )
		or diag $@;
	undef $tree; # test destructor
};

subtest replace_duplicates => sub {
	my $tree= Tree::RB::XS->new(allow_duplicates => 1);
	$tree->put(0,0);
	$tree->insert(1,1);
	my $node1= $tree->max;
	$tree->insert(1,2);
	my $node2= $tree->max;
	$tree->insert(1,3);
	my $node3= $tree->max;
	my $rev_iter= $tree->rev_iter;
	$tree->put(2,5);
	is( $rev_iter->value, 3, 'rev iter on node3' );
	is( $tree->size, 5, 'size=5' );
	is( $tree->exists(1), 3, 'nodes with key=1' );
	is( $tree->put(1,4), 1, 'put returns first of duplicates' );
	is( $tree->size, 3, 'size=3 after put' );
	# Verify nodes are in a sane state
	is( $node1, object {
		call key => 1;
		call value => 4;
		call tree => $tree;
	}, 'node1' );
	is( $node2, object {
		call key => 1;
		call value => 2;
		call tree => undef;
		call newer => undef;
		call older => undef;
	}, 'node2' );
	is( $node3, object {
		call key => 1;
		call value => 3;
		call tree => undef;
		call newer => undef;
		call older => undef;
	}, 'node3' );
	is( $rev_iter, object {
		call key => 1;
		call value => 4;
	}, 'reverse iter moved back to initial node' );
};

subtest replace_folded_duplicates => sub {
	my $tree= Tree::RB::XS->new(allow_duplicates => 1, compare_fn => CMP_FOLDCASE);
	$tree->insert('AAA');
	$tree->insert('aAa');
	$tree->insert('AaA');
	is( [$tree->keys], ['AAA','aAa','AaA'], 'duplicate folded keys' );
	$tree->put('aaa');
	is( [$tree->keys], ['aaa'], 'replaced duplicates' );
};

subtest put_multi => sub {
	my $tree= Tree::RB::XS->new(allow_duplicates => 1);
	$tree->put_multi(1..10);
	is( $tree->size, 5, 'added 5 pairs' );
	is( $tree->min, object { call key => 1; call value => 2; }, 'min' );
	is( $tree->max, object { call key => 9; call value => 10; }, 'max' );
	$tree->put_multi(1..10);
	is( $tree->size, 5, 'still 5 pairs' );
	is( $tree->min, object { call key => 1; call value => 2; }, 'min' );
	is( $tree->max, object { call key => 9; call value => 10; }, 'max' );
};

subtest comparison_counts => sub {
	my $called= 0;
	my $tree= Tree::RB::XS->new(compare_fn => sub { ++$called; $_[0] <=> $_[1] });
	$tree->put(1);
	is( $called, 0, 'no comparisons to add root node' );
	$tree->put(2);
	is( $called, 1, 'one comparison vs root node'  );
	$called= 0;
	$tree->put(3);
	is( $called, 2, 'compare vs root and right' );
	$called= 0;
	$tree->put(4);
	is( $called, 2, 'compare vs root and right' );
	if ($tree->can('_insert_optimization_debug')) {
		my ($trend, $trigger, $cap, $is_multi)= $tree->_insert_optimization_debug;
		is( $trend, 3, '3 sequential observed' );
	}
	$called= 0;
	$tree->put(5);
	is( $called, 1, 'optimization kicks in, compare to previous' );
	$called= 0;
	is( $tree->put_multi(6..1005), 500, 'add 500 sequential keys' );
	is( $called, 500, 'using 500 comparisons' );

	ok( $tree->delete(1004) );
	$called= 0;
	$tree->put(1004, 0);
	is( $called, 14, 'reset optimization after deleted recent node' );

	$tree->clear;
	$called= 0;
	$tree->put(50);
	is( $called, 0, 'no comparisons after clear()' ); # ensure no dangling pointer
};

subtest put_replaces_all_duplicates => sub {
	# This sequence once left duplicates behind, because the optimization for sequential
	# inserts only searched a part of the tree that didn't contain every duplicate.
	my @ops= (0, 1, 5, 1, 4, 3, 2, 5, 2, 3, 1, 1, 2, 1, 4, 4, 4, 5, 2, 4, 2, 2, 2, 2, 2);
	my $t= Tree::RB::XS->new(compare_fn => 'int', allow_duplicates => 1);
	$t->insert($_ => 0) for @ops;
	$t->put(2 => 'x');
	is( [ $t->get_all(2) ], [ 'x' ], 'one node remains for key 2' );
	$t->_assert_structure;

	srand(42);
	my $fail;
	for my $trial (1..2000) {
		my $t= Tree::RB::XS->new(compare_fn => 'int', allow_duplicates => 1);
		my @ops= map int(rand 6), 1..int(rand 30);
		$t->insert($_ => 0) for @ops;
		my $k= @ops? $ops[-1] : 0;
		$t->put($k => 'x');
		my @vals= $t->get_all($k);
		if (@vals != 1) { $fail= "inserted (@ops), put($k) left ".scalar(@vals); last }
	}
	is( $fail, undef, 'random insert sequences' );
};

subtest put_after_rekey_creates_duplicates => sub {
	my $t= Tree::RB::XS->new(compare_fn => 'int', allow_duplicates => 1, kv => [ map +($_,$_), 1..5 ]);
	$t->get_node(3)->key(4);
	is( $t->exists(4), 2, 'Node->key created a duplicate' );
	is( [ $t->get_all(4) ], [ 3, 4 ], 'get_all finds both' );
	$t->put(4 => 'x');
	is( [ $t->kv ], [ 1,1, 2,2, 4,'x', 5,5 ], 'put replaced both' );

	$t= Tree::RB::XS->new(compare_fn => 'int', allow_duplicates => 1, kv => [ map +($_,$_), 1..3 ]);
	$t->rekey(offset => 1, max => 1);
	is( $t->exists(2), 2, 'rekey created a duplicate' );
	$t->put(2 => 'x');
	is( [ $t->kv ], [ 2,'x', 3,3 ], 'put replaced both' );
	$t->_assert_structure;
};

done_testing;
