#!/usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use Tree::RB::XS;
use Time::HiRes 'time';

subtest basic_insertion_order => sub {
   my $t= Tree::RB::XS->new(track_recent => 1, keys_in_recent_order => 1);
   is( $t->oldest, undef, 'oldest of empty tree' );
   is( $t->newest, undef, 'newest of empty tree' );
   $t->put(1,'a');
   $t->put(2,'b');
   $t->put(0,'c');
   is( $t->oldest->key, 1, 'oldest' );
   is( $t->newest->key, 0, 'newest' );
   is( $t->recent_count, 3, 'recent_count' );
   is( $t->oldest->newer->key, 2, 'oldest->newer' );
   is( $t->newest->older->key, 2, 'newest->older' );
   is( [ $t->keys ], [ 1, 2, 0 ], 'keys' );
   is( [ $t->values ], [qw( a b c )], 'values' );
   is( [ $t->kv ], [ 1,'a', 2,'b', 0,'c' ], 'kv' );
   is( [ $t->reverse_keys ], [ 0, 2, 1 ], 'keys' );
   is( [ $t->reverse_values ], [qw( c b a )], 'values' );
   is( [ $t->reverse_kv ], [ 0,'c', 2,'b', 1,'a' ], 'reverse_kv' );
};

subtest re_insert => sub {
   my $t= Tree::RB::XS->new(track_recent => 1, keys_in_recent_order => 1);
   $t->put(1,1);
   $t->put(2,2);
   $t->put(1,1);
   is( [ $t->keys ], [ 2, 1 ], 'keys' );
   is( $t->recent_count, 2, 'recent_count' );
   is( $t->oldest->newer->key, 1, 'oldest->newer' );
   is( $t->newest->older->key, 2, 'newest->older' );
   # using insert for a value that exists should not update recent order
   $t->insert(2, 5);
   is( [ $t->kv ], [ 2,2, 1,1 ], 'keys unchanged' );

   $t->put(6,6);
   is( $t->newest->key, 6, 'newest = 6' );
   # insert node 6 following node 2
   $t->get_node(2)->newer($t->get_node(6));
   is( $t->newest->key, 1, 'newest = 1' );
   is( $t->newest->older->key, 6, '6 at middle' );
   # insert node 1 before node 6
   $t->get_node(6)->older($t->get_node(1));
   is( $t->newest->key, 6, 'newest = 6' );
   is( $t->newest->older->key, 1, '1 at middle' );

   is( $t->newest($t->get_node(1))->key, 1, 'newest = 1' );
   is( $t->oldest($t->get_node(1))->key, 1, 'oldest = 1' );
   
   $t->lookup_updates_recent(1);
   my $n= $t->get_node(6);
   is( $t->newest, $n, 'accessing 6 makes it the newest' );
};

subtest delete => sub {
   my $t= Tree::RB::XS->new(track_recent => 1);
   is( $t->oldest, undef, 'oldest' );
   is( $t->newest, undef, 'newest' );
   $t->put(1,1); note( 'put(1,1)' );
   is( $t->oldest->key, 1, 'oldest' );
   is( $t->newest->key, 1, 'newest' );
   ok( $t->delete(1), 'delete(1)' );
   is( $t->recent_count, 0, 'recent_count' );
   is( $t->oldest, undef, 'oldest' );
   is( $t->newest, undef, 'newest' );
   
   $t->put(1,1); note( 'put(1,1)' );
   $t->put(2,2); note( 'put(2,2)' );
   $t->put(3,3); note( 'put(3,3)' );
   $t->put(4,4); note( 'put(4,4)' );
   is( $t->recent_count, 4, 'recent_count = 4' );
   ok( $t->delete(2), 'delete(2)' );
   is( $t->oldest->newer->key, 3, 'oldest->newer' );
   is( $t->newest->older->key, 3, 'newest->older' );
   ok( $t->delete(4), 'delete(4)' );
   is( $t->oldest->newer->key, 3, 'oldest->newer' );
   is( $t->newest->older->key, 1, 'newest->older' );
   ok( $t->delete(1), 'delete(1)' );
   is( $t->oldest->key, 3, 'oldest->newer' );
   is( $t->newest->key, 3, 'newest->older' );
   ok( $t->delete(3), 'delete(3)' );
   is( $t->oldest, undef, 'oldest = null' );
   is( $t->newest, undef, 'newest = null' );
};

