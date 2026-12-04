#!/usr/bin/perl

use strict;
use warnings;
use diagnostics;

use Test::More;

# File       : GO-Node.t
# Author     : Gavin Sherlock
# Date Begun : March 9th 2002


# This file forms a set of tests for the GO::Node class

use GO::Node;

my $goid = "GO:0008150";
my $term = "biological_process";

my $node = GO::Node->new(goid => $goid,
			 term => $term);

# check that we're the right kind of object

isa_ok($node, "GO::Node");
is($node->lengthOfShortestPathToRoot, 0, 'A root has shortest path length zero');

# check the object implements all the methods in the API

my @methods = qw(addChildNodes addParentNodes addPathToRoot goid term
		 childNodes parentNodes pathsToRoot pathsToAncestor
		 ancestors lengthOfLongestPathToRoot
		 lengthOfShortestPathToRoot meanLengthOfPathsToRoot
		 isValid isAParentOf isAChildOf isAnAncestorOf
		 isADescendantOf isLeaf isRoot);

can_ok($node, @methods);

# now check attribute values

is($node->goid, $goid);

is($node->term, $term);

# now check we get an appropriate error thrown if we miss out a
# required argument

# leave out term

eval {

    $node = GO::Node->new(goid => $goid);

};

like($@, qr/did not provide a value for the 'term' argument/);

# leave out goid

eval {

    $node = GO::Node->new(term => $term);

};

like($@, qr/did not provide a value for the 'goid' argument/);

subtest 'An explicitly undefined field is rejected' => sub {
    eval { GO::Node->new(goid => undef, term => 'test') };
    like($@, qr/did not provide a value for the 'goid' argument/);
    eval { GO::Node->new(goid => 'GO:0000001', term => undef) };
    like($@, qr/did not provide a value for the 'term' argument/);
};

subtest 'Paths through a branching ontology' => sub {
    my $root = GO::Node->new(goid => 'GO:0000001', term => 'root');
    my $upper = GO::Node->new(goid => 'GO:0000002', term => 'upper');
    my $join = GO::Node->new(goid => 'GO:0000003', term => 'join');
    my $side = GO::Node->new(goid => 'GO:0000004', term => 'side');
    my $leaf = GO::Node->new(goid => 'GO:0000005', term => 'leaf');
    $root->addChildNodes($upper, $join);
    $upper->addParentNodes($root);
    $upper->addChildNodes($join);
    $join->addParentNodes($root, $upper);
    $join->addChildNodes($leaf, $side, $leaf);
    $side->addParentNodes($join);
    $side->addChildNodes($leaf);
    $leaf->addParentNodes($join, $side, $join);

    is($root->meanLengthOfPathsToRoot, 0, 'A root has average path length zero');
    ok($root->isRoot && !$root->isLeaf, 'The root has children and no parents');
    ok($leaf->isLeaf && !$leaf->isRoot, 'The leaf has parents and no children');
    is(scalar($join->childNodes), 2, 'Duplicate children are stored once');
    is(scalar($leaf->parentNodes), 2, 'Duplicate parents are stored once');
    ok(!$leaf->isADescendantOf($root), 'No ancestors are known before paths are added');

    $leaf->addPathToRoot($root, $upper, $join, $side);
    $leaf->addPathToRoot($root, $join);
    $leaf->addPathToRoot($root, $join, $side);
    $leaf->addPathToRoot($root, $upper, $join);
    ok($root->isAnAncestorOf($leaf), 'Adding paths refreshes the cached ancestors');
    is_deeply([sort map { $_->goid } $leaf->ancestors],
        [qw(GO:0000001 GO:0000002 GO:0000003 GO:0000004)], 'Each ancestor appears once');
    is($leaf->lengthOfShortestPathToRoot, 2, 'Shortest path length');
    is($leaf->lengthOfLongestPathToRoot, 4, 'Longest path length');
    is($leaf->meanLengthOfPathsToRoot, 3, 'Mean path length');
    my @paths = map { join ' ', map { $_->goid } @{$_} } $leaf->pathsToAncestor($join);
    is_deeply([sort @paths], ['GO:0000003', 'GO:0000003 GO:0000004'],
        'Paths to a shared ancestor are sliced and deduplicated');
    is_deeply([$root->pathsToAncestor($leaf)], [], 'A non-ancestor yields no paths');
    ok($leaf->isValid, 'The leaf has reciprocal parent relationships');
};

subtest 'Validation detects incomplete relationships' => sub {
    my $parent = GO::Node->new(goid => 'GO:0000001', term => 'parent');
    my $child = GO::Node->new(goid => 'GO:0000002', term => 'child');
    $parent->addChildNodes($child);
    ok(!$parent->isValid, 'A child must record its parent');
    $child->addPathToRoot($parent);
    ok(!$child->isValid, 'The end of a path must be registered as a parent');
    $child->addParentNodes($parent);
    ok($parent->isValid && $child->isValid, 'Recording the reciprocal links repairs validity');

    my $other = GO::Node->new(goid => 'GO:0000003', term => 'other');
    $child->addParentNodes($other);
    $child->addPathToRoot($other);
    ok(!$child->isValid, 'A path parent must also register the child');
};

done_testing();
