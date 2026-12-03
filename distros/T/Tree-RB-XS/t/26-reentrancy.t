#!/usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use Tree::RB::XS;

# Perl code can run in the middle of a tree operation: compare_fn callbacks,
# overloaded stringification of keys, tied keys or values, and DESTROY of
# values that get freed.  None of these may corrupt the tree.

sub err(&) { my $code= shift; local $@; eval { $code->(); 1 }? '' : "$@" }

my $locked= qr/while it is running a callback/;

subtest compare_fn_cannot_use_tree => sub {
	my ($t, $node, $iter, $hook);
	$t= Tree::RB::XS->new(compare_fn => sub { $hook->() if $hook; $_[0] <=> $_[1] });
	$t->put($_ => $_) for 1..20;
	$node= $t->get_node(5);
	$iter= $t->iter;
	my %attempts= (
		put          => sub { $t->put(100, 1) },
		delete       => sub { $t->delete(5) },
		clear        => sub { $t->clear },
		size         => sub { $t->size },
		rekey        => sub { $t->rekey(offset => 1) },
		recent_limit => sub { $t->recent_limit(1) },
		reinit       => sub { $t->new },
		node_prune   => sub { $node->prune },
		node_key     => sub { $node->key(50) },
		node_newest  => sub { $node->mark_newest },
		iter_delete  => sub { $iter->delete },
		iter_create  => sub { $t->iter },
	);
	for my $name (sort keys %attempts) {
		my $err;
		$hook= sub { $hook= undef; $err= err { $attempts{$name}->() } };
		$t->put(10.5, 'x');
		like( $err, $locked, $name );
		$t->delete(10.5);
	}
	# reading nodes and stepping iterators doesn't modify the tree, and is allowed
	my @seen;
	$hook= sub { $hook= undef; push @seen, $node->key, $node->value, $iter->next->key };
	$t->put(10.5, 'x');
	is( \@seen, [ 5, 5, 1 ], 'read node, step iterator' );
	is( $t->size, 21, 'size' );
	$t->_assert_structure;
};

subtest compare_fn_dies => sub {
	my $die;
	my $t= Tree::RB::XS->new(compare_fn => sub { die "boom\n" if $die; $_[0] <=> $_[1] });
	$t->put($_ => $_) for 1..9;
	$die= 1;
	is( err { $t->put(3.5, 1) }, "boom\n", 'exception propagates' );
	$die= 0;
	is( err { $t->put(3.5, 1) }, '', 'tree is usable afterward' );
	is( $t->size, 10, 'size' );
	$t->_assert_structure;
};

subtest compare_fn_frees_tree => sub {
	my ($t, $armed, $freed);
	{ package Reentrancy::Canary; sub DESTROY { ${$_[0]{flag}}= 1 } }
	$t= Tree::RB::XS->new(compare_fn => sub { if ($armed) { $armed= 0; undef $t } $_[0] <=> $_[1] });
	$t->{canary}= bless { flag => \$freed }, 'Reentrancy::Canary';
	$t->put($_ => $_) for 1..50;
	$armed= 1;
	$t->put(25.5, 1);
	is( $t, undef, 'tree variable cleared' );
	ok( $freed, 'tree freed after the operation completed' );
};

{
	package Reentrancy::Overloaded;
	use overload '""' => sub { $_[0]{hook}->() if $_[0]{hook}; $_[0]{str} }, fallback => 1;
	sub new { bless { str => $_[1] }, $_[0] }
}

subtest overloaded_keys => sub {
	for my $cmp (qw( perl numsplit )) {
		my $t= Tree::RB::XS->new(compare_fn => $cmp);
		my @keys= map Reentrancy::Overloaded->new("k$_"), 10..60;
		$t->put($_ => 1) for @keys;
		my $err;
		my $hook= sub { $_->{hook}= undef for @keys; $err= err { $t->clear } };
		$_->{hook}= $hook for @keys;
		$t->put('k35x', 1);
		like( $err, $locked, "$cmp: stringify overload can't modify tree" );
		is( $t->size, 52, "$cmp: size" );
		$t->_assert_structure;
	}
};

{
	package Reentrancy::TiedScalar;
	sub TIESCALAR { my ($class, $val, $hook)= @_; bless { val => $val, hook => $hook }, $class }
	sub FETCH { $_[0]{hook}->() if $_[0]{hook}; $_[0]{val} }
	sub STORE { $_[0]{val}= $_[1] }
}

subtest tied_key_and_value => sub {
	my $t= Tree::RB::XS->new(compare_fn => 'perl');
	$t->put($_ => $_) for 'a'..'z';
	my $fetches= 0;
	# A FETCH which modifies the tree happens before the operation begins
	tie my $key, 'Reentrancy::TiedScalar', 'mm', sub { ++$fetches; $t->delete('m') };
	tie my $val, 'Reentrancy::TiedScalar', 'val', sub { ++$fetches; $t->delete('n') };
	$t->put($key, $val);
	is( $fetches, 2, 'key and value each fetched once' );
	is( $t->get('mm'), 'val', 'inserted' );
	is( $t->size, 25, 'size' );
	$t->_assert_structure;
};

{
	package Reentrancy::Destructor;
	sub new { bless { hook => $_[1] }, $_[0] }
	sub DESTROY { $_[0]{hook}->() if $_[0]{hook} }
}

subtest destroy_during_bulk_delete => sub {
	my $t= Tree::RB::XS->new(compare_fn => 'int');
	$t->put($_ => Reentrancy::Destructor->new(sub { $t->delete(9) })) for 3..7;
	$t->put($_ => $_) for 1, 2, 8..10;
	is( $t->delete(3, 7), 5, 'deleted range' );
	is( [ $t->keys ], [ 1, 2, 8, 10 ], 'DESTROY ran after the range was deleted' );
	$t->_assert_structure;

	$t->put($_ => Reentrancy::Destructor->new(sub { $t->put(100, 1) })) for 1..5;
	$t->clear;
	is( [ $t->keys ], [ 100 ], 'DESTROY ran after clear' );
	$t->_assert_structure;
};

done_testing;
