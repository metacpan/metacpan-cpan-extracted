use strict;
use warnings;
use Test::More;
use RO::Crate::Entity;

# construction from named args
my $e = RO::Crate::Entity->new(id => 'x.txt', type => 'File', name => 'X');
is($e->id, 'x.txt', 'id accessor');
is($e->type, 'File', 'type scalar');
is_deeply([$e->types], ['File'], 'types list');
ok($e->has_type('File'), 'has_type');
is($e->get('name'), 'X', 'get property');

# property mutation
$e->set(description => 'hello');
is($e->get('description'), 'hello', 'set property');
ok($e->has_property('description'), 'has_property');
$e->set_default(description => 'other');
is($e->get('description'), 'hello', 'set_default does not clobber');
$e->set_default(keywords => 'genomics');
is($e->get('keywords'), 'genomics', 'set_default fills when absent');

# append coerces scalar -> list
$e->append(author => { '@id' => '#a' });
isnt(ref $e->get('author'), 'ARRAY', 'single append to absent property stays unwrapped');
$e->append(author => { '@id' => '#b' });
is(ref $e->get('author'), 'ARRAY', 'second append makes array');
is(scalar @{ $e->get('author') }, 2, 'two authors');

# array @type
my $m = RO::Crate::Entity->new(id => 'w', type => [ 'File', 'ComputationalWorkflow' ]);
is_deeply([$m->types], ['File', 'ComputationalWorkflow'], 'array @type preserved');
ok($m->has_type('ComputationalWorkflow'), 'has_type on array');

# unknown properties survive (source-of-truth is the raw hash)
my $raw = { '@id' => 'n', '@type' => 'Thing', weird => { deep => [1, 2] } };
my $w = RO::Crate::Entity->new(properties => $raw);
is_deeply($w->get('weird'), { deep => [1, 2] }, 'unknown nested property preserved');

# constructing from properties does not alias the caller's hash
$raw->{mutated} = 1;
ok(!$w->has_property('mutated'), 'entity holds its own copy of properties');

# auto id when none supplied
my $anon = RO::Crate::Entity->new(type => 'Thing');
like($anon->id, qr/^#/, 'anonymous entity gets a #-prefixed id');

done_testing;
