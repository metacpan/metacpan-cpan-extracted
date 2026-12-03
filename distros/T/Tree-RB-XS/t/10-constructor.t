#!/usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use Tree::RB::XS qw( :key_type :cmp );
use Scalar::Util 'weaken';

# check dualvar behavior
is( KEY_TYPE_ANY, 'KEY_TYPE_ANY', "enums stringify as text" );
ok( KEY_TYPE_ANY == 1, "enums are still ints" );

my $looks_like_tree= object sub {
	prop isa => 'Tree::RB::XS';
	call key_type => T();
	call allow_duplicates => 0;
	call size => 0;
};

subtest default_tree => sub {
	my $tree= Tree::RB::XS->new;
	weaken(my $tref= $tree);
	like( $tree, $looks_like_tree, 'is a tree obj' );
	is( $tree->key_type, KEY_TYPE_ANY, 'key_type' );
	is( $tree->compare_fn, CMP_PERL, 'compare_fn' );
	undef $tree; # test destructor
	is( $tref, undef, 'tree freed' );
};

subtest single_arg_compare_fn => sub {
	my $tree= Tree::RB::XS->new(CMP_INT);
	is( $tree->compare_fn, CMP_INT, 'compare_fn' );
};

subtest single_arg_hashref => sub {
	my @warnings;
	local $SIG{__WARN__}= sub { push @warnings, @_ };
	my $tree= Tree::RB::XS->new({ compare_fn => CMP_INT, kv => [1,1], allow_duplicates => 1 });
	is( $tree->compare_fn, CMP_INT, 'compare_fn' );
	is( $tree->allow_duplicates, 1, 'allow_duplicates' );
	is( [ $tree->kv ], [1,1], 'kv' );
	is( \@warnings, [], 'no warnings' );
};

subtest int_tree => sub {
	my $tree= Tree::RB::XS->new(key_type => KEY_TYPE_INT);
	weaken(my $tref= $tree);
	like( $tree, $looks_like_tree, 'is a tree obj' );
	is( $tree->key_type, KEY_TYPE_INT, 'key_type' );
	is( $tree->compare_fn, CMP_INT, 'compare_fn' );
	undef $tree; # test destructor
	is( $tref, undef, 'tree freed' );
};

subtest float_tree => sub {
	my $tree= Tree::RB::XS->new(key_type => KEY_TYPE_FLOAT);
	weaken(my $tref= $tree);
	like( $tree, $looks_like_tree, 'is a tree obj' );
	is( $tree->key_type, KEY_TYPE_FLOAT, 'key_type' );
	is( $tree->compare_fn, CMP_FLOAT, 'compare_fn' );
	undef $tree; # test destructor
	is( $tref, undef, 'tree freed' );
};

$] >= 5.01400 && subtest ustr_tree => sub {
	my $tree= Tree::RB::XS->new(key_type => KEY_TYPE_USTR);
	weaken(my $tref= $tree);
	like( $tree, $looks_like_tree, 'is a tree obj' );
	is( $tree->key_type, KEY_TYPE_USTR, 'key_type' );
	is( $tree->compare_fn, CMP_UTF8, 'compare_fn' );
	undef $tree; # test destructor
	is( $tref, undef, 'tree freed' );
};

subtest bstr_tree => sub {
	my $tree= Tree::RB::XS->new(key_type => KEY_TYPE_BSTR);
	weaken(my $tref= $tree);
	like( $tree, $looks_like_tree, 'is a tree obj' );
	is( $tree->key_type, KEY_TYPE_BSTR, 'key_type' );
	is( $tree->compare_fn, CMP_MEMCMP, 'compare_fn' );
	undef $tree; # test destructor
	is( $tref, undef, 'tree freed' );
};

subtest custom_tree => sub {
	my $cmp= sub { $_[0] <=> $_[1] };
	my $tree= Tree::RB::XS->new(compare_fn => $cmp);
	weaken(my $tref= $tree);
	like( $tree, $looks_like_tree, 'is a tree obj' );
	is( $tree->key_type, KEY_TYPE_ANY, 'key_type' );
	is( $tree->compare_fn, $cmp, 'compare_fn' );
	undef $tree; # test destructor
	is( $tref, undef, 'tree freed' );
};

subtest foldcase_tree => sub {
	my $tree= Tree::RB::XS->new(compare_fn => CMP_FOLDCASE);
	weaken(my $tref= $tree);
	like( $tree, $looks_like_tree, 'is a tree obj' );
	is( $tree->key_type, KEY_TYPE_USTR, 'key_type' );
	is( $tree->compare_fn, CMP_FOLDCASE, 'compare_fn' );
	undef $tree; # test destructor
	is( $tref, undef, 'tree freed' );
};

subtest numsplit_fc_tree => sub {
	my $tree= Tree::RB::XS->new(compare_fn => CMP_NUMSPLIT_FOLDCASE);
	weaken(my $tref= $tree);
	like( $tree, $looks_like_tree, 'is a tree obj' );
	is( $tree->key_type, KEY_TYPE_USTR, 'key_type' );
	is( $tree->compare_fn, CMP_NUMSPLIT_FOLDCASE, 'compare_fn' );
	undef $tree; # test destructor
	is( $tref, undef, 'tree freed' );
};

subtest type_by_name => sub {
	my $tree= Tree::RB::XS->new(key_type => 'KEY_TYPE_BSTR');
	is( $tree->key_type, KEY_TYPE_BSTR, 'key_type' );
};