subtest iterators => sub {
   my $t= Tree::RB::XS->new(track_recent => 1);
   $t->put(1,1); note 'put(1,1)';
   $t->put(2,2); note 'put(2,2)';
   $t->put(3,3); note 'put(3,3)';
   $t->put(4,4); note 'put(4,4)';
   is( $t->recent_count, 4, 'recent_count = 4' );
   is( [$t->iter_newer->next_keys('*')], [1,2,3,4], 'iter_old_to_new' );
   is( [$t->iter_older->next_keys(9**9**9)], [4,3,2,1], 'iter_new_to_old' );
   $t->delete(2); note 'delete(2)';
   is( $t->recent_count, 3, 'recent_count = 3' );
   is( [$t->iter_newer->next_keys(1e90)], [1,3,4], 'iter_old_to_new' );
   is( [$t->iter_older->next_keys('*')], [4,3,1], 'iter_new_to_old' );
   $t->put(2,2); note 'put(2,2)';
   is( $t->recent_count, 4, 'recent_count = 4' );
   is( [$t->iter_newer->next_keys('*')], [1,3,4,2], 'iter_old_to_new' );
   is( [$t->iter_older->next_keys('*')], [2,4,3,1], 'iter_new_to_old' );
   is( [$t->oldest->iter_newer->next_keys('*')], [1,3,4,2], 'oldest->iter_newer' );
   is( [$t->newest->iter_older->next_keys('*')], [2,4,3,1], 'newest->iter_older' );
   my $iter= $t->iter_newer;
   is( $iter->next_key, 1, 'iter->next_key' );
   is( $iter->next_key, 3, 'iter->next_key' );
   ok( $iter->step(-1), 'iter->step(-1)' );
   is( $iter->next_key, 3, 'iter->next_key' );
   $iter= $t->iter_newer;
   is( $iter->key, 1, 'recent[0] == 1' );
   my $iter2= $t->iter_newer; $iter2->step(1);
   is( $iter2->key, 3, 'recent[1] == 3' );
   my $iter3= $t->iter_older; $iter3->step(1);
   is( $iter3->key, 4, 'recent[-1] == 4' );
   my $iter4= $t->iter_newer; $iter4->step(3);
   is( $iter4->key, 2, 'recent[3] == 1' );
   my $iterA= $t->iter;
   my $iterB= $t->iter; $iterB->step(1);
   my $iterC= $t->iter; $iterC->step(2);
   my $iterD= $t->iter; $iterD->step(3);
   
   # delete or un-track nodes, and verify iterators bump to correct destination
   $t->get_node(4)->recent_tracked(0);
   is( $t->get_node(4)->newer, undef, 'untracked ->newer' );
   is( $t->get_node(4)->older, undef, 'untracked ->older' );
   is( $iter3->key, 3, 'rev iter bumped backward' );
   is( $iterD->key, 4, 'normal iter still on 4' );
   $t->delete(3);
   is( $iterC->key, 4, 'forward normal iter goes to 4' );
   is( $iter3->key, 1, 'rev recent iter bumped backward' );
   ok( $iter2->key, 2, 'forward recent iter bumped forward' );
   $t->delete(1);
   is( $iterA->key, 2, 'forward normal iter bumped forward' );
   is( $iter->key, 2, 'forward recent iter bumped forward' );
   ok( $iter3->done, 'reverse recent iter bumped off end' );
   ok( $iter->node == $iter2->node && $iter2->node == $iter4->node, 'iters stacked on final' );
   $t->get_node(4)->mark_newest;
   $t->get_node(2)->recent_tracked(0);
   ok( $iterA->node == $iterB->node && $iterB->key == 2, 'normal iters still on node 2' );
   is( $iter->key, 4, 'recent iters bumped to new newest node' );
   ok( $iter->node == $iter2->node && $iter2->node == $iter4->node, 'iters stacked on new final' );
   ok( !$iter->step(1), 'step iter1 reaches end' );
   &$iter2;
   ok( $iter2->done, 'iter2 reached end' );

   $t->clear;
   for ($iter, $iter2, $iter3, $iter4, $iterA, $iterB, $iterC, $iterD) {
      is( $iter, object {
         call key => undef;
         call value => undef;
         call node => undef;
         call done => T;
         call next => undef;
      });
   }
};

