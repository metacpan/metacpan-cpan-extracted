use strict;
use warnings;
use Test::More;
use JSON::PP ();
use JQ::Lite;

my $jq = JQ::Lite->new;
my $json = JSON::PP->new;

# Each expected array represents the entire run_query result list.
# A missing key contributes a null; an empty iterator contributes nothing.
my $missing = '{"a":[{}]}';
my $empty   = '{"a":[]}';
my $mixed   = '{"a":[{},{"b":[10,20]},{"b":null},{"b":"xy"}]}';

for my $case (
    [$missing, '.a[].b[0:1]', '[null]'],
    [$missing, '[.a[].b[0:1]]', '[[null]]'],
    [$missing, '{x:.a[].b[0:1]}', '[{"x":null}]'],
    [$missing, '.a[].b[0:1] == null', '[true]'],
    [$missing, 'select(.a[].b[0:1] == null)', '[{"a":[{}]}]'],
    [$empty, '[.a[].b[0:1]]', '[[]]'],
    [$empty, '{x:.a[].b[0:1]}', '[]'],
    [$empty, '.a[].b[0:1] == null', '[]'],

    [$mixed, '[.a[].b[0:1]]', '[[null,[10],null,"x"]]'],
    [$mixed, '{x:.a[].b[0:1]}', '[{"x":null},{"x":[10]},{"x":null},{"x":"x"}]'],
    [$mixed, 'null == .a[].b[0:1]', '[true,false,true,false]'],
    [$mixed, 'false or .a[].b[0:1] == null', '[true,false,true,false]'],
    ['{"a":[{},{"b":"x"},{}]}', 'select(.a[].b[0:1] == null)',
        '[{"a":[{},{"b":"x"},{}]},{"a":[{},{"b":"x"},{}]}]'],

    ['{"a":3}', '[.a[]?.b[0:1]]', '[[]]'],
    ['{"a":[1,{}]}', '[.a[].b?[0:1]]', '[[null]]'],
    ['{"a":[{},{"b":42},{"b":"abc"}]}', '[.a[].b[0:1]?]', '[[null,"a"]]'],

    # Slice bounds precede traversal and evaluate against the original input.
    ['{"a":4}', '[.a[].b[empty:1]]', '[[]]'],
    [$missing, '[.a[].b[0:empty]]', '[[]]'],
    ['{"a":[{"b":"abc","end":1},{"b":[1,2,3]},{}],"end":2}',
        '[.a[].b[0:.end]]', '[["ab",[1,2],null]]'],
    ['{"a":["ab","cd"]}', '[.a[][0:(1,2)]]', '[["a","c","ab","cd"]]'],

    ['[null,[10,20],"ab"]', '[.[][0:1]]', '[[null,[10],"a"]]'],
    ['{"a":[[{}],[],[{"b":"xy"}]]}', '[.a[][].b[0:1]]', '[[null,"x"]]'],
    ['{"a":[{},{"b":"xy"}]}', '[.a [ ] .b [0:1]]', '[[null,"x"]]'],
    ['{"a":[{},{"b":"xyz"}],"key":"b"}', '[.a[][.key][0:1]]', '[[null,"x"]]'],
    ['{"a":[{},{"b.c":"abc"}]}', '[.a[]["b.c"][0:1]]', '[[null,"a"]]'],
    ['{"a":[{},{"b":[7,8]}]}', '[.a[].b[0:1][0]]', '[[null,7]]'],
    ['{"a":[{},{"b":"abc"}]}', '[.a[].b[0:2][1:2]]', '[[null,"b"]]'],

    # Iterator suffixes, grouped keys and empty selectors use the same path visitor.
    ['{"a":[{},{"b":[10,20]}]}', '[.a[0:2][].b[0:1]]', '[[null,[10]]]'],
    ['{"a":[{},{"b":[10,20]}]}', '[.a[0:2][].b]', '[[null,[10,20]]]'],
    [$mixed, '[.a[].b[0:1][]?]', '[[10]]'],
    [$mixed, '[.a[].b[0:1] .[ ]?]', '[[10]]'],
    [$mixed, '[.a[].b[0:1]?[]?]', '[[10]]'],
    ['{"a":[1,2]}', '[.a[0:0][]]', '[[]]'],
    ['{"a":[[[1,2],[3]],[],[[4]]]}', '[.a[0:3][][][]]', '[[1,2,3,4]]'],
    [$mixed, '[.a[] .[("b")][0:1]]', '[[null,[10],null,"x"]]'],
    ['{"a":[{},{"b(c)":"xy"}]}', '[.a[] [ (( "b(c)" )) ][0:1]]', '[[null,"x"]]'],
    ['{"ab":"foo"}', '.[("ab")][0:2]', '["fo"]'],
    ['{"a":[1,{}]}', '[.a[][("b")]?[0:1]]', '[[null]]'],
    ['{"a":[[],[[10]]]}', '[.a[][(0)][0:1]]', '[[null,[10]]]'],
    ['{"a":[{},{}]}', '[.a[][(empty)][0:1]]', '[[]]'],
    ['{"a":[[1],[2]]}', '[.a[0:2][][0]]', '[[1,2]]'],
    ['{"a":[{},{"b":42}]}', '{x:.a[:2][].b}', '[{"x":null},{"x":42}]'],
    ['{"a":[{},{"b":42}]}', '.a[:2][].b == null', '[true,false]'],
    ['{"a":{"one":{}}}', '[.a[].b[0:1]]', '[[null]]'],
    ['{"a":4}', '[.a[][empty][0:1]]', '[[]]'],
    ['{"a":[{"empty":"ab"},{}]}', '[.a[][("empty")][0:1]]', '[["a",null]]'],
) {
    my ($input, $filter, $expected) = @$case;
    is_deeply([$jq->run_query($input, $filter)], $json->decode($expected),
        "$filter on $input");
}

# Optionality applies only to the stage carrying the question mark.
for my $case (
    ['{"a":4}', '[.a[].b[0:1]?]', 'Cannot iterate over number'],
    ['{"a":[{"b":4}]}', '[.a[]?.b[0:1]]', 'Cannot slice number'],
    ['{"a":[4]}', '[.a[].b[0:1]?]', 'Cannot index number'],
    [$missing, '[.a[].b[0:1][]]', 'Cannot iterate over null'],
) {
    my ($input, $filter, $message) = @$case;
    eval { $jq->run_query($input, $filter) };
    my $error = $@;
    isa_ok($error, 'JQ::Lite::Error::Evaluation', "$filter on $input");
    like("$error", qr/\Q$message\E/, 'error identifies the failing step');
}

done_testing;
