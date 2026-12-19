use strict;
use warnings;
use Test::More;
use JQ::Lite;

my $json = <<'JSON';
{
  "profile": {
    "name": "Alice",
    "age": 30,
    "password": "secret"
  }
}
JSON

my $jq = JQ::Lite->new;

my @result = $jq->run_query($json, '.profile | del("password")');

is_deeply(
    $result[0],
    {
        "name" => "Alice",
        "age" => 30
    },
    'deleted password field'
);

my @result_with_spaces = $jq->run_query($json, '.profile | del( "password" )');
is_deeply(
    $result_with_spaces[0],
    {
        "name" => "Alice",
        "age" => 30
    },
    'del() accepts whitespace around key argument'
);

my @result_single_quote = $jq->run_query($json, ".profile | del('password')");
is_deeply(
    $result_single_quote[0],
    {
        "name" => "Alice",
        "age" => 30
    },
    'del() accepts single-quoted key'
);

my @missing_key = $jq->run_query($json, '.profile | del("missing")');
is_deeply(
    $missing_key[0],
    {
        "name"     => "Alice",
        "age"      => 30,
        "password" => "secret",
    },
    'del() leaves object unchanged for missing key'
);

my @scalar_passthrough = $jq->run_query('{"value": 10}', '.value | del("anything")');
is($scalar_passthrough[0], 10, 'del() leaves non-object inputs untouched');

my $tokens = '{"token":"demo",".token":1,"port":80}';
is_deeply([$jq->run_query($tokens, 'del(.token) | .port = 443')],
    [{'.token'=>1,port=>443}], 'delete a dotted field before assignment');
is_deeply([$jq->run_query($tokens, 'del(".token")')],
    [{token=>'demo',port=>80}], 'literal leading dot is preserved');
is_deeply([$jq->run_query('{"a.b":1}', 'del(.["a.b"])')], [{}], 'quoted path key');
is_deeply([$jq->run_query('{"a":[{"token":1},{}]}','del(.a[0].token)')],
    [{a=>[{},{}]}], 'nested indexed deletion');
is_deeply([$jq->run_query('[1,2,3]','del(.[-1])')], [[1,2]], 'negative index');
is_deeply([$jq->run_query('{}','del(.missing.token)')], [{}], 'no autovivification');
is_deeply([$jq->run_query('{"a":{"b":1}}','del(.a.b), .a.b')], [{a=>{}},1], 'siblings retain original');
for my $bad ('del(.token[])', 'del(.token,.port)', 'del(.port.token)') {
    ok(!eval { $jq->run_query($tokens, $bad); 1 }, "$bad fails explicitly");
}
done_testing();