subtest recent_limit => sub {
   my %hash;
   tie %hash, 'Tree::RB::XS', track_recent => 1, recent_limit => 5;
   is( tied(%hash)->recent_limit, 5, 'limit is 5' );
   for (qw( A B C D E F G H I J K L M N O P Q R S )) {
      ++$hash{$_}
   }
   is( \%hash, { S => 1, R => 1, Q => 1, P => 1, O => 1 }, 'most recent 5 remain' );
   is( tied(%hash)->recent_limit(undef), tied(%hash) );
   is( tied(%hash)->recent_limit, undef, 'new value is undef' );
   $hash{A}= 1;
   $hash{B}= 1;
   is( \%hash, { A => 1, B => 1, S => 1, R => 1, Q => 1, P => 1, O => 1 }, 'all 7 exist' );
   tied(%hash)->recent_limit(4);
   is( \%hash, { A => 1, B => 1, R => 1, S => 1 }, 'most recent 4 remain' );
};

subtest recent_limit_zero => sub {
   my $t= Tree::RB::XS->new(track_recent => 1, lookup_updates_recent => 1, recent_limit => 0);
   is( $t->insert(1 => 'a'), 0, 'insert' );
   $t->put(2 => 'b');
   is( $t->get(1), 'a', 'get' );
   is( $t->get_or_add(3), undef, 'get_or_add' );
   is( [ $t->get_all(2) ], [ 'b' ], 'get_all' );
   $t->get_node(1)->mark_newest;
   is( $t->size, 3, 'nodes remain in tree' );
   is( $t->recent_count, 0, 'no nodes tracked' );
   $t->_assert_structure;
};

subtest get_all_exceeds_limit => sub {
   my $t= Tree::RB::XS->new(allow_duplicates => 1, lookup_updates_recent => 1, recent_limit => 2);
   $t->insert(1 => "a$_") for 1..3;
   $t->insert(0 => 'z');
   $t->get_node(0)->mark_newest;
   $t->get_node_last(1)->mark_newest;
   is( [ $t->get_all(1) ], [qw( a1 a2 a3 )], 'all values returned' );
   is( [ $t->keys ], [ 1, 1 ], 'most recent 2 remain' );
   is( [ map $_->value, $t->iter_newer->next('*') ], [qw( a2 a3 )], 'recent order' );
   $t->_assert_structure;
};

subtest insert_relative_to_self => sub {
   my $t= Tree::RB::XS->new(track_recent => 1);
   $t->put($_ => $_) for 1..3;
   my $n1= $t->get_node(1);
   $n1->mark_oldest;
   $t->oldest_node($n1);
   my $n2= $t->get_node(2);
   $n2->older($n2);
   $n2->newer($n2);
   $t->get_node(3)->mark_newest;
   $t->newest_node($t->get_node(3));
   is( [ map $_->key, $t->iter_newer->next('*') ], [ 1, 2, 3 ], 'order unchanged' );
   is( $t->recent_count, 3, 'recent_count' );
   $t->_assert_structure;
};

subtest relative_to_foreign_node => sub {
   my $t= Tree::RB::XS->new(track_recent => 1, kv => [ 1, 1 ]);
   my $u= Tree::RB::XS->new(track_recent => 1, kv => [ 2, 2 ]);
   ok( !eval { $t->get_node(1)->newer($u->get_node(2)); 1 }, 'newer() with node of other tree dies' );
   ok( !eval { $t->get_node(1)->older($u->get_node(2)); 1 }, 'older() with node of other tree dies' );
   is( $t->recent_count, 1, 'recent_count' );
   is( $u->recent_count, 1, 'other recent_count' );
   undef $u;
   $t->_assert_structure;
};

