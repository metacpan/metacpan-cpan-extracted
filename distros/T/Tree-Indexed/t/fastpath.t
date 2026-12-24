use strict;
use warnings;
use Test::More;

# The shortcuts in addChild and traverse, compared with Tree::Simple, and
# Tree::Indexed preorder on both backends.

use Tree::Indexed;

# preorder
for my $backend (qw(xs pp)) {
    my $tree = Tree::Indexed->new(backend => $backend);
    is_deeply([ $tree->preorder(1) ], [1], "$backend: single node");
    srand 3;
    my @id = (1);
    push @id, $tree->add_child($id[ rand @id ]) for 1 .. 500;
    for my $start (@id[ 0, 1, 2, 17 ]) {
        my @expected;
        $tree->traverse($start, sub { push @expected, $_[0]; return });
        is_deeply([ $tree->preorder($start) ], \@expected, "$backend: preorder($start)");
    }
    ok(!eval { $tree->preorder(9999); 1 }, "$backend: unknown id");
    $tree->next_sibling($id[1], $id[1]);
    ok(!eval { $tree->preorder(1); 1 }, "$backend: a ring of links dies");
}

SKIP: {
    skip 'Tree::Simple 1.34 required as reference', 1
      unless eval { require Tree::Simple; Tree::Simple->VERSION(1.34); 1 };
    require Tree::Indexed::Simple;

    {
        package Reversed::Simple;
        our @ISA = ('Tree::Simple');
        sub getAllChildren {
            my @c = reverse $_[0]->Tree::Simple::getAllChildren;
            return wantarray ? @c : \@c;
        }
        package Reversed::Adapter;
        our @ISA = ('Tree::Indexed::Simple');
        sub getAllChildren {
            my @c = reverse $_[0]->Tree::Indexed::Simple::getAllChildren;
            return wantarray ? @c : \@c;
        }
    }

    # (Tree::Simple accepts this and then recurses until memory is used up)
    {
        my $root = Tree::Indexed::Simple->new('r');
        my $child = Tree::Indexed::Simple->new('c');
        $root->addChild($child);
        ok(!eval { $child->addChild($root); 1 }, 'addChild refuses a cycle');
        is_deeply([ $root->size, $child->getChildCount ], [ 2, 0 ], 'nothing changed');
    }

    my $run = sub {
        my ($class, $reversed) = @_;
        my @log;
        my %node = map { $_ => $class->new($_) } qw(r a b c d e);
        $node{r}->addChild($node{a})->addChild($node{b});
        $node{a}->addChild($node{c});
        $node{c}->addChild($node{d});

        push @log, $node{r}->getHeight, $node{r}->size, $node{d}->getDepth;

        my $walk = sub {
            my ($func) = @_;
            my $result = $node{r}->traverse($func, sub { push @log, "post " . $_[0]->getNodeValue });
            push @log, $result || 'done';
        };
        my $visit = sub { push @log, $_[0]->getNodeValue; return };
        $walk->($visit);
        $walk->(sub { $visit->(@_); return $_[0]->getNodeValue eq 'c' ? 'ABORT' : '' });
        # the function changes the tree while it is walked
        $walk->(sub {
            my ($n) = @_;
            $visit->($n);
            $n->addChild($class->new('new')) if $n->getNodeValue eq 'b' && $n->isLeaf;
            $node{r}->addChild($node{e}) if $n->getNodeValue eq 'a' && $node{e}->isRoot;
            return;
        });
        $walk->($visit);

        # a subclass with its own order of the children
        my $root = $reversed->new('root');
        $root->addChild($reversed->new($_)) for 1 .. 3;
        $root->traverse(sub { push @log, $_[0]->getNodeValue; return });
        # and one hanging below a plain node
        $node{d}->addChild($root);
        $walk->($visit);
        return \@log;
    };

    is_deeply(
        $run->('Tree::Indexed::Simple', 'Reversed::Adapter'),
        $run->('Tree::Simple', 'Reversed::Simple'),
        'addChild and traverse behave like Tree::Simple'
    );
}

done_testing;
