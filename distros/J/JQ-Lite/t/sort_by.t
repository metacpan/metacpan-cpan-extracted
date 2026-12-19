use strict;
use warnings;
use Test::More;
use JQ::Lite;

my $json = <<'JSON';
{
  "users": [
    { "name": "Carol", "age": 25 },
    { "name": "Alice", "age": 30 },
    { "name": "Bob",   "age": 20 }
  ]
}
JSON

my $jq = JQ::Lite->new;

# Test sort_by(.age)
my @result = $jq->run_query($json, '.users | sort_by(.age) | map(.name)');

is_deeply(
    \@result,
    [['Bob', 'Carol', 'Alice']],
    'sort_by(.age) returns users sorted by age'
);

# Equal simple keys must retain their input order on the fast path.
my @ties = $jq->run_query(
    '[{"id":2,"name":"a"},{"id":1,"name":"b"},{"id":2,"name":"c"}]',
    'sort_by(.id) | map(.name)'
);
is_deeply(\@ties, [['b', 'a', 'c']], 'simple-field sort keeps ties stable');

# A row can itself be an array; legacy traversal projects its first matching field.
my @mixed = $jq->run_query(
    '[{"id":3},[{"id":2}],{"id":1}]', 'sort_by(.id)'
);
is_deeply(\@mixed, [[{id => 1}, [{id => 2}], {id => 3}]],
    'array rows still use legacy projection');

my @nested = $jq->run_query(
    '[{"a":{"id":3}},{"a":{"id":1}}]', 'sort_by(.a.id)'
);
is_deeply(\@nested, [[{a => {id => 1}}, {a => {id => 3}}]],
    'nested field still uses legacy projection');

done_testing();