subtest recent_iter_beyond_end => sub {
   my $t= Tree::RB::XS->new(track_recent => 1);
   $t->put($_ => $_) for 3, 1, 2;
   for my $ofs (1, 0, 5) {
      my $i= $t->iter_newer;
      $i->next(3);
      ok( $i->done, 'at end' );
      ok( !$i->step($ofs), "step($ofs) at end stays at end" );
   }
   my $i= $t->iter_newer;
   $i->next(3);
   ok( $i->step(-1), 'step back from end' );
   is( $i->key, 2, 'newest node' );
   $i= $t->iter_older;
   $i->next(3);
   $i->step(-2);
   is( $i->key, 1, 'reverse iter, two from end' );
};

subtest recent_attr_requires_integers => sub {
   my @kv= map +($_ => $_), 1..3;
   for my $bad ('-', '+', '', '1x', '1.5', 1.5, 1e300, -1e300, 9**9**9) {
      ok( !eval { Tree::RB::XS->new(kv => \@kv, recent => [ $bad ]); 1 }, "recent => ['$bad'] dies" );
      like( $@, qr/must be integers/, 'error message' );
   }
   for my $ok ('0', '+1', '-0', 2, 2.0) {
      my $t= Tree::RB::XS->new(kv => \@kv, recent => [ $ok ]);
      is( $t->recent_count, 1, "recent => ['$ok']" );
   }
   ok( !eval { Tree::RB::XS->new(kv => \@kv, hashiter => '-'); 1 }, "hashiter => '-' dies" );
};

subtest recent_attr_with_limit => sub {
   # 'recent' lists nodes by index, oldest first.  recent_limit applies after the whole
   # list is restored, as if the nodes were inserted in that order with the limit set.
   my @kv= map +($_ => $_), qw( a b c d e );
   my $keys=   sub { join ',', $_[0]->keys };
   my $recent= sub { join ',', map $_->key, $_[0]->iter_newer->next('*') };
   for (
      [ [0,1,2,3,4], 3, 'c,d,e',     'c,d,e' ],
      [ [0,1,2],     1, 'c,d,e',     'c'     ],
      [ [4,3,2,1,0], 3, 'a,b,c',     'c,b,a' ],
      [ [3,2,1],     2, 'a,b,c,e',   'c,b'   ],
      [ [0,1],       5, 'a,b,c,d,e', 'a,b'   ],
   ) {
      my ($recent_idx, $limit, $want_keys, $want_recent)= @$_;
      my $t= Tree::RB::XS->new(kv => \@kv, recent => $recent_idx, recent_limit => $limit);
      is( $t->$keys,   $want_keys,   "recent=[@$recent_idx] limit=$limit: keys" );
      is( $t->$recent, $want_recent, "recent=[@$recent_idx] limit=$limit: recent list" );
      $t->_assert_structure;
   }
   # hashiter refers to the original indexes too
   my $t= Tree::RB::XS->new(kv => \@kv, recent => [0,1], recent_limit => 1, hashiter => 4);
   is( $t->$keys, 'b,c,d,e', 'hashiter: keys' );
   # (NEXTKEY continues from the restored hashiter position, as it would after a thaw)
   $t= Tree::RB::XS->new(kv => \@kv, recent => [0,1], recent_limit => 1, hashiter => 3);
   is( $t->NEXTKEY(undef), 'e', 'hashiter still on the same node' );
   # When the hashiter node is removed, it moves to the following node, and NEXTKEY returns that
   $t= Tree::RB::XS->new(kv => \@kv, recent => [0,1], recent_limit => 1, hashiter => 0);
   is( $t->NEXTKEY(undef), 'b', 'hashiter moved past the removed node' );
};

subtest kv_with_limit => sub {
   my @kv= map +($_ => $_), qw( a b c d e );
   my $t= Tree::RB::XS->new(kv => \@kv, track_recent => 1, recent_limit => 2);
   is( [ $t->keys ], [ 'd', 'e' ], 'newest 2 of kv kept' );
   $t= Tree::RB::XS->new(kv => \@kv, track_recent => 1, recent_limit => 0);
   is( [ $t->keys ], [ qw( a b c d e ) ], 'limit 0: nodes kept' );
   is( $t->recent_count, 0, 'limit 0: nodes not tracked' );
};

done_testing;
