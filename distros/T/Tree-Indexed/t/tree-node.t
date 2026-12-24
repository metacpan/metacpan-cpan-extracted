use strict;
use warnings;
use Test::More;
use Scalar::Util qw(refaddr);
use Tree::Indexed::Data;
use Tree::Indexed::Simple;

for my $backend (qw(xs pp)) {
    my $t = Tree::Indexed::Data->new(backend => $backend, fields => [qw(name)]);
    my $a = $t->add_child($t->root);
    my $b = $t->add_child($a);

    is(refaddr($b->parent), refaddr($a), "$backend: same node, same object");
    $a->{note} = 'mine';
    is($b->parent->{note}, 'mine', "$backend: own keys are kept while the node is in use");
    $a->set_field(name => 'A');
    is($t->root->first_child->get_field('name'), 'A', "$backend: fields");
    is_deeply([ map { $t->root->$_ } qw(height width size) ], [ 2, 1, 3 ], "$backend: metrics");

    my $other = Tree::Indexed::Data->new(backend => $backend, fields => [qw(colour size)]);
    $other->root->set_field(colour => 'red');
    is($other->root->get_field('colour'), 'red', "$backend: fields are per tree");
    ok(!eval { $a->get_field('colour'); 1 }, "$backend: unknown field dies");

    # release: the row and its values are gone, the id is used again
    my $id = $b->id;
    $b->set_field(name => 'B');
    $t->release_node($b);
    undef $b;
    my $c = $t->add_child($a);
    is($c->id, $id, "$backend: released id is reused");
    is($c->get_field('name'), undef, "$backend: and starts empty");

    # a released node with children stays in place until they are gone
    my $d = $t->add_child($c);
    $t->release_node($c);
    is($d->depth, 3, "$backend: depth of a child survives its released parent");
}

# the view on an adapter node can read, but not change the structure
{
    my $s = Tree::Indexed::Simple->new('root');
    $s->addChild(Tree::Indexed::Simple->new('kid'));
    my $view = $s->getChild(0)->node;
    is($view->get_field('value'), 'kid', 'adapter node: value through Tree::Indexed::Node');
    is(refaddr($view->parent), refaddr($s->node), 'adapter node: navigation');
    ok(!eval { $view->add_child; 1 }, 'adapter node: structure is protected');
    like($@, qr/managed/, 'with a clear message');
}

done_testing;