subtest cmp_by_name => sub {
	my $tree= Tree::RB::XS->new(compare_fn => 'CMP_NUMSPLIT_FOLDCASE');
	is( $tree->compare_fn, CMP_NUMSPLIT_FOLDCASE, 'compare_fn' );
	$tree= Tree::RB::XS->new(compare_fn => 'numsplit_foldcase');
	is( $tree->compare_fn, CMP_NUMSPLIT_FOLDCASE, 'compare_fn' );
};

{ package Mock::Array;
  sub TIEARRAY {
    bless [], 'Mock::Array';
  }
  sub FETCH { "el_$_[1]" }
  sub STORE { }
  sub FETCHSIZE { 10 }
  sub STORESIZE {}
  sub EXTEND {}
  sub EXISTS { 0 <= $_[0] && $_[0] < 10 }
  sub DELETE {}
  sub PUSH {}
  sub POP {}
  sub SHIFT {}
  sub UNSHIFT {}
  sub SPLICE {}
  sub UNTIE {}
  sub DESTROY {}
}

subtest initial_kv_list => sub {
	my $tree= Tree::RB::XS->new(kv => [1..10]);
	is( $tree->size, 5, 'added 5 nodes' );
	$tree= Tree::RB::XS->new(kv => [1,2,1,3]);
	is( [ $tree->kv ], [1,3], 'overwrite value' );
	$tree= Tree::RB::XS->new(kv => [1,2,1,3], allow_duplicates => 1);
	is( [ $tree->kv ], [1,2,1,3], 'dup keys' );

	tie my @array, 'Mock::Array';
	$tree= Tree::RB::XS->new(kv => \@array);
	is( [ $tree->kv ], [ map "el_$_", 0..9 ], 'from tied array' );
};

subtest initial_keys => sub {
	my $tree= Tree::RB::XS->new(keys => [1..10]);
	is( $tree->size, 10, 'added 10 nodes' );
	$tree= Tree::RB::XS->new(keys => [1,2,1,3]);
	is( [ $tree->keys ], [1,2,3], 'no dup keys' );
	$tree= Tree::RB::XS->new(keys => [1,2,1,3], allow_duplicates => 1);
	is( [ $tree->keys ], [1,1,2,3], 'dup keys' );
};

subtest reinit_forbidden => sub {
	my $tree= Tree::RB::XS->new;
	$tree->put(a => 1);
	ok( !eval { $tree->new(compare_fn => 'int'); 1 }, 'calling ->new on existing tree dies' );
	like( $@, qr/already initialized/, 'error message' );
	is( $tree->compare_fn, CMP_PERL, 'compare_fn unchanged' );
	$tree->_assert_structure;
};

# A compare_fn callback runs during initial insertion of 'kv', and if it
# reallocates the perl stack or modifies the input arrays, the constructor
# must not be referencing freed memory.
subtest callback_during_construction => sub {
	ok( !eval {
		Tree::RB::XS->new(
			compare_fn => sub { my @x= (1) x 100000; $_[0] <=> $_[1] },
			kv => [ map +($_,$_), 1..20 ],
			bogus => 1
		);
		1
	}, 'unknown attribute' );
	like( $@, qr/Unknown attribute bogus/, 'error names the attribute' );

	my @kv= map +("k$_","v$_"), 1..50;
	my $tree= Tree::RB::XS->new(compare_fn => sub { @kv= (); $_[0] cmp $_[1] }, kv => \@kv);
	is( $tree->size, 50, 'all kv inserted, though array was cleared' );
	is( $tree->get('k7'), 'v7', 'value intact' );
};

subtest compare_fn_is_copied => sub {
	my $fwd= sub { $_[0] <=> $_[1] };
	my $cmp= $fwd;
	my $tree= Tree::RB::XS->new(compare_fn => $cmp);
	$cmp= sub { $_[1] <=> $_[0] };
	$tree->put($_ => 1) for 3, 1, 2;
	is( [ $tree->keys ], [ 1, 2, 3 ], 'reassigning the variable does not change the tree' );
	my %attrs= (compare_fn => $fwd);
	$tree= Tree::RB::XS->new(\%attrs);
	$attrs{compare_fn}= $cmp;
	$tree->put($_ => 1) for 3, 1, 2;
	is( [ $tree->keys ], [ 1, 2, 3 ], 'modifying the attribute hash does not change the tree' );
	is( $tree->compare_fn, $fwd, 'compare_fn returns the original coderef' );
	$_= $cmp for $tree->compare_fn;
	$tree->put(0 => 1);
	is( [ $tree->keys ], [ 0, 1, 2, 3 ], 'modifying the return value does not change the tree' );
};

subtest init_tree_returns_unknown_attrs => sub {
	my @ret= Tree::RB::XS->_init_tree(compare_fn => 'int', foo => 1, bar => 2);
	is( scalar @ret, 5, 'object plus two name/value pairs' );
	isa_ok( $ret[0], 'Tree::RB::XS' );
	is( { @ret[1..4] }, { foo => 1, bar => 2 }, 'unknown attributes' );
	@ret= Tree::RB::XS->_init_tree(compare_fn => 'int');
	is( scalar @ret, 1, 'only the object when all attributes are known' );
	isa_ok( $ret[0], 'Tree::RB::XS' );
};

done_testing;
