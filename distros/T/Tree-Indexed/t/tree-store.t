use strict;
use warnings;
use Test::More;
use Tree::Indexed::Data;

my $t = eval { Tree::Indexed::Data->new };
ok($t, 'new() works without custom fields') or diag $@;
ok($t->add_child($t->root), 'structure is usable');
ok(!eval { $t->root->set_field('name', 'x'); 1 }, 'field access without fields dies');
like($@, qr/set_custom_fields/, 'with a helpful message');

Tree::Indexed::Data::set_custom_fields('name');
$t->root->set_field('name', 'x');
is($t->root->get_field('name'), 'x', 'fields declared later work on an existing tree');
done_testing;
