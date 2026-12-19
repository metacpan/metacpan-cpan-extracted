use strict;
use warnings;
use Test::More;
use JSON::PP ();
use JQ::Lite;
use JQ::Lite::Error ();
use JQ::Lite::Util ();
use JQ::Lite::Parser ();
use JQ::Lite::Filters ();

my $jq = JQ::Lite->new;

subtest 'quoted paths retain nulls in constructors and resolve predicate keys' => sub {
    for my $path ('."a"', '.["a"]', '."a"?', '.["a"]?') {
        for my $input ('{}', 'null', '{"a":null}') {
            is_deeply([$jq->run_query($input, "[$path]")], [[undef]],
                "array keeps null: $input / $path");
            is_deeply([$jq->run_query($input, "{x:$path}")], [{ x => undef }],
                "object keeps null: $input / $path");
        }
        is_deeply([$jq->run_query('{"a":1}', "select($path == null)")], [],
            "existing numeric field is not null: $path");
        is_deeply([$jq->run_query('{"a":1}', "select($path == 1)")], [{ a => 1 }],
            "predicate resolves the real field: $path");
        is_deeply([$jq->run_query('{}', "select($path == null)")], [{}],
            "missing quoted field is null: $path");
        is_deeply([$jq->run_query('null', "select($path == null)")], [undef],
            "null root remains one null: $path");
    }
    is_deeply([$jq->run_query('{"a.b":2}', 'select(.["a.b"] == 2)')],
        [{ 'a.b' => 2 }], 'quoted key period remains literal');
    is_deeply([$jq->run_query('{"a":{"b":2}}', 'select(."a"."b" == 2)')],
        [{ a => { b => 2 } }], 'nested quoted predicate');
};


# A bracketed predicate is not a missing string key. Dispatch the same
# scoped paths as ordinary lookups before a null comparison.
subtest 'unquoted bracket selectors resolve real predicate values' => sub {
    my $input = '{"a":[1],"i":0}';
    for my $path ('.a[-1]', '.a[ 0 ]', '.a[.i]', '.a[0]') {
        is_deeply([$jq->run_query($input, "select($path == null)")],
            [], "existing indexed value is not null: $path");
        is_deeply([$jq->run_query($input, "select($path == 1)")],
            [{a => [1], i => 0}], "numeric selector resolves 1: $path");
    }
    is_deeply([$jq->run_query('{"a":[{}]}',
        'select(.a[0].b == null)')], [{a => [{}]}],
        'missing indexed field is one null');
    is_deeply([$jq->run_query('{"a":[{"b":2}]}',
        'select(.a[0].b == null)')], [],
        'indexed existing field is not a missing null');
    is_deeply([$jq->run_query('{"a":[]}',
        'select(.a[].b == null)')], [],
        'empty iterator does not fabricate a null predicate value');
};


# Promotion review: a missing/null named slice is one JSON null in
# comparison operands, just as in constructors. An empty array slice is
# an array value and a genuinely empty iterator is still no output.
subtest 'named slice comparisons retain null without inventing streams' => sub {
    for my $input ('{}', 'null', '{"a":null}') {
        is_deeply([$jq->run_query($input, '.a[0:1] == null')],
            [JSON::PP::true], "missing/null slice equals null: $input");
        is_deeply([$jq->run_query($input, '.a[0:1] != 0')],
            [JSON::PP::true], "missing/null slice differs from 0: $input");
        is_deeply([$jq->run_query($input, 'null == .a[0:1]')],
            [JSON::PP::true], "RHS missing/null slice equals null: $input");
        my $expected = JSON::PP->new->allow_nonref->decode($input);
        is_deeply([$jq->run_query($input, 'select(.a[0:1] == null)')],
            [$expected], "select keeps null-valued named slice: $input");
    }

    is_deeply([$jq->run_query('{"a":{}}', '.a.b[0:1] == null')],
        [JSON::PP::true], 'nested missing named slice is null');
    is_deeply([$jq->run_query('{"a":{"b":null}}', '.a.b[0:1] == null')],
        [JSON::PP::true], 'nested explicit null slice is null');
    is_deeply([$jq->run_query('{}', '.a[:1] == null')],
        [JSON::PP::true], 'missing named slice with omitted start');
    is_deeply([$jq->run_query('{}', '.a[0:] == null')],
        [JSON::PP::true], 'missing named slice with omitted end');
    is_deeply([$jq->run_query('{"a":[]}', '.a[0:1] == null')],
        [JSON::PP::false], 'existing empty array slice is not null');
    is_deeply([$jq->run_query('{"a":[]}', '.a[0:1] == []')],
        [JSON::PP::true], 'existing empty array slice equals empty array');
    is_deeply([$jq->run_query('{"a":[3,4]}', '.a[0:1] == [3]')],
        [JSON::PP::true], 'existing array slice comparison unchanged');
    is_deeply([$jq->run_query('{"a":[]}', '.a[] == null')],
        [], 'empty iterator comparison remains zero results');
    is_deeply([$jq->run_query('{"a":[]}', 'select(.a[] == null)')],
        [], 'empty iterator predicate does not invent null');
    # A computed bound can itself be an empty stream: neither plain
    # comparison nor select() may reinterpret it as a missing-field null.
    for my $input ('{}', '{"a":[1,2]}') {
        for my $slice ('.a[empty:1]', '.a[0:empty]') {
            is_deeply([$jq->run_query($input, "$slice == null")], [],
                "computed empty slice bound gives no comparison: $input / $slice");
            is_deeply([$jq->run_query($input, "select($slice == null)")], [],
                "computed empty slice bound gives no selection: $input / $slice");
        }
    }
};


# Main-target Codex review: nonliteral bracket arrays used as comparison
# operands must be evaluated as filters rather than legacy index paths.
subtest 'array constructor comparison operands retain their values' => sub {
    my @cases = (
        ['{"a":1}', '[.a] == [1]', JSON::PP::true],
        ['{"a":1}', '[.a] == [.a]', JSON::PP::true],
        ['{"a":1}', '[.a] != [2]', JSON::PP::true],
        ['{"a":1}', '[.a] == []', JSON::PP::false],
        ['{"a":1}', 'null == [.a]', JSON::PP::false],
        ['{"a":1}', '[.a] == [.b]', JSON::PP::false],
        ['{"a":1,"b":2}', '[.a, .b] == [1, 2]', JSON::PP::true],
        ['{"a":null}', '[.a] == [null]', JSON::PP::true],
        ['{}', '[.a] == [.a]', JSON::PP::true],
        ['{}', '["literal"] == ["literal"]', JSON::PP::true],
        ['{}', '[1] == [1]', JSON::PP::true],
    );
    for my $case (@cases) {
        my ($input, $filter, $expected) = @$case;
        is_deeply([$jq->run_query($input, $filter)], [$expected],
            "comparison array constructor: $filter on $input");
    }
};

# Root slice on JSON null is one null result, including in constructors.
# The empty-bound variant must stay an empty stream, not a synthesized null.
subtest 'null root slice constructors retain null and empty streams' => sub {
    for my $slice ('.[0:1]', '.[:1]', '.[0:]', '.[1:1]') {
        is_deeply([$jq->run_query('null', "[$slice]")], [[undef]],
            "root slice array constructor: $slice");
        is_deeply([$jq->run_query('null', "{x:$slice}")], [{x => undef}],
            "root slice object constructor: $slice");
    }
    is_deeply([$jq->run_query('null', '[.[0:empty]]')], [[]],
        'empty upper-bound stream makes empty array constructor');
    is_deeply([$jq->run_query('null', '{x:.[empty:1]}')], [],
        'empty lower-bound stream makes no object constructor');
    is_deeply([$jq->run_query('[]', '[.[0:1]]')], [[[]]],
        'existing empty array root slice stays an empty array value');
    is_deeply([$jq->run_query('null', '.[0:1] == null')],
        [JSON::PP::true], 'direct null root slice comparison remains true');
    # Named slices with computed `empty` bounds also retain zero results
    # when their source is absent, an explicit null, or the root is null.
    for my $input ('null', '{}', '{"a":null}') {
        for my $slice ('.a[empty:1]', '.a[0:empty]') {
            is_deeply([$jq->run_query($input, "[$slice]")], [[]],
                "named computed empty bound in array: $input / $slice");
            is_deeply([$jq->run_query($input, "{x:$slice}")], [],
                "named computed empty bound in object: $input / $slice");
        }
    }
};

# Codex follow-up: a literal JSON null slice bound is a value, not
# the zero-output stream from the filter `empty`. Preserve both named
# missing-field and root-null slice values inside constructors.
subtest 'null-valued slice bounds remain values in constructors' => sub {
    for my $input ('null', '{}', '{"a":null}') {
        for my $bounds ('null:1', '0:null', 'null:null') {
            my $slice = ".a[$bounds]";
            is_deeply([$jq->run_query($input, "[$slice]")], [[undef]],
                "named null bound in array constructor: $input / $slice");
            is_deeply([$jq->run_query($input, "{x:$slice}")], [{x => undef}],
                "named null bound in object constructor: $input / $slice");
        }
    }
    my @present = (
        ['null:1', [1]],
        ['0:null', [1,2]],
        ['null:null', [1,2]],
    );
    for my $case (@present) {
        my ($bounds, $expected) = @$case;
        my $slice = ".a[$bounds]";
        is_deeply([$jq->run_query('{"a":[1,2]}', "[$slice]")],
            [[$expected]], "present named null bound array: $slice");
        is_deeply([$jq->run_query('{"a":[1,2]}', "{x:$slice}")],
            [{x => $expected}], "present named null bound object: $slice");
    }
    for my $bounds ('null:1', '0:null', 'null:null') {
        my $slice = ".[$bounds]";
        is_deeply([$jq->run_query('null', "[$slice]")], [[undef]],
            "root-null slice bound in array constructor: $slice");
        is_deeply([$jq->run_query('null', "{x:$slice}")], [{x => undef}],
            "root-null slice bound in object constructor: $slice");
    }
    for my $case (@present) {
        my ($bounds, $expected) = @$case;
        my $slice = ".[$bounds]";
        is_deeply([$jq->run_query('[1,2]', "[$slice]")], [[$expected]],
            "present root null bound array: $slice");
        is_deeply([$jq->run_query('[1,2]', "{x:$slice}")], [{x => $expected}],
            "present root null bound object: $slice");
    }
};

# A numeric slice bound is still a value when written using JSON
# fractional, signed, or scientific notation. On null/missing sources it
# must not be mistaken for the empty output stream of the filter 'empty'.
subtest 'numeric literal slice spellings preserve value streams' => sub {
    my @cases = (
        ['0e0:1', [1]],
        ['2E+0:3', [3]],
        ['-1:2', []],
        ['0.5:2', [1,2]],
        ['1e-1:2', [1,2]],
    );
    for my $case (@cases) {
        my ($bounds, $expected) = @$case;
        my $named = ".a[$bounds]";
        my $root = ".[$bounds]";
        for my $input ('null', '{}', '{"a":null}') {
            is_deeply([$jq->run_query($input, "[$named]")], [[undef]],
                "named numeric spelling in null array: $input / $named");
            is_deeply([$jq->run_query($input, "{x:$named}")], [{x => undef}],
                "named numeric spelling in null object: $input / $named");
        }
        is_deeply([$jq->run_query('{"a":[1,2,3]}', "[$named]")],
            [[$expected]], "named numeric spelling present array: $named");
        is_deeply([$jq->run_query('{"a":[1,2,3]}', "{x:$named}")],
            [{x => $expected}], "named numeric spelling present object: $named");
        is_deeply([$jq->run_query('null', "[$root]")], [[undef]],
            "root numeric spelling null array: $root");
        is_deeply([$jq->run_query('null', "{x:$root}")], [{x => undef}],
            "root numeric spelling null object: $root");
        is_deeply([$jq->run_query('[1,2,3]', "[$root]")],
            [[$expected]], "root numeric spelling present array: $root");
        is_deeply([$jq->run_query('[1,2,3]', "{x:$root}")],
            [{x => $expected}], "root numeric spelling present object: $root");
    }
};

# jq uses floor for a fractional array slice start and ceil for its end.
# This differs from the legacy slice() builtin, whose rounding is unchanged.
subtest 'fractional slice upper bounds use jq rounding' => sub {
    my @cases = (
        ['0:1.5', [1,2]],
        ['0:1e-1', [1]],
        ['1.5:2.5', [2,3]],
        ['-2.5:-0.5', [1,2,3]],
        ['2.2:2.4', [3]],
        ['0:0.1', [1]],
        ['0:1.0', [1]],
        ['-1.5:-0.5', [2,3]],
    );
    for my $case (@cases) {
        my ($bounds, $expected) = @$case;
        for my $form ('.a', '.') {
            my $input = $form eq '.' ? '[1,2,3]' : '{"a":[1,2,3]}';
            my $slice = "$form\[$bounds]";
            is_deeply([$jq->run_query($input, "[$slice]")], [[$expected]],
                "fractional upper bound in array: $slice");
            is_deeply([$jq->run_query($input, "{x:$slice}")], [{x => $expected}],
                "fractional upper bound in object: $slice");
        }
    }
};

# Bracket-bound filters evaluate to streams. Parenthesized expressions
# returning null/number are not the zero-output stream emitted by empty.
subtest 'computed slice bounds distinguish null values from empty' => sub {
    for my $input ('null', '{}', '{"a":null}') {
        for my $bounds ('(null):1', '(0):1', '((null)):1',
                        '(1+1):3', 'null:(1+0)') {
            my $slice = ".a[$bounds]";
            is_deeply([$jq->run_query($input, "[$slice]")], [[undef]],
                "computed value bound in array: $input / $slice");
            is_deeply([$jq->run_query($input, "{x:$slice}")], [{x => undef}],
                "computed value bound in object: $input / $slice");
        }
        my $empty = '.a[(empty):1]';
        is_deeply([$jq->run_query($input, "[$empty]")], [[]],
            "computed empty bound in array: $input");
        is_deeply([$jq->run_query($input, "{x:$empty}")], [],
            "computed empty bound in object: $input");
    }
    my @present = (
        ['(null):1', [1]],
        ['(0):1', [1]],
        ['(1+1):3', [3]],
        ['(empty):1', undef],
        ['(.i):2', [2]],
    );
    for my $case (@present) {
        my ($bounds, $expected) = @$case;
        my $slice = ".a[$bounds]";
        my $array = [$jq->run_query('{"a":[1,2,3],"i":1}', "[$slice]")];
        my $object = [$jq->run_query('{"a":[1,2,3],"i":1}', "{x:$slice}")];
        is_deeply($array, defined($expected) ? [[$expected]] : [[]],
            "computed bound on populated array: $slice");
        is_deeply($object, defined($expected) ? [{x => $expected}] : [],
            "computed bound on populated object: $slice");
    }
    for my $bounds ('(null):1', '(0):1', '(empty):1') {
        my $slice = ".[$bounds]";
        my $emits = $bounds !~ /empty/;
        is_deeply([$jq->run_query('null', "[$slice]")],
            $emits ? [[undef]] : [[]],
            "computed root bound on null in array: $slice");
        is_deeply([$jq->run_query('null', "{x:$slice}")],
            $emits ? [{x => undef}] : [],
            "computed root bound on null in object: $slice");
    }
};

# Computed bounds retain every value of comma/arithmetic streams and do
# not evaluate an end bound after the start yields an empty stream.
subtest 'computed arithmetic slice bounds preserve jq streams' => sub {
    my @cases = (
        ['{"a":[1,2,3]}', '[.a[((0,1)+1):3]]', [[[2,3],[3]]]],
        ['{"a":[1,2,3]}', '[.a[(empty+1):3]]', [[]]],
        ['{"a":[1,2,3]}', '[.a[0:(1,2)]]', [[[1],[1,2]]]],
        ['{"a":[1,2,3]}', '{x:.a[(0,1):3]}',
            [{x => [1,2,3]}, {x => [2,3]}]],
        ['null', '[.a[((0,1)+1):3]]', [[undef,undef]]],
        ['{}', '[.a[((0,1)+1):3]]', [[undef,undef]]],
        ['[1,2,3]', '[.[(empty):(1/0)]]', [[]]],
        ['[1,2,3]', '{x:.[(empty):(1/0)]}', []],
        ['{"a":[1,2,3]}', '[.a[(empty):(1/0)]]', [[]]],
        ['[1,2,3]', '[.[0:(1,2)]]', [[[1],[1,2]]]],
        ['{"a":[1,2,3]}', '[.a[(1+1):3]]', [[[3]]]],
        ['{"a":[1,2,3]}', '{x:.a[(empty+1):3]}', []],
        ['{"a":[1,2,3],"b":[7,8,9]}',
            '{x:.a[(0,1):3],y:.b[(0,1):3]}',
            [
                {x => [1,2,3], y => [7,8,9]},
                {x => [1,2,3], y => [8,9]},
                {x => [2,3], y => [7,8,9]},
                {x => [2,3], y => [8,9]},
            ]],
        ['{"a":[1,2,3]}', '{x:.a[(0,1):3],y:empty}', []],
    );
    for my $case (@cases) {
        my ($input, $filter, $expected) = @$case;
        is_deeply([$jq->run_query($input, $filter)], $expected,
            "computed-bound stream parity: $filter on $input");
    }
};

sub results {
    my ($json, $filter) = @_;
    return [ $jq->run_query($json, $filter) ];
}

sub runtime_error {
    my ($json, $filter, $fragment, $label) = @_;
    my $ok = eval { $jq->run_query($json, $filter); 1 };
    my $err = $@;
    ok(!$ok, "$label: fails");
    if (!$ok) {
        isa_ok($err, 'JQ::Lite::Error::Evaluation',
            "$label: structured evaluation error");
        like("$err", qr/\Q$fragment\E/, "$label: failing strict stage");
    }
}

subtest 'strict root dot-quoted fields' => sub {
    is_deeply(results('{"a.b":7}', '."a.b"'), [7],
        'dot in name is literal');
    is_deeply(results('{"full name":"Ada"}', '."full name"'), ['Ada'],
        'space in root name');
    is_deeply(results('{"":8}', '.""'), [8],
        'empty quoted field name');
    is_deeply(results('{"]":9}', '."]"'), [9],
        'bracket-shaped character stays a string key');
    is_deeply(results('{"[0]":10}', '."[0]"'), [10],
        'numeric bracket text stays a string key');
    is_deeply(results('{"a+b":11}', '."a+b"'), [11],
        'plus sign not arithmetic');
    is_deeply(results('{"a-b":12}', '."a-b"'), [12],
        'minus sign not arithmetic');
    is_deeply(results('{"a/b":13}', '."a/b"'), [13],
        'slash sign not arithmetic');
    is_deeply(results('{"a|=b":14}', '."a|=b"'), [14],
        'update assignment marker not an update');
    is_deeply(results('{"a,b":15}', '."a,b"'), [15],
        'comma inside key not a sequence');
    is_deeply(results('{"a\\"b":16}', '."a\\"b"'), [16],
        'escaped quote is decoded');
    is_deeply(results('{"a\\\\b":17}', '."a\\\\b"'), [17],
        'escaped backslash is decoded');
    is_deeply(results('{"a.b":18}', '."a\\u002eb"'), [18],
        'Unicode escape is decoded to dot');
    is_deeply(results('{}', '."a.b"'), [undef],
        'missing root key emits one null');
    is_deeply(results('null', '."a.b"'), [undef],
        'null input emits one null');
    is_deeply(results('{"a.b":false}', '."a.b"'),
        [JSON::PP::false], 'false member remains false');
    runtime_error('7', '."a.b"',
        'Cannot index number with string "a.b"',
        'numeric input rejected by strict named stage');
    runtime_error('true', '."a.b"',
        'Cannot index boolean with string "a.b"',
        'boolean input rejected');
    runtime_error('"abc"', '."a.b"',
        'Cannot index string with string "a.b"',
        'string input rejected');
    runtime_error('[]', '."a.b"',
        'Cannot index array with string "a.b"',
        'array input rejected');
};

subtest 'strict dot-quoted fields in composite paths' => sub {
    is_deeply(results('{"obj":{"a.b":{"name":"A"}}}',
        '.obj."a.b".name'), ['A'],
        'special quoted middle field');
    is_deeply(results('{"obj":{"a.b":{"full name":"Ada"}}}',
        '.obj."a.b"."full name"'), ['Ada'],
        'two consecutive strict dot-quoted fields');
    is_deeply(results('{"outer":{"a.b":7}}',
        '."outer"."a.b"'), [7],
        'strict quoted root and quoted suffix');
    is_deeply(results('{"a.b":{"name":"A"}}',
        '."a.b".name'), ['A'],
        'strict unquoted suffix');
    is_deeply(results('{"obj":{"a.b":[10,20]}}',
        '.obj."a.b"[1]'), [20],
        'strict numeric index after dot-quoted key');
    is_deeply(results('{"obj":{"a.b":[10,20]}}',
        '.obj."a.b"[-1]'), [20],
        'negative index after dot-quoted key');
    is_deeply(results('{"obj":{"a.b":null}}',
        '.obj."a.b".name'), [undef],
        'null through subsequent strict field');
    is_deeply(results('{"obj":{}}', '.obj."a.b".name'),
        [undef], 'missing field through strict suffix');
    is_deeply(results('{}', '.obj."a.b".name'),
        [undef], 'missing strict prefix yields null');
    runtime_error('{"obj":7}', '.obj."a.b".name',
        'Cannot index number with string "a.b"',
        'bad quoted target fails');
    runtime_error('7', '.obj."a.b".name',
        'Cannot index number with string "obj"',
        'strict earlier unquoted field still errors');
    runtime_error('{"obj":{"a.b":7}}', '.obj."a.b".name',
        'Cannot index number with string "name"',
        'strict later unquoted field still errors');
    is_deeply(results('{"obj":{"a.b":7}}', '.obj."a.b".name?'),
        [], 'later optional field skips scalar target');
    is_deeply(results('{"obj":{"a.b":7}}',
        '.obj."a.b", .obj["a.b"]'), [7,7],
        'dot and bracket quoted alternatives preserve order');
    is_deeply(results('{"obj":{"a.b":7}}',
        '.obj."a.b" | . + 1'), [8],
        'piped result from strict dot-quoted field');
};

subtest 'bare string literal must not become field access' => sub {
    is_deeply(results('{"a.b":7}', '"a.b"'), ['a.b'],
        'bare JSON quoted text remains a literal');
    is_deeply(results('7', '"a.b"'), ['a.b'],
        'string literal independent of input type');
    is_deeply(results('{"a":7}', '"a"'), ['a'],
        'bare short string literal is not a field lookup');
    is_deeply(results('{"a.b":7}', '["a.b"]'), [['a.b']],
        'bare bracket array constructor stays an array');
    is_deeply(results('{"a.b":7}', '."a.b"'), [7],
        'adding root dot changes literal to lookup');
    is_deeply(results('{"a.b":7}', '.["a.b"]'), [7],
        'bracket-quoted field still works');
};

subtest 'parser and dispatch boundaries' => sub {
    is_deeply(JQ::Lite::Util::_parse_v3_literal_iterator_path(
        '."a.b"'), [['field','a.b']],
        'rooted strict dot-quoted parser recognition');
    ok(!defined(JQ::Lite::Util::_parse_v3_literal_iterator_path(
        '"a.b"')), 'unrooted JSON literal is not a scoped path');
    is_deeply(JQ::Lite::Util::_parse_v3_literal_iterator_path(
        '.obj."a.b"'), [['field','obj'],['field','a.b']],
        'strict quoted suffix in full path');
    is_deeply(JQ::Lite::Util::_parse_v3_literal_iterator_path(
        '.obj."a.b".name'),
        [['field','obj'],['field','a.b'],['field','name']],
        'strict suffix after dot-quoted step');
    is_deeply([JQ::Lite::Parser::parse_query('."a.b"')],
        ['."a.b"'], 'parser keeps leading dot for strict quoted root');
    is_deeply([JQ::Lite::Parser::parse_query('"a.b"')],
        ['"a.b"'], 'bare quoted string stays literal');
    is_deeply(JQ::Lite::Util::_parse_v3_literal_iterator_path(
        '.obj["a.b"]'),
        [['field','obj'],['field','a.b']],
        'prior strict bracket-quoted parsing unchanged');
    ok(!defined(JQ::Lite::Util::_parse_v3_literal_iterator_path(
        '.obj.name')), 'strict unquoted path remains outside scope');
    is_deeply(JQ::Lite::Util::_parse_v3_literal_iterator_path(
        '.obj[1]'), [['field','obj'],['index',1]],
        'strict positive path now uses scoped visitor');
    my @unused;
    ok(!JQ::Lite::Filters::apply($jq, '."a.b"',
        [{'a.b' => 7}], \@unused),
        'strict root dot-quoted field bypasses legacy filter shortcuts');
    is_deeply(results('{"a b":2}', '."a b"'), [2],
        'previous dot-quoted field access unchanged');
    is_deeply(results('{"items":[{"a.b":7}]}',
        '.items[]."a.b"'), [7],
        'previous quoted iterator path unchanged');
};


# Codex review: computed addition bounds evaluate RHS first and preserve
# its stream-major order, including errors on reachable RHS expressions.
subtest 'slice-bound addition follows jq RHS-first stream order' => sub {
    my $input = '{"a":[0,1,2]}';
    is_deeply([$jq->run_query($input, '[.a[((0,1)+(0,2)):3]]')],
        [[[0,1,2], [1,2], [2], []]],
        'both operands emit values in right-major order');
    is_deeply([$jq->run_query($input, '{x:.a[((0,1)+(0,2)):3]}')],
        [
            {x => [0,1,2]}, {x => [1,2]},
            {x => [2]}, {x => []},
        ], 'right-major order retained in object constructor');
    is_deeply([$jq->run_query($input, '[.a[((1/0)+empty):3]]')],
        [[]], 'empty RHS suppresses evaluation of throwing LHS');
    runtime_error($input, '[.a[(empty+(1/0)):3]]',
        'Division by zero', 'throwing RHS evaluated before empty LHS');
};

# A fractional index cannot turn a bad opposite bound (including a
# numeric-looking JSON string) into an accepted numeric index.
subtest 'fractional slices validate both index types' => sub {
    my $input = '{"a":[0,1,2]}';
    # The legacy slice() path throws a plain Perl runtime error, whereas
    # strict quoted-field lookup wraps JQ::Lite::Error::Evaluation.
    # Preserve the slice error contract rather than changing production API.
    my $slice_error = sub {
        my ($filter, $fragment, $label) = @_;
        my $ok = eval { $jq->run_query($input, $filter); 1 };
        my $error = $@;
        ok(!$ok, "$label: fails");
        like("$error", qr/\Q$fragment\E/, "$label: numeric validation");
    };
    $slice_error->('[.a[5e-1:"x"]]',
        'slice(): length must be numeric', 'invalid end after fractional start');
    $slice_error->('{x:.a[5e-1:"x"]}',
        'slice(): length must be numeric', 'object constructor validates end');
    $slice_error->('[.a["0.5":2]]',
        'slice(): start must be numeric', 'numeric-looking string start rejected');
    $slice_error->('[.a[0.5:"2"]]',
        'slice(): length must be numeric', 'numeric-looking string end rejected');
    is_deeply([$jq->run_query($input, '[.a[0.5:2]]')],
        [[[0,1]]], 'valid fractional bounds still round as before');
};


# jq pipe binds after comma: each preceding bound value must flow through
# every following pipe stage. In particular, empty suppresses them all.
subtest 'computed slice-bound pipelines consume complete comma streams' => sub {
    my $input = '{"a":[0,1,2]}';
    my @cases = (
        ['[.a[(0,1 | empty):3]]', [[]]],
        ['{x:.a[(0,1 | empty):3]}', []],
        ['[.a[(0,1 | .+1):3]]', [[[1,2],[2]]]],
        ['{x:.a[(0,1 | .+1):3]}', [{x => [1,2]}, {x => [2]}]],
        ['[.a[(0,1 | empty,2):3]]', [[[2],[2]]]],
        ['[.a[(0,1 | .+1 | .+1):3]]', [[[2],[]]]],
        ['[.a[(0,1 | (empty,2)):3]]', [[[2],[2]]]],
    );
    for my $case (@cases) {
        my ($filter, $expected) = @$case;
        is_deeply([$jq->run_query($input, $filter)], $expected,
            "slice-bound pipeline: $filter");
    }
    is_deeply([$jq->run_query('{}', '[.a[(0,1 | empty):3]]')],
        [[]], 'missing named slice still respects empty pipeline');
    is_deeply([$jq->run_query('null', '[.[(0,1 | empty):3]]')],
        [[]], 'null root slice still respects empty pipeline');
};


# A pipeline must finish each input's downstream stages before evaluating
# the next input. Both error precedence and observable output order matter.
subtest 'computed slice pipelines are depth-first across stages' => sub {
    my $input = '{"a":[0,1,2]}';
    is_deeply([$jq->run_query($input, 'try [.a[(0,"x" | .+1 | 1/0):3]] catch contains("zero")')],
        [JSON::PP::true], 'first source reaches division before next input addition');
    is_deeply([$jq->run_query($input, 'try {x:.a[(0,"x" | .+1 | 1/0):3]} catch contains("zero")')],
        [JSON::PP::true], 'object constructor observes same early error');
    is_deeply([$jq->run_query($input, 'try [.a[(0,(1/0) | "x"+1):3]] catch contains("zero")')],
        [JSON::PP::false], 'later upstream division must not preempt first downstream type error');
    is_deeply([$jq->run_query($input, 'try [.a[(0,(1/0) | "x"+1):3]] catch contains("string")')],
        [JSON::PP::true], 'first downstream type error is handled');
    is_deeply([$jq->run_query($input, 'try [.a[(0,"x" | .+1 | 1/0):3]] catch contains("string")')],
        [JSON::PP::false], 'first downstream division preempts later input');
    is_deeply([$jq->run_query($input, '[.a[(0,1 | (.+1,.+2) | (.+0,.+1)):3]]')],
        [[[1,2],[2],[2],[],[2],[],[],[]]], 'nested alternatives preserve depth-first output order');
};


# Bound streams must feed their outputs into slice application immediately.
# A bad first index must beat a later start/end division under try/catch.
subtest 'computed slices apply bound pairs before reading later values' => sub {
    my $input = '{"a":[0,1,2]}';
    is_deeply([$jq->run_query($input, 'try [.a[("x",1/0):3]] catch contains("zero")')],
        [JSON::PP::false], 'start type failure precedes next start expression');
    is_deeply([$jq->run_query($input, 'try [.a[0:("x",1/0)]] catch contains("zero")')],
        [JSON::PP::false], 'end type failure precedes next end expression');
    is_deeply([$jq->run_query($input, 'try {x:.a[("x",1/0):3]} catch contains("zero")')],
        [JSON::PP::false], 'object constructor start ordering');
    is_deeply([$jq->run_query($input, 'try {x:.a[0:("x",1/0)]} catch contains("zero")')],
        [JSON::PP::false], 'object constructor end ordering');
    is_deeply([$jq->run_query($input, 'try [.a[(0,"x",1/0):3]] catch contains("zero")')],
        [JSON::PP::false], 'successful slice before failing start');
    is_deeply([$jq->run_query($input, 'try [.a[0:(0,"x",1/0)]] catch contains("zero")')],
        [JSON::PP::false], 'successful slice before failing end');
    is_deeply([$jq->run_query($input, '[.a[(0,1):(1,2)]]')],
        [[[0],[0,1],[],[1]]], 'start-major end-minor Cartesian ordering');
    is_deeply([$jq->run_query($input, '[.a[(0,1):empty]]')],
        [[]], 'end empty still emits no slices');
    is_deeply([$jq->run_query($input, '[.a[empty:(1/0)]]')],
        [[]], 'start empty still avoids evaluating end');
};



# Conditional branch streams must be consumed in lockstep with slice
# application; otherwise a later error incorrectly wins under try/catch.
subtest 'computed conditional bound streams emit before later errors' => sub {
    my $input = '{"a":[0,1,2]}';
    is_deeply([$jq->run_query($input, 'try [.a[(if true then ("x",1/0) else 0 end):3]] catch contains("zero")')],
        [JSON::PP::false], 'conditional start first type error beats later division');
    is_deeply([$jq->run_query($input, 'try [.a[0:(if true then ("x",1/0) else 3 end)]] catch contains("zero")')],
        [JSON::PP::false], 'conditional end first type error beats later division');
    is_deeply([$jq->run_query($input, 'try {x:.a[(if true then ("x",1/0) else 0 end):3]} catch contains("zero")')],
        [JSON::PP::false], 'conditional object start short circuits');
    is_deeply([$jq->run_query($input, 'try {x:.a[0:(if true then ("x",1/0) else 3 end)]} catch contains("zero")')],
        [JSON::PP::false], 'conditional object end short circuits');
    is_deeply([$jq->run_query($input, '[.a[(if true then (0,1) else 2 end):3]]')],
        [[[0,1,2],[1,2]]], 'then branch emits every start');
    is_deeply([$jq->run_query($input, '[.a[(if false then 0 else (1,2) end):3]]')],
        [[[1,2],[2]]], 'else branch emits every start');
    is_deeply([$jq->run_query($input, '[.a[(if true then (if false then 0 else (1,2) end) else 0 end):3]]')],
        [[[1,2],[2]]], 'nested conditional branches retain streams');
    is_deeply([$jq->run_query($input, '[.a[(if false then 0 elif true then (1,2) else 0 end):3]]')],
        [[[1,2],[2]]], 'elif conditional emits streams');
    is_deeply([$jq->run_query($input, 'try [.a[(if true then (0,"x",1/0) else 2 end):3]] catch contains("zero")')],
        [JSON::PP::false], 'valid initial slice followed by invalid index');
    is_deeply([$jq->run_query($input, '[.a[((if true then (0,1) else 2 end) | .+1):3]]')],
        [[[1,2],[2]]], 'conditional stream flows to downstream pipeline');
    is_deeply([$jq->run_query($input, '[.a[(if (true,false) then (0,1) else 2 end):3]]')],
        [[[0,1,2],[1,2],[2]]], 'each condition value selects branch independently');
    is_deeply([$jq->run_query($input, '[.a[(if empty then 0 else 2 end):3]]')],
        [[]], 'empty condition does not evaluate else');
};


# A streamed conditional test must retain jq operator precedence: '+' binds
# inside comparisons, and comparisons bind inside boolean and/or. Preserve
# both value results and their use as slice bounds (start and end).
subtest 'conditional bound comparisons keep arithmetic precedence' => sub {
    my $input = '{"a":[0,1,2]}';
    my @cases = (
        ['[.a[(if (1+1 == 2) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'eq-start'],
        ['[.a[0:(if (1+1 == 2) then 2 else 1 end)]]', '[[[0,1]]]', 'eq-end'],
        ['{x:.a[(if (1+1 == 2) then 0 else 1 end):3]}', '[{"x":[0,1,2]}]', 'eq-object-start'],
        ['[.a[(if (1+1 != 2) then 0 else 1 end):3]]', '[[[1,2]]]', 'ne-false-start'],
        ['[.a[(if (1+1 <= 2 and 2+2 == 4) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'compound-and'],
        ['[.a[(if (1+1 > 2 or 3+1 == 4) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'compound-or'],
        ['[.a[(if (1+1 == 3 or 1+2 == 3) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'compound-or-second'],
        ['[.a[(if (1+1 == 2 and 2+2 < 5) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'compound-and-second'],
        ['[.a[(if (1+1 == 2) then (0,1) else 2 end):3]]', '[[[0,1,2],[1,2]]]', 'eq-then-stream'],
        ['[.a[(if (1+1 == 2) then (if (3+1 == 4) then 1 else 2 end) else 0 end):3]]', '[[[1,2]]]', 'eq-nested-if'],
        ['[.a[(if (3-1 >= 2) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'ge-subtract'],
        ['[.a[(if (2+2 > 4) then 0 else 1 end):3]]', '[[[1,2]]]', 'gt-false'],
    );
    for my $case (@cases) {
        my ($filter, $expected_json, $label) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "comparison precedence: $label");
    }
};

# The alternative operator binds outside boolean or/and in slice-bound
# conditionals. A false/null/empty left stream triggers its RHS once,
# while valid values and first-error ordering are preserved.
subtest 'computed slice alternatives respect boolean precedence' => sub {
    my $input = '{"a":[0,1,2]}';
    my @cases = (
        ['[.a[(if (empty or true // false) then 0 else 1 end):3]]', '[[[1,2]]]', 'or-empty-fallback'],
        ['[.a[(if (empty and true // false) then 0 else 1 end):3]]', '[[[1,2]]]', 'and-empty-fallback'],
        ['[.a[0:(if (empty or true // false) then 2 else 1 end)]]', '[[[0]]]', 'end-empty-fallback'],
        ['{x:.a[(if (empty or true // false) then 0 else 1 end):3]}', '[{"x":[1,2]}]', 'object-empty-fallback'],
        ['[.a[(if (true and false // true) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'and-false-fallback'],
        ['[.a[(if (false or false // true) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'or-false-fallback'],
        ['[.a[(if (false or true // false) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'or-true-no-fallback'],
        ['[.a[(if (null or true // 0) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'or-null-left'],
        ['[.a[(if (false // true or false) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'nested-bool-fallback'],
        ['[.a[((null,1) // 0):3]]', '[[[1,2]]]', 'null-and-value-stream'],
        ['[.a[((null,false) // 1):3]]', '[[[1,2]]]', 'only-false-null-stream'],
        ['[.a[(empty // 1 // 0):3]]', '[[[1,2]]]', 'nested-alternatives'],
        ['[.a[(0 // 2):3]]', '[[[0,1,2]]]', 'zero-valid'],
        ['[.a[(if ((null // true) and true) then 0 else 1 end):3]]', '[[[0,1,2]]]', 'inner-fallback-before-and'],
        ['[.a[(if ("a//b" == "a//b") then 0 else 1 end):3]]', '[[[0,1,2]]]', 'quoted-slashes'],
        ['[.a[(if (true, false // true) then 0 else 1 end):3]]', '[[[0,1,2],[0,1,2]]]', 'comma-with-fallback'],
        ['[.a[(if (empty or true // false) then (0,1) else 2 end):3]]', '[[[2]]]', 'multiple-if-values'],
        ['[.a[(if (empty and true // false) then 0 else 1 end):(if (empty or true // false) then 3 else 2 end)]]', '[[[1]]]', 'start-and-end-bools'],
        ['try [.a[(("x",1/0) // 0):3]] catch contains("zero")', '[false]', 'first-invalid-before-division'],
        ['try [.a[((null,"x",1/0) // 0):3]] catch contains("zero")', '[false]', 'null-first-invalid-before-division'],
    );
    for my $case (@cases) {
        my ($filter, $expected_json, $label) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "alternative precedence: $label");
    }
};


# Main-target review: complete computed slices are filter streams even when
# arithmetic appears in their bound expressions; preserve empty/multi-output.
subtest 'computed slice filters keep all emitted values' => sub {
    my @cases = (
        ['[0,1,2]', '.[(0+0):(empty)]', '[]'],
        ['[0,1,2]', '.[(0+0):(1,2)]', '[[0],[0,1]]'],
        ['{"a":[0,1,2]}', '.a[(0+0):(1,2)]', '[[0],[0,1]]'],
        ['[0,1,2]', '.[(0+0):(1,2)] | length', '[1,2]'],
        ['[0,1,2]', '.[(empty):1]', '[]'],
        ['[0,1,2]', '.[(0+0):1]', '[[0]]'],
    );
    for my $case (@cases) {
        my ($input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "computed slice stream: $input / $filter");
    }
};

# Fractional and parenthesized bounds in comparison operands must use the
# same null-aware value route as constructor slices, never legacy traversal.
subtest 'comparison slices preserve null and zero-output bounds' => sub {
    my @cases = (
        ['{}', '.a[0.5:1] == null', '[true]'],
        ['{}', '.a[(0):1] == null', '[true]'],
        ['null', '.a[0.5:1] == null', '[true]'],
        ['{"a":null}', '.a[(0):1] == null', '[true]'],
        ['{"a":[0,1,2]}', '.a[0.5:1] == null', '[false]'],
        ['{}', '.a[(empty):1] == null', '[]'],
        ['{}', '.a[0:(empty)] == null', '[]'],
        ['{}', 'null == .a[(0):1]', '[true]'],
        ['{}', 'select(.a[(0):1] == null)', '[{}]'],
        ['{}', 'select(.a[0.5:1] == null)', '[{}]'],
        ['{}', 'select(.a[(empty):1] == null)', '[]'],
        ['{}', 'select(.a[0:(empty)] == null)', '[]'],
        ['{"a":[0,1,2]}', '.a[(0):(1,2)] == [0]', '[true,false]'],
    );
    for my $case (@cases) {
        my ($input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "null-aware comparison slice: $input / $filter");
    }
};


# Main-target Codex follow-up: optional slices preserve null-valued
# constructor members; fallback precedence and nested control-flow bounds
# retain jq 1.7's empty/null/false stream distinctions.
subtest 'optional slice (main-target regressions)' => sub {
    my @cases = (
        ['{}', '[.a[0:1]?]', '[[null]]'],
        ['{}', '{x:.a[0:1]?}', '[{"x":null}]'],
        ['null', '[.a[0:1]?]', '[[null]]'],
        ['null', '{x:.a[0:1]?}', '[{"x":null}]'],
        ['{"a":null}', '[.a[0:1]?]', '[[null]]'],
        ['{"a":2}', '[.a[0:1]?]', '[[]]'],
        ['{"a":"abcdef"}', '[.a[1:3]?]', '[["bc"]]'],
        ['{"a":"123"}', '[.a[0:1]?]', '[["1"]]'],
        ['{"a":false}', '[.a[0:1]?]', '[[]]'],
        ['{"a":{}}', '[.a[0:1]?]', '[[]]'],
        ['0', '[.[0:1]?]', '[[]]'],
        ['"hello"', '[.[1:3]?]', '[["el"]]'],
        ['{"a":"abcdef"}', '[.a[(0+1):(2+1)]?]', '[["bc"]]'],
        ['{"a":"abcdef"}', '[.a[(1,2):4]?]', '[["bcd","cd"]]'],
        ['{"a":"abcdef"}', '[.a[1.2:3.4]?]', '[["bcd"]]'],
        ['{"a":"abcdef"}', '[.a[-3:-1]?]', '[["de"]]'],
        ['{"a":"abcdef"}', '[.a[empty:3]?]', '[[]]'],
        ['{"a":[1,2]}', '[.a[0:1]?]', '[[[1]]]'],
        ['{}', '[.a[empty:1]?]', '[[]]'],
        ['{}', '{x:.a[empty:1]?}', '[]'],
        ['null', '[.[0:1]?]', '[[null]]'],
        ['{}', '[.a[(0):1]?]', '[[null]]'],
        ['{}', '[.a[0.5:1]?]', '[[null]]'],
        ['{}', '[.a[(empty):1]?]', '[[]]'],
    );
    for my $case (@cases) {
        my ($input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "optional-slice / $filter on $input");
    }
};

subtest 'fallback comparison (main-target regressions)' => sub {
    my @cases = (
        ['{"a":false}', '[.a == null // false]', '[[false]]'],
        ['{"a":false}', '{x:(.a == null // false)}', '[{"x":false}]'],
        ['{"a":null}', '[.a == null // false]', '[[true]]'],
        ['{"a":false}', '[.a == null // true]', '[[true]]'],
        ['{"a":false}', '[.a == false // null]', '[[true]]'],
        ['{"a":false}', '[.a == null // (1,2)]', '[[1,2]]'],
        ['{"a":null}', '[.a == null // (1,2)]', '[[true]]'],
        ['{"a":false}', '{x:(.a == null // true)}', '[{"x":true}]'],
    );
    for my $case (@cases) {
        my ($input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "fallback-comparison / $filter on $input");
    }
};

subtest 'nested control slice (main-target regressions)' => sub {
    my @cases = (
        ['{"a":null}', 'select(.a[(if true then 0 else 1 end):(empty)] == null)', '[]'],
        ['{}', 'select(.a[(if true then 0 else 1 end):1] == null)', '[{}]'],
        ['{"a":null}', '[.a[(if true then 0 else 1 end):(empty)] == null]', '[[]]'],
        ['{"a":null}', 'select(.a[(if true then 0 else 1 end):null] == null)', '[{"a":null}]'],
        ['{"a":null}', 'select(.a[(if true then 0 else 1 end):(0,empty)] == null)', '[{"a":null}]'],
    );
    for my $case (@cases) {
        my ($input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "nested-control-slice / $filter on $input");
    }
};


# Optional '?' suppresses each invalid slice application, not errors from
# computing its bounds. Earlier successful outputs survive later bad bounds.
subtest 'optional bound stream error and order' => sub {
    my @cases = (
        ['{"a":[1,2]}', '[.a[(0,"x"):1]?]', '[[[1]]]'],
        ['{"a":[1,2]}', '[.a[(0,1,"x",2):2]?]', '[[[1,2],[2],[]]]'],
        ['{"a":[1,2]}', '[.a[0:(1,"x",2)]?]', '[[[1],[1,2]]]'],
        ['{"a":2}', '[.a[(0,"x"):1]?]', '[[]]'],
    );
    for my $case (@cases) {
        my ($input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "per-bound optional application: $filter on $input");
    }

    for my $input ('{"a":[1,2]}', '{"a":2}') {
        my $threw = !eval {
            $jq->run_query($input, '[.a[(1+"x"):1]?]');
            1;
        };
        ok($threw, "optional must propagate invalid bound addition: $input");
    }
};


# Exact-head main-target follow-up: reject boolean array bounds per
# optional application and preserve conditional comparison fallback streams.
subtest 'boolean optional bounds and conditional fallback review' => sub {
    my @cases = (
        ['boolean-start-dropped', '{"a":[1,2]}', '[.a[false:1.2]?]', '[[]]'],
        ['boolean-true-dropped', '{"a":[1,2]}', '[.a[true:2]?]', '[[]]'],
        ['boolean-end-dropped', '{"a":[1,2]}', '[.a[0:false]?]', '[[]]'],
        ['boolean-start-mixed', '{"a":[1,2]}', '[.a[(false,0):1.2]?]', '[[[1,2]]]'],
        ['boolean-end-mixed', '{"a":[1,2]}', '[.a[0:(false,1)]?]', '[[[1]]]'],
        ['conditional-right-null', '{"a":false}', '[.a == null // if true then .a else null end == null]', '[[false]]'],
        ['conditional-fallback-skipped', '{"a":null}', '[.a == null // if true then .a else null end == null]', '[[true]]'],
        ['conditional-right-object', '{"a":false}', '{x:(.a == null // if true then .a else null end == null)}', '[{"x":false}]'],
        ['conditional-right-comparison', '{"a":false}', '[.a == null // null == if true then .a else null end]', '[[false]]'],
        ['conditional-right-multivalue', '{"a":false}', '[.a == null // if true then 0 else 1 end == (0,1)]', '[[true,false]]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter on $input");
    }
};


# Codex exact-head follow-up: null sources ignore invalid bound types,
# while full if bodies retain internal fallback/comma operators.
subtest 'null optional slices and conditional body precedence' => sub {
    my @cases = (
        ['null-boolean-start', '{"a":null}', '[.a[false:1]?]', '[[null]]'],
        ['null-string-start', '{"a":null}', '[.a["x":1]?]', '[[null]]'],
        ['null-string-end', '{"a":null}', '[.a[0:"x"]?]', '[[null]]'],
        ['null-booleans-both', '{"a":null}', '[.a[true:false]?]', '[[null]]'],
        ['conditional-body-fallback', '{"a":false}', '[.a == null // if true then false // 1 else null end == null]', '[[false]]'],
        ['conditional-nested-fallback', '{"a":false}', '[.a == null // if true then if true then false // 1 else null end else null end == null]', '[[false]]'],
        ['conditional-body-comma', '{"a":false}', '[.a == null // if true then (1,2) else null end == null]', '[[false,false]]'],
        ['conditional-body-fallback-object', '{"a":false}', '{x:(.a == null // if true then false // 1 else null end == null)}', '[{"x":false}]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected),
            "$name: $filter");
    }
};


# Full conditional comparisons bind before a subsequent outer fallback.
subtest 'conditional comparison outer fallback precedence' => sub {
    my @cases = (
        ['outer-true', '[.a[(if (if true then 1 else null end == null // true) then 0 else 1 end):2]]', '[[[0,1]]]'],
        ['outer-unused', '[.a[(if (if true then null else 1 end == null // false) then 0 else 1 end):2]]', '[[[0,1]]]'],
        ['inner-body', '[.a[(if (if true then false // 1 else null end == null // true) then 0 else 1 end):2]]', '[[[0,1]]]'],
        ['parenthesized-rhs', '[.a[(if (if true then 1 else null end == (null // true)) then 0 else 1 end):2]]', '[[[1]]]'],
        ['outer-multivalue', '[.a[(if true then 1 else null end == null // (0,1)):2]]', '[[[0,1],[1]]]'],
        ['outer-false', '[.a[(if (if true then 1 else null end == null // false) then 0 else 1 end):2]]', '[[[1]]]'],
    );
    for my $case (@cases) {
        my ($name, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query('{"a":[0,1,2]}', $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};


# A RHS complete if keeps its internal //; a trailing // after its end
# still belongs to the outer comparison fallback.
subtest 'RHS conditional fallback scope' => sub {
    my @cases = (
        ['rhs-conditional-body', '[.a == null // if true then 1 else null end == if true then false // null else null end]', '[false]'],
        ['rhs-conditional-body-object', '{x:(.a == null // if true then 1 else null end == if true then false // null else null end)}', '{"x":false}'],
        ['rhs-conditional-body-number', '[.a == null // if true then 1 else null end == if true then false // 42 else null end]', '[false]'],
        ['rhs-conditional-body-parenthesized', '[.a == null // if true then 1 else null end == if true then (false // null) else null end]', '[false]'],
        ['rhs-conditional-outer-fallback', '[.a == null // if true then 1 else null end == if true then false // null else null end // true]', '[true]'],
        ['rhs-conditional-outer-multivalue', '[.a == null // if true then 1 else null end == if true then false // null else null end // (1,2)]', '[1,2]'],
        ['rhs-conditional-nested', '[.a == null // if true then 1 else null end == if true then if true then false // null else null end else null end]', '[false]'],
    );
    for my $case (@cases) {
        my ($name, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query('{"a":false}', $filter)],
            [JSON::PP->new->decode($expected_json)],
            "$name: $filter");
    }
};

# Independent main-target review: optional slice dispatch must not
# scalarize bound streams; quoted field slices retain null constructor values.
subtest 'optional slice dispatch and quoted slice regressions' => sub {
    my @cases = (
        ['optional-empty-stream', '[0,1,2]', '.[(0+0):(empty)]?', '[]'],
        ['optional-multi-stream', '[0,1,2]', '.[(0+0):(1,2)]?', '[[0],[0,1]]'],
        ['optional-comparison-null', '{}', '.a[0:1]? == null', '[true]'],
        ['optional-select-null', '{}', 'select(.a[0:1]? == null)', '[{}]'],
        ['optional-root-null', 'null', '.[0:1]? == null', '[true]'],
        ['quoted-missing-array', '{}', '[."a"[0:1]]', '[[null]]'],
        ['quoted-missing-object', '{}', '{x:."a"[0:1]}', '[{"x":null}]'],
        ['quoted-null-root', 'null', '[."a"[0:1]]', '[[null]]'],
        ['quoted-null-source', '{"a":null}', '[."a"[0:1]]', '[[null]]'],
        ['quoted-array-source', '{"a":[1,2]}', '[."a"[0:1]]', '[[[1]]]'],
        ['quoted-string-source', '{"a":"abcd"}', '[."a"[1:3]]', '[["bc"]]'],
        ['quoted-optional-invalid', '{"a":2}', '[."a"[0:1]?]', '[[]]'],
        ['quoted-root-filter', '{"a":[1,2]}', '."a"[0:1]', '[[1]]'],
        ['quoted-hyphen', '{"a-b":[1,2]}', '[."a-b"[0:1]]', '[[[1]]]'],
        ['quoted-hyphen-null', '{"a-b":null}', '{x:."a-b"[0:1]}', '[{"x":null}]'],
        ['quoted-optional-array', '{"a":[1,2]}', '[."a"[0:1]?]', '[[[1]]]'],
        ['quoted-comparison-null', '{}', '."a"[0:1] == null', '[true]'],
        ['quoted-optional-comparison', '{}', '."a"[0:1]? == null', '[true]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};

# Quoted fields with computed bounds are outside the literal-only
# correction. Do not enter the unquoted optional-slice parser: it cannot
# extract that source and previously emitted uninitialized warnings.
subtest 'quoted computed slice dispatch is warning-free' => sub {
    my @filters = (
        '[."a"[0:(empty)]?]',
        '[."a"[(0,1):2]?]',
        '."a"[0:(empty)]?',
    );
    for my $filter (@filters) {
        my @warnings;
        my $ok;
        {
            local $SIG{__WARN__} = sub { push @warnings, @_ };
            $ok = eval {
                $jq->run_query('{"a":[0,1,2]}', $filter);
                1;
            };
        }
        ok($ok, "quoted computed expression does not die: $filter");
        is_deeply(\@warnings, [], "no uninitialized warnings: $filter");
    }
};


# Full main-target review at f60620b: keep outer // precedence and
# distinguish null from empty bound streams on quoted/compound slices.
subtest 'main-target slice comparison followups' => sub {
    my @cases = (
        ['boolean-computed-present', '{"a":[1,2]}', 'false or .a[.s:.e] == null', '[false]'],
        ['boolean-computed-select', '{"a":[1,2]}', 'select(false or .a[.s:.e] == null)', '[]'],
        ['boolean-computed-missing', '{}', 'false or .a[.s:.e] == null', '[true]'],
        ['direct-fallback-empty', '{}', '.a[0:empty] == null // false', '[false]'],
        ['direct-fallback-null', '{}', '.a[0:1] == null // false', '[true]'],
        ['constructor-fallback-empty', '{}', '[.a[0:empty] == null // false]', '[[false]]'],
        ['computed-quoted-null', '{}', '[."a"[(0):1]]', '[[null]]'],
        ['computed-quoted-comparison', '{}', '."a"[(0):1] == null', '[true]'],
        ['computed-quoted-empty', '{}', '."a"[(0+0):(empty)]', '[]'],
        ['computed-quoted-optional-empty', '{}', '."a"[(0+0):(empty)]?', '[]'],
        ['computed-quoted-multi', '{"a":[0,1,2]}', '."a"[(0+0):(1,2)]', '[[0],[0,1]]'],
        ['computed-quoted-constructor-multi', '{"a":[0,1,2]}', '[."a"[(0+0):(1,2)]]', '[[[0],[0,1]]]'],
        ['bracket-quoted-null-array', 'null', '[.["a"][0:1]]', '[[null]]'],
        ['bracket-quoted-null-object', 'null', '{x:.["a"][0:1]}', '[{"x":null}]'],
        ['bracket-quoted-computed', '{}', '.["a"][(0):1] == null', '[true]'],
        ['bracket-quoted-string', '{"a":"abcd"}', '[.["a"][1:3]]', '[["bc"]]'],
        ['chain-missing-field', '{}', '[.a[0:1].b]', '[[null]]'],
        ['chain-object-field', '{}', '{x:.a[0:1].b}', '[{"x":null}]'],
        ['chain-missing-index', '{}', '[.a[0:1][0]]', '[[null]]'],
        ['chain-object-index', '{}', '{x:.a[0:1][0]}', '[{"x":null}]'],
        ['chain-existing-index', '{"a":[1,2]}', '[.a[0:1][0]]', '[[1]]'],
        ['chain-empty-bound', '{"a":[1,2]}', '[.a[(empty):1][0]]', '[[]]'],
        ['chain-root-null', 'null', '[.[0:1].b]', '[[null]]']
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};

# Quoted optional slices must reject boolean bounds for array/string
# sources, while null sources keep their null result. Validate both jq
# quoted selector spellings and mixed boolean/numeric bound streams.
subtest 'quoted optional slice bound types' => sub {
    my @cases = (
        ['dot-bool-upper', '{"a":[0,1,2]}', '[."a"[0:true]?]', '[[]]'],
        ['bracket-bool-upper', '{"a":[0,1,2]}', '[.["a"][0:true]?]', '[[]]'],
        ['dot-bool-lower', '{"a":[0,1,2]}', '[."a"[true:1]?]', '[[]]'],
        ['bracket-bool-lower', '{"a":[0,1,2]}', '[.["a"][true:1]?]', '[[]]'],
        ['dot-mixed-end', '{"a":[0,1,2]}', '[."a"[0:(true,1)]?]', '[[[0]]]'],
        ['dot-mixed-start', '{"a":[0,1,2]}', '[."a"[(true,0):1]?]', '[[[0]]]'],
        ['dot-null-invalid-bound', '{"a":null}', '[."a"[0:true]?]', '[[null]]'],
        ['bracket-null-invalid-bound', '{"a":null}', '[.["a"][0:true]?]', '[[null]]'],
        ['dot-string-invalid-bound', '{"a":"abcd"}', '[."a"[0:true]?]', '[[]]'],
        ['dot-mixed-direct', '{"a":[0,1,2]}', '."a"[0:(true,1)]?', '[[0]]']
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};

# Full main-target review on 51ba219b: pipeline precedence, filter RHS
# predicates and null-aware nested/suffix slice streams. Expected outputs
# are independently compared with jq 1.7 (including zero results).
subtest 'main-target pipeline and nested slice followups' => sub {
    my @cases = (
        ['try-comma-pipe', 'null', 'try (1,2 | . + 10)', '[11,12]'],
        ['try-comma-empty', 'null', 'try (1,2 | empty)', '[]'],
        ['try-parenthesized-head', 'null', 'try ((1,2) | . + 10)', '[11,12]'],
        ['try-outer-alt', 'null', 'try (1,2 | . + 10), 3', '[11,12,3]'],
        ['update-select', '{"a":0}', '.a |= (1,2 | select(. == 2))', '[{"a":2}]'],
        ['update-plus', '{"a":0}', '.a |= (1,2 | . + 10)', '[{"a":11}]'],
        ['update-empty', '{"a":0}', '.a |= (1,2 | empty)', '[{}]'],
        ['update-direct', '{"a":0}', '.a |= (1,2)', '[{"a":1}]'],
        ['select-missing-ne', '{}', 'select(.a != .b)', '[]'],
        ['select-null-ne', '{"a":null,"b":null}', 'select(.a != .b)', '[]'],
        ['select-empty-ne', '{}', 'select(.a != empty)', '[]'],
        ['select-null-eq', '{"a":null,"b":null}', 'select(.a == .b)', '[{"a":null,"b":null}]'],
        ['select-empty-eq', '{}', 'select(.a == empty)', '[]'],
        ['nested-source-array', '{}', '[.a[0][0:1]]', '[[null]]'],
        ['nested-source-object', '{}', '{x:.a[0][0:1]}', '[{"x":null}]'],
        ['nested-bound-array', '{}', '[.a[.s[0]:1]]', '[[null]]'],
        ['nested-bound-object', '{}', '{x:.a[.s[0]:1]}', '[{"x":null}]'],
        ['nested-source-existing', '{"a":[[1,2],[3]]}', '[.a[0][0:1]]', '[[[1]]]'],
        ['nested-bound-existing', '{"a":[0,1,2],"s":[1]}', '[.a[.s[0]:1]]', '[[[]]]'],
        ['nested-bound-empty', '{"a":[0,1,2]}', '[.a[.s[0]:empty]]', '[[]]'],
        ['chain-long-field', '{}', '[.a[0:1].b.c]', '[[null]]'],
        ['chain-long-index', '{}', '[.a[0:1][0].b]', '[[null]]'],
        ['chain-obj-field', '{}', '{x:.a[0:1].b.c}', '[{"x":null}]'],
        ['chain-obj-index', '{}', '{x:.a[0:1][0].b}', '[{"x":null}]'],
        ['chain-comp-field', '{}', '.a[0:1].b == null', '[true]'],
        ['chain-comp-index', '{}', '.a[0:1][0] == null', '[true]'],
        ['chain-comp-long', '{}', '.a[0:1].b.c == null', '[true]'],
        ['chain-comp-empty', '{}', '.a[(empty):1].b == null', '[]'],
        ['chain-select', '{}', 'select(.a[0:1].b == null)', '[{}]']
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};


# PR #942 Codex full review P2 followups at 6f42712: try tail output
# before errors, strict nested source/suffix type errors and whitespace-aware
# numeric source indexing. These examples are checked with jq 1.7.
subtest 'main-target strict slice and try tail review followups' => sub {
    my @ok_cases = (
        ['try-tail-completed', 'null', 'try (1,empty | .,1/0) catch "ERR"', '[1,"ERR"]'],
        ['try-tail-many', 'null', 'try (1,2 | .,1/0) catch "ERR"', '[1,"ERR"]'],
        ['try-tail-nonerror', 'null', 'try (1,empty | .,2,3) catch "ERR"', '[1,2,3]'],
        ['try-tail-chain', 'null', 'try (1,empty | .,1/0 | .+10) catch "ERR"', '[11,"ERR"]'],
        ['indexed-whitespace-null', 'null', '[.a[ 0 ][0:.s[0]]]', '[[null]]'],
        ['indexed-whitespace-missing', '{}', '[.a[ 0 ][0:1]]', '[[null]]'],
        ['indexed-whitespace-array', '{"a":[[1,2]]}', '[.a[ 0 ][0:1]]', '[[[1]]]'],
        ['indexed-source-optional-object', '{"a":[{}]}', '[.a[0][0:1]?]', '[[]]'],
        ['indexed-source-optional-number', '{"a":[2]}', '[.a[0][0:1]?]', '[[]]'],
        ['suffix-strict-valid', '{"a":[[{"b":4}]]}', '[.a[0:1][0][0].b]', '[[4]]'],
        ['suffix-strict-null', '{}', '[.a[0:1][0][0]]', '[[null]]']
    );
    for my $case (@ok_cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
    my @error_cases = (
        ['indexed-source-object', '{"a":[{}]}', '[.a[0][0:1]]'],
        ['indexed-source-number', '{"a":[2]}', '[.a[0][0:1]]'],
        ['indexed-source-whitespace-invalid', '{"a":[{}]}', '[.a[ 0 ][0:1]]'],
        ['suffix-index-invalid', '{"a":[0,1]}', '[.a[0:1][0][0]]'],
        ['suffix-field-invalid', '{"a":[0,1]}', '[.a[0:1][0].b]']
    );
    for my $case (@error_cases) {
        my ($name, $input, $filter) = @$case;
        my $ok = eval { $jq->run_query($input, $filter); 1 };
        ok(!$ok, "$name: strict slice/index rejects invalid type");
    }
};

# Full Codex review on 208339a: jq considers only false and null falsy,
# and rejects nonnumeric computed slice bounds before strict suffix reads.
# Expected values/errors were checked against local jq 1.7.
subtest 'streamed select truthiness and strict slice-chain bounds' => sub {
    my @ok_cases = (
        ['select-zero-fallback', '{}', 'select(.a != .b // 0)', '[{}]'],
        ['select-empty-string-fallback', '{}', 'select(.a != .b // "")', '[{}]'],
        ['select-empty-array-fallback', '{}', 'select(.a != .b // [])', '[{}]'],
        ['select-false-fallback', '{}', 'select(.a != .b // false)', '[]'],
        ['select-null-fallback', '{}', 'select(.a != .b // null)', '[]'],
        ['select-empty-rhs-zero-fallback', '{}', 'select(.a != empty // 0)', '[{}]'],
        ['select-bare-zero', '{}', 'select(0)', '[{}]'],
        ['select-bare-empty-string', '{}', 'select("")', '[{}]'],
        ['select-bare-empty-array', '{}', 'select([])', '[{}]'],
        ['select-bare-false', '{}', 'select(false)', '[]'],
        ['select-null-fields-zero-fallback', '{"a":null,"b":null}', 'select(.a != .b // 0)', '[{"a":null,"b":null}]'],
        ['chain-boolean-bound-null', '{"a":null}', '[.a[0:true][0][0]]', '[[null]]'],
        ['chain-boolean-bound-missing', '{}', '[.a[0:true][0][0]]', '[[null]]'],
        ['chain-boolean-optional-skip', '{"a":[[0,1,2]]}', '[.a[0:true]?[0][0]]', '[[]]']
    );
    for my $case (@ok_cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
    my @error_cases = (
        ['chain-boolean-upper', '{"a":[[0,1,2]]}', '[.a[0:true][0][0]]'],
        ['chain-boolean-lower', '{"a":[[0,1,2]]}', '[.a[true:1][0][0]]'],
        ['chain-multivalue-first-boolean', '{"a":[[0,1,2]]}', '[.a[0:(true,1)][0][0]]'],
        ['chain-comparison-boolean', '{"a":[[0,1,2]]}', '.a[0:true][0] == null'],
        ['chain-constructor-boolean', '{"a":[[0,1,2]]}', '{x:.a[0:true][0]}'],
        ['chain-string-bound', '{"a":[[0,1,2]]}', '.a[0:"1"][0]']
    );
    for my $case (@error_cases) {
        my ($name, $input, $filter) = @$case;
        my $ok = eval { $jq->run_query($input, $filter); 1 };
        ok(!$ok, "$name: invalid slice bound raises an error");
    }
};


# PR #942 exact-head review followup: indexed slice sources must retain
# the established start/length error categories, not a generic bound error.
subtest 'indexed-source slice bound error categories' => sub {
    my $input = '{"a":[[1,2]]}';
    my @cases = (
        ['start-string', '[.a[0]["1":1]]', 'slice(): start must be numeric'],
        ['end-string', '[.a[0][0:"1"]]', 'slice(): length must be numeric'],
        ['start-boolean', '[.a[0][true:1]]', 'slice(): start must be numeric'],
        ['end-boolean', '[.a[0][0:true]]', 'slice(): length must be numeric']
    );
    for my $case (@cases) {
        my ($name, $filter, $expected) = @$case;
        my $ok = eval { $jq->run_query($input, $filter); 1 };
        my $error = $@;
        ok(!$ok, "$name: invalid indexed-source slice bound fails");
        if (!$ok) {
            isa_ok($error, 'JQ::Lite::Error::Evaluation',
                "$name: typed evaluation error");
            like("$error", qr/\Q$expected\E/,
                "$name: preserves legacy bound error category");
        }
    }
};

# PR #932 full main-target review: an indexed named-field slice must
# preserve its complete bound stream in comparisons and top-level filters.
# The value helper already handles these forms inside constructors.
subtest 'indexed-source slices preserve null and computed streams' => sub {
    my @cases = (
        ['missing-comp', '{}', '.a[0][0:1] == null', '[true]'],
        ['missing-reverse-comp', '{}', 'null == .a[0][0:1]', '[true]'],
        ['missing-optional-comp', '{}', '.a[0][0:1]? == null', '[true]'],
        ['missing-computed-empty', '{}', '.a[0][(0+0):empty]', '[]'],
        ['missing-computed-multi', '{}', '.a[0][(0+0):(1,2)]', '[null,null]'],
        ['present-comp', '{"a":[[10,20,30]]}', '.a[0][0:1] == null', '[false]'],
        ['present-computed-empty', '{"a":[[10,20,30]]}', '.a[0][(0+0):empty]', '[]'],
        ['present-computed-multi', '{"a":[[10,20,30]]}', '.a[0][(0+0):(1,2)]', '[[10],[10,20]]']
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};

# PR #932 exact-head review: select must not evaluate a scalar
# predicate before a stream-aware comparison has had the opportunity to
# short-circuit on an empty RHS.  These outcomes match jq 1.7.
subtest 'select comparison respects empty RHS evaluation order' => sub {
    my $input = '{"a":2,"b":[]}';
    for my $filter (
        'select(.a[0] == empty)',
        'select(.a[0] != empty)',
        'select(.a[0] == .b[])'
    ) {
        is_deeply([$jq->run_query($input, $filter)], [],
            "empty RHS suppresses invalid LHS: $filter");
    }
    for my $filter (
        'select(.a[0] == .b)',
        'select(.a[0] == 1)'
    ) {
        my $ok = eval { $jq->run_query($input, $filter); 1 };
        ok(!$ok, "nonempty RHS still evaluates and rejects invalid LHS: $filter");
    }
};

# Exact-head PR #943 Codex P2: streaming slice comparisons inside an
# and/or chain must not suppress the established v2 =~ regex error.
# =~ is a retained extension, not a jq 1.7 differential test target.
subtest 'slice-bearing boolean select retains legacy regex errors' => sub {
    my $input = '{"a":[1],"name":"abc"}';
    for my $filter (
        'select(.name =~ "[" and .a[0:1] == [1])',
        'select(.a[0:1] == [1] and .name =~ "[")',
        'select(.name =~ "[" or .a[0:1] == [1])'
    ) {
        my $ok = eval { $jq->run_query($input, $filter); 1 };
        my $error = $@;
        ok(!$ok, "invalid regex still fails: $filter");
        like("$error", qr/invalid regular expression/i,
            "invalid regex remains detectable: $filter");
    }
};

# PR #932 full main-target P2: comparison leaves beneath and/or and
# parenthesized select predicates must evaluate a named-field RHS as a
# filter, not as the literal string ".b". jq 1.7 expected outputs checked.
subtest 'nested and parenthesized named-field comparison operands' => sub {
    my @cases = (
        ['missing-ne', '{}', 'false or .a != .b', '[false]'],
        ['missing-eq', '{}', 'false or .a == .b', '[true]'],
        ['missing-select-ne', '{}', 'select(false or .a != .b)', '[]'],
        ['missing-select-paren', '{}', 'select(.a != (.b))', '[]'],
        ['missing-select-eq', '{}', 'select(false or .a == .b)', '[{}]'],
        ['missing-and-ne', '{}', 'true and .a != .b', '[false]'],
        ['present-ne', '{"a":1,"b":2}', 'false or .a != .b', '[true]'],
        ['present-select-paren', '{"a":1,"b":2}', 'select(.a != (.b))', '[{"a":1,"b":2}]'],
        ['null-fields', '{"a":null,"b":null}', 'select(.a != (.b))', '[]'],
        ['same-value', '{"a":1,"b":1}', 'false or .a != (.b)', '[false]'],
        ['present-and', '{"a":1,"b":2}', 'true and .a != (.b)', '[true]'],
        ['missing-paren', '{}', 'false or .a != (.b)', '[false]'],
        ['literal-or-true', '{}', 'false or true', '[true]'],
        ['literal-and-true', '{}', 'true and true', '[true]'],
        ['literal-and-false', '{}', 'true and false', '[false]'],
        ['literal-null-fallback', '{}', 'null or .a == .b', '[true]'],
        ['missing-and-eq', '{}', 'true and .a == .b', '[true]']
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};


# PR #932 latest full main-target P2: quoted/optional literal suffixes must
# traverse each slice value, including the one null emitted by a missing
# source. A genuinely empty computed bound must still emit no members.
# Expected values/error behavior independently checked with jq 1.7.
subtest 'quoted and optional suffix paths after slices' => sub {
    my @cases = (
        ['quoted-null', '{}', '[.a[0:1]."b"]', '[[null]]'],
        ['optional-null', '{}', '{x:.a[0:1].b?}', '[{"x":null}]'],
        ['optional-quoted-null', '{}', '[.a[0:1]."b"?]', '[[null]]'],
        ['bracket-quoted-null', '{}', '[.a[0:1]["b"]]', '[[null]]'],
        ['optional-bracket-quoted-null', '{}', '{x:.a[0:1]["b"]?}', '[{"x":null}]'],
        ['present-quoted', '{"a":[{"b":5}]}', '[.a[0:1][0]."b"]', '[[5]]'],
        ['present-optional', '{"a":[{"b":5}]}', '[.a[0:1][0].b?]', '[[5]]'],
        ['nonobject-optional', '{"a":[7]}', '[.a[0:1][0].b?]', '[[]]'],
        ['empty-bound', '{"a":[]}', '[.a[(0+0):empty]."b"]', '[[]]'],
        ['multivalue-bound', '{"a":[{"b":3},{"b":4}]}', '[.a[0:(1,2)][0]."b"]', '[[3,3]]'],
        ['direct-quoted-null', '{}', '.a[0:1]."b"', '[null]'],
        ['direct-optional-null', '{}', '.a[0:1].b?', '[null]'],
        ['direct-quoted-optional-null', '{}', '.a[0:1]."b"?', '[null]'],
        ['direct-bracket-optional-null', '{}', '.a[0:1]["b"]?', '[null]']
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
    my @error_cases = (
        ['nonobject-strict', '{"a":[7]}', '[.a[0:1][0]."b"]']
    );
    for my $case (@error_cases) {
        my ($name, $input, $filter) = @$case;
        my $ok = eval { $jq->run_query($input, $filter); 1 };
        ok(!$ok, "$name: invalid strict quoted field access errors");
        like("$@", qr/Cannot index/i, "$name: strict field error retained");
    }
};


# The v2 Library API has a deliberate array-field projection extension that
# jq 1.7 rejects. New quoted/optional slice dispatch must not change it.
subtest 'unquoted slice suffix keeps legacy array projection' => sub {
    is_deeply(
        [$jq->run_query('{"a":[{"b":5}]}', '.a[0:1].b')],
        [5],
        'legacy unquoted direct slice suffix still projects array elements'
    );
};


# PR #945 latest-head P2: a successful optional literal bound must emit
# its value, not an empty stream. Errors in subsequent slicing are strict.
subtest 'optional literal slice bounds preserve successful streams' => sub {
    my @cases = (
        ['optional-literal-null', 'null', '.[0:1?]."b"', '[null]'],
        ['optional-literal-select', '{"a":[]}', 'select(.["a"][0:1?][0].b? == null)', '[{"a":[]}]'],
        ['optional-literal-both', '{"a":[{"b":5}]}', '.a[0?:1?][0]."b"', '[5]'],
        ['optional-literal-empty', '{"a":[{"b":5}]}', '[.a[0:empty?][0]."b"]', '[[]]'],
        ['optional-literal-multiple', '{"a":[{"b":5}]}', '[.a[0:(1?,1?)][0]."b"]', '[[5,5]]'],
        ['optional-literal-null-end', '{"a":[{"b":5}]}', '[.a[0:null?][0]."b"]', '[[5]]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
    my $ok = eval {
        $jq->run_query('{"a":[{"b":5}]}', '[.a[0:"1"?][0]."b"]');
        1;
    };
    ok(!$ok, 'optional string literal does not suppress a later slice-index error');
};


# PR #945 follow-up P2: grouping a successful optional literal does not
# change its stream, including nested parentheses and whitespace.
subtest 'grouped optional literal slice bounds preserve streams' => sub {
    my @cases = (
        ['grouped-null', 'null', '.[0:(1)?]."b"', '[null]'],
        ['grouped-select', '{"a":[]}', 'select(.["a"][0:(1)?][0].b? == null)', '[{"a":[]}]'],
        ['grouped-nested-both', '{"a":[{"b":5}]}', '[.a[(0)? : ((1))?][0]."b"]', '[[5]]'],
        ['grouped-empty', '{"a":[{"b":5}]}', '[.a[0:(empty)?][0]."b"]', '[[]]'],
        ['grouped-null-end', '{"a":[{"b":5}]}', '[.a[0:( ( null ) )?][0]."b"]', '[[5]]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
    my $ok = eval {
        $jq->run_query('{"a":[{"b":5}]}', '[.a[0:("1")?][0]."b"]');
        1;
    };
    ok(!$ok, 'grouped optional string does not suppress a later slice error');
};


# PR #945 follow-up: optional computed bounds keep every successful
# value before the operand's first error, but never hide suffix errors.
subtest 'grouped optional computed slice bounds preserve streams' => sub {
    my @cases = (
        ['computed-null', 'null', '.[0:(1+0)?]."b"', '[null]'],
        ['computed-select', '{"a":[]}', 'select(.["a"][0:(1+0)?][0].b? == null)', '[{"a":[]}]'],
        ['computed-both', '{"a":[{"b":5}]}', '[.a[(0+0)?:(1+0)?][0]."b"]', '[[5]]'],
        ['computed-multiple', '{"a":[{"b":5}]}', '[.a[0:(1,1)?][0]."b"]', '[[5,5]]'],
        ['computed-partial', '{"a":[{"b":5}]}', '[.a[0:(1, 1+true, 2)?][0]."b"]', '[[5]]'],
        ['computed-error', '{"a":[{"b":5}]}', '[.a[0:(1+true)?][0]."b"]', '[[]]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
    my @errors = (
        ['computed-invalid-bound', '{"a":[{"b":5}]}', '[.a[0:("a"+"b")?][0]."b"]'],
        ['computed-invalid-suffix', '{"a":[7]}', '[.a[0:(1+0)?][0]."b"]'],
        ['computed-invalid-before-later-error', '{"a":[{"b":5}]}', '[.a[0:("a"+"b",1+true)?][0]."b"]'],
    );
    for my $case (@errors) {
        my ($name, $input, $filter) = @$case;
        my $ok = eval { $jq->run_query($input, $filter); 1 };
        ok(!$ok, "$name: downstream error is not optional");
    }
};


# Latest main-target review: compose existing stream evaluators across
# indexed slice sources, nested bounds and grouped/indexed predicates.
subtest 'main review slice and predicate composition' => sub {
    my @cases = (
        ['indexed-chain-array', '{}', '[.a[0][0:1].b]', '[[null]]'],
        ['indexed-chain-object', '{}', '{x:.a[0][0:1].b}', '[{"x":null}]'],
        ['nested-bound-chain', '{}', '[.a[.s[0]:1].b]', '[[null]]'],
        ['indexed-chain-value', '{"a":[[{"b":7}]]}', '[.a[0][0:1][0]."b"]', '[[7]]'],
        ['indexed-chain-empty', '{"a":[[{"b":7}]]}', '[.a[0][0:empty][0]."b"]', '[[]]'],
        ['indexed-chain-direct', '{}', '.a[0][0:1]."b"', '[null]'],
        ['nested-bound-compare', '{}', '.a[.s[0]:1] == null', '[true]'],
        ['nested-bound-select', '{}', 'select(.a[.s[0]:1] == null)', '[{}]'],
        ['nested-bound-direct', '{"a":[1,2],"s":[0]}', '.a[.s[0]:(1+1)]', '[[1,2]]'],
        ['nested-bound-empty', '{"a":[1,2],"s":[0]}', '.a[.s[0]:empty]', '[]'],
        ['indexed-rhs-or', '{}', 'false or .a != .b[0]', '[false]'],
        ['indexed-rhs-select', '{}', 'select(false or .a != .b[0])', '[]'],
        ['indexed-rhs-grouped', '{}', 'select(.a != (.b[0]))', '[]'],
        ['indexed-rhs-match', '{"a":2,"b":[1,2]}', 'select(true and .a == .b[1])', '[{"a":2,"b":[1,2]}]'],
        ['grouped-empty', '{"a":2}', 'select(.a[0] == (empty))', '[]'],
        ['nested-grouped-empty', '{"a":2}', 'select(.a[0] == ((empty)))', '[]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};


# Main-target review: reuse literal path and slice dispatch, including
# the retained v2 projection and right-to-left bound evaluation.
subtest 'slice composition and literal RHS paths' => sub {
    my @cases = (
        ['legacy-constructor-projection', '{"a":[{"b":5}]}', '[.a[0:1].b]', '[[5]]'],
        ['legacy-object-projection', '{"a":[{"b":5}]}', '{x:.a[0:1].b}', '[{"x":5}]'],
        ['quoted-rhs-or', '{}', 'false or .a != ."b"', '[false]'],
        ['quoted-rhs-select', '{}', 'select(false or .a != ."b")', '[]'],
        ['bracket-rhs-select', '{}', 'select(false or .a != .["b"])', '[]'],
        ['optional-rhs-select', '{}', 'select(false or .a != .b?)', '[]'],
        ['quoted-rhs-value', '{"a":3,"b":3}', 'select(true and .a == .["b"])', '[{"a":3,"b":3}]'],
        ['quoted-indexed-rhs', '{}', 'false or .a != ."b"[0]?', '[false]'],
        ['nested-source-array', '{}', '[.a.b[.s[0]:1]]', '[[null]]'],
        ['nested-source-object', '{}', '{x:.a.b[.s[0]:1]}', '[{"x":null}]'],
        ['nested-source-comparison', '{}', '.a.b[.s[0]:1] == null', '[true]'],
        ['nested-source-value', '{"a":{"b":[1,2,3]},"s":[1]}', '.a.b[.s[0]:3]', '[[2,3]]'],
        ['quoted-indexed-source', '{}', '[."a"[0][0:1]]', '[[null]]'],
        ['bracket-quoted-indexed-source', '{}', '{x:.["a"][0][0:1]}', '[{"x":null}]'],
        ['double-slice-array', '{}', '[.a[0:1][0:1]]', '[[null]]'],
        ['double-slice-object', 'null', '{x:.a[0:1][0:1]}', '[{"x":null}]'],
        ['double-slice-comparison', '{}', '.a[0:1][0:1] == null', '[true]'],
        ['double-slice-direct', '{"a":[1,2,3],"s":1}', '.a[0:3][.s:2]', '[[2]]'],
        ['double-slice-empty', '{"a":2}', '[.a[0:(1/0)][0:empty]]', '[[]]'],
        ['double-slice-multiple', '{"a":[1,2,3]}', '[.a[0:3][0:(1,2)]]', '[[[1],[1,2]]]'],
        ['double-slice-suffix', '{}', '[.a[0:1][0:1]."b"]', '[[null]]'],
        ['root-double-slice', 'null', '.[0:1][0:1]', '[null]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};


subtest 'nested empty comparisons and computed slice indices' => sub {
    my @cases = (
        ['nested-empty-or', '{}', 'false or .a != empty', '[]'],
        ['nested-empty-select', '{}', 'select(false or .a != empty)', '[]'],
        ['nested-empty-grouped', '{}', 'select(false or .a != (empty))', '[]'],
        ['nested-empty-and', '{}', 'true and .a != empty', '[]'],
        ['nested-empty-short-or', '{}', 'true or .a != empty', '[true]'],
        ['nested-empty-short-and', '{}', 'false and .a != empty', '[false]'],
        ['nested-empty-invalid-left', '{"a":2}', 'select(false or .a[0] == empty)', '[]'],
        ['grouped-slice-or', '{}', 'false or .a != (.b[0:1])', '[false]'],
        ['grouped-slice-select', '{}', 'select(false or .a != (.b[0:1]))', '[]'],
        ['grouped-slice-empty', '{}', 'select(false or .a == (.b[0:empty]))', '[]'],
        ['grouped-index-array', '{}', '[.a[0:1][(0)]]', '[[null]]'],
        ['grouped-index-object', '{}', '{x:.a[0:1][(0)]}', '[{"x":null}]'],
        ['grouped-index-comparison', '{}', '.a[0:1][(0)] == null', '[true]'],
        ['grouped-index-direct', '{"a":[7,8]}', '.a[0:1][(0)]', '[7]'],
        ['computed-index-array', '{"i":0}', '[.a[0:1][.i]]', '[[null]]'],
        ['computed-index-original', '{"a":[7,8,9],"i":1}', '.a[0:3][.i]', '[8]'],
        ['computed-index-literal-tail', '{"a":[{"b":7}],"i":0}', '.a[0:1][.i].b', '[7]'],
        ['computed-index-empty', '{"i":0}', '[.a[0:1][empty]]', '[[]]'],
        ['computed-index-empty-invalid-source', '{"a":2}', '[.a[0:(1/0)][empty]]', '[[]]'],
        ['computed-index-optional-invalid', '{"a":[1],"i":"bad"}', '[.a[0:1][.i]?]', '[[]]'],
        ['computed-index-optional-selector', '{"a":[1],"i":2}', '[.a[0:1][.i[0]?]]', '[[]]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};


subtest 'jq truthiness in nested empty comparison streams' => sub {
    my @cases = (
        ['zero-or', '{"i":0}', '.i or .a != empty', '[true]'],
        ['zero-and', '{"i":0}', '.i and .a != empty', '[]'],
        ['string-or', '{"i":""}', '.i or .a != empty', '[true]'],
        ['string-and', '{"i":""}', '.i and .a != empty', '[]'],
        ['array-or', '{"i":[]}', '.i or .a != empty', '[true]'],
        ['array-and', '{"i":[]}', '.i and .a != empty', '[]'],
        ['object-or', '{"i":{}}', '.i or .a != empty', '[true]'],
        ['object-and', '{"i":{}}', '.i and .a != empty', '[]'],
        ['false-or', '{"i":false}', '.i or .a != empty', '[]'],
        ['false-and', '{"i":false}', '.i and .a != empty', '[false]'],
        ['null-or', '{"i":null}', '.i or .a != empty', '[]'],
        ['null-and', '{"i":null}', '.i and .a != empty', '[false]'],
        ['select-zero-or', '{"i":0}', 'select(.i or .a != empty)', '[{"i":0}]'],
        ['select-zero-and', '{"i":0}', 'select(.i and .a != empty)', '[]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};

subtest 'nested stream comparisons and grouped fallback operands' => sub {
    my @cases = (
        ['nested-slice-select', '{"a":2}', 'select(false or .a[0] == .b[0:empty])', '[]'],
        ['nested-slice-direct', '{"a":2}', 'false or .a[0] == .b[0:empty]', '[]'],
        ['nested-slice-and', '{"a":2}', 'select(true and .a[0] == .b[0:empty])', '[]'],
        ['nested-slice-short-or', '{"a":2}', 'select(true or .a[0] == .b[0:empty])', '[{"a":2}]'],
        ['nested-slice-short-and', '{"a":2}', 'select(false and .a[0] == .b[0:empty])', '[]'],
        ['nested-slice-grouped', '{"a":2}', 'select(false or .a[0] == (.b[0:empty]))', '[]'],
        ['fallback-or', '{}', 'false or .a != (.b // null)', '[false]'],
        ['fallback-select', '{}', 'select(false or .a != (.b // null))', '[]'],
        ['fallback-and', '{}', 'true and .a == (.b // null)', '[true]'],
        ['fallback-select-and', '{}', 'select(true and .a == (.b // null))', '[{}]'],
        ['fallback-default', '{"a":1}', 'false or .a == (.b // 1)', '[true]'],
        ['fallback-zero', '{"a":0,"b":0}', 'select(false or .a == (.b // 1))', '[{"a":0,"b":0}]'],
        ['fallback-false', '{"a":false,"b":false}', 'false or .a == (.b // true)', '[false]'],
        ['fallback-empty-left', '{}', 'false or .a == (empty // null)', '[true]'],
        ['fallback-empty-right', '{}', 'false or .a == (.b // empty)', '[]'],
        ['fallback-empty-invalid-left', '{"a":2}', 'select(false or .a[0] == (.b // empty))', '[]'],
        ['fallback-literal-zero-nonmatch', '{"a":1}', 'false or .a == (0 // 1)', '[false]'],
        ['fallback-literal-zero-match', '{"a":0}', 'false or .a == (0 // 1)', '[true]'],
        ['fallback-double-group', '{}', 'false or .a != ((.b // null))', '[false]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }

    # Existing v2 infix regex syntax still evaluates reached leaves, even
    # when another comparison requires stream-aware routing.
    is_deeply([$jq->run_query('{"name":"abc"}',
        'select(.name match "^a" and .a == (.b // null))')],
        [{name => 'abc'}], 'mixed legacy match leaf still selects');
    my $ok = eval {
        $jq->run_query('{"name":"abc"}',
            'select(.name =~ "[" or .a != empty)');
        1;
    };
    ok(!$ok, 'reached legacy regex leaf still rejects invalid pattern');
    like("$@", qr/=~: invalid regular expression/,
        'legacy regex error category preserved in stream');
};

subtest 'grouped fallback array constructors and reached legacy infix predicates' => sub {
    my @cases = (
        ['array-right', '{"a":2,"b":1}', '.a != (empty // [.b])', '[true]'],
        ['array-select', '{"a":2,"b":1}', 'select(.a != (empty // [.b]))', '[{"a":2,"b":1}]'],
        ['array-nested', '{"a":2,"b":1}', 'false or .a != (empty // [.b])', '[true]'],
        ['array-left', '{"a":[1],"b":1}', '(.a // [.b]) == [.b]', '[true]'],
        ['array-fallback-left', '{"a":[1],"b":1}', '([.b] // [2]) == .a', '[true]'],
        ['array-false-left', '{"a":[1],"b":1}', '.a == (false // [.b])', '[true]'],
        ['array-multiple', '{"a":[1,2],"b":1,"c":2}', '.a == (empty // [.b,.c])', '[true]'],
        ['array-empty', '{"a":[]}', '.a == (empty // [empty])', '[true]'],
        ['array-null', '{"a":[null]}', '.a == (empty // [.b])', '[true]'],
        ['array-keep-empty', '{"a":[],"b":1}', '.a == ([empty] // [.b])', '[true]'],
        ['array-stream', '{"a":[1],"b":1}', '.a == (empty // ([.b],[2]))', '[true,false]'],
        ['array-short', '{"a":2,"b":1}', 'select(true or .a == (empty // [.b]))', '[{"a":2,"b":1}]'],
        ['array-pipe', '{"a":[1],"b":1}', '.a == (empty // (.b | [.]))', '[true]'],
        ['array-nested-select', '{"a":[1],"b":1}', 'select(true and .a == (empty // [.b]))', '[{"a":[1],"b":1}]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }

    my $input = '{"arr":["abc"],"name":"abc"}';
    for my $case (
        ['.arr[0] =~ "["', '=~'],
        ['.arr[0] match "["', 'match()'],
        ['."name" =~ "["', '=~'],
        ['.["name"] =~ "["', '=~'],
        ['."name" match "["', 'match()'],
        ['.["name"] match "["', 'match()'],
    ) {
        my ($leaf, $label) = @$case;
        my $ok = eval {
            $jq->run_query($input, "select($leaf or .a != empty)");
            1;
        };
        ok(!$ok, "reached legacy leaf rejects invalid pattern: $leaf");
        like("$@", qr/\Q$label\E: invalid regular expression/,
            "legacy error category: $leaf");
    }
    is_deeply([$jq->run_query($input,
        'select(.arr[0] =~ "^a" and .a == (.b // null))')],
        [JSON::PP->new->decode($input)], 'indexed regex leaf remains usable');
    is_deeply([$jq->run_query($input,
        'select(true or (.arr[0] =~ "[" and .a != empty))')],
        [JSON::PP->new->decode($input)], 'short circuit skips invalid regex leaf');
};

subtest 'grouped piped comparisons and spaced or quoted slice paths' => sub {
    my @cases = (
        ['pipe-or', '{}', 'false or .a != (.b | .)', '[false]'],
        ['pipe-select', '{}', 'select(false or .a != (.b | .))', '[]'],
        ['pipe-and', '{}', 'true and .a == (.b | .)', '[true]'],
        ['pipe-left', '{}', 'false or (.a | .) != .b', '[false]'],
        ['pipe-empty', '{"a":2}', 'select(false or .a[0] == (.b | empty))', '[]'],
        ['pipe-short', '{"a":2}', 'select(true or .a[0] == (.b | empty))', '[{"a":2}]'],
        ['pipe-multi', '{"a":1,"b":[1,2]}', 'false or .a == (.b | .[])', '[true,false]'],
        ['pipe-quoted', '{"a":"a|b","b":"a|b"}', 'false or .a != (.b | "a|b")', '[false]'],
        ['pipe-grouped', '{}', 'select(true and .a == ((.b | .)))', '[{}]'],
        ['space-field', '{}', '[.a[0:1] .b]', '[[null]]'],
        ['space-index', '{}', '[.a[0:1] [0]]', '[[null]]'],
        ['space-compare', '{}', '.a[0:1] .b == null', '[true]'],
        ['space-object', '{}', '{x:.a[0:1] [0]}', '[{"x":null}]'],
        ['space-multi', '{}', '[.a[0:1] [0] .b]', '[[null]]'],
        ['space-quoted', '{"a":[{"b c":5}]}', '[.a[0:1] [0] ."b c"]', '[[5]]'],
        ['space-computed', '{"i":0}', '[.a[0:1] [.i]]', '[[null]]'],
        ['space-empty', '{"a":[1]}', '[.a[0:empty] [0]]', '[[]]'],
        ['space-double', '{}', '[.a[0:1] [0:1]]', '[[null]]'],
        ['quoted-bound-array', '{}', '[.a[.s["a]b"]:1]]', '[[null]]'],
        ['quoted-bound-object', '{}', '{x:.a[.s["a]b"]:1]}', '[{"x":null}]'],
        ['quoted-bound-compare', '{}', '.a[.s["a]b"]:1] == null', '[true]'],
        ['quoted-bound-value', '{"a":[1,2,3],"s":{"a]b":1}}', '.a[.s["a]b"]:3]', '[[2,3]]'],
        ['quoted-open', '{"a":[1,2,3],"s":{"a[b":1}}', '.a[.s["a[b"]:3]', '[[2,3]]'],
        ['quoted-colon', '{"a":[1,2,3],"s":{"a]:b":1}}', '.a[.s["a]:b"]:3]', '[[2,3]]'],
        ['quoted-bound-empty', '{"a":2}', '[.a[.s["a]b"]:empty]]', '[[]]'],
        ['quoted-bound-suffix', '{}', '[.a[.s["a]b"]:1] [0]]', '[[null]]'],
    );
    for my $case (@cases) {
        my ($name, $input, $filter, $expected_json) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            JSON::PP->new->decode($expected_json),
            "$name: $filter");
    }
};

subtest 'grouped pipeline operands retain strict iterator errors' => sub {
    runtime_error('{"a":null,"b":null}', '.a == (.b | .[])',
        'Cannot iterate over null', 'null');
    runtime_error('{"a":2,"b":2}', '.a == (.b | .[])',
        'Cannot iterate over number', 'number');
    runtime_error('{"a":"x","b":"x"}', '.a == (.b | .[])',
        'Cannot iterate over string', 'string');
    runtime_error('{"a":true,"b":true}', '.a == (.b | .[])',
        'Cannot iterate over boolean', 'boolean');
    runtime_error('{"a":null,"b":null}', '(.b | .[]) == .a',
        'Cannot iterate over null', 'left');
    runtime_error('{"a":null,"b":null}', 'false or .a == (.b | .[])',
        'Cannot iterate over null', 'nested');
    runtime_error('{"a":null,"b":null}', 'select(.a == (.b | .[]))',
        'Cannot iterate over null', 'select');
    is_deeply([$jq->run_query('{"a":null,"b":null}', '.a == (.b | .[]?)')],
        JSON::PP->new->decode('[]'), 'optional-null');
    is_deeply([$jq->run_query('{"a":2,"b":2}', '.a == (.b | .[]?)')],
        JSON::PP->new->decode('[]'), 'optional-number');
    is_deeply([$jq->run_query('{"a":null,"b":null}', '(.b | .[]) == empty')],
        JSON::PP->new->decode('[]'), 'empty-rhs');
    is_deeply([$jq->run_query('{"a":null,"b":null}', 'true or .a == (.b | .[])')],
        JSON::PP->new->decode('[true]'), 'short-or');
    is_deeply([$jq->run_query('{"a":null,"b":null}', 'false and .a == (.b | .[])')],
        JSON::PP->new->decode('[false]'), 'short-and');
    is_deeply([$jq->run_query('{"a":1,"b":[1,2]}', '.a == (.b | .[])')],
        JSON::PP->new->decode('[true,false]'), 'array');
    is_deeply([$jq->run_query('{"a":1,"b":{"x":1}}', '.a == (.b | .[])')],
        JSON::PP->new->decode('[true]'), 'object');
    is_deeply([$jq->run_query('{"a":1,"b":[]}', '.a == (.b | .[])')],
        JSON::PP->new->decode('[]'), 'empty-array');
};

subtest 'grouped streams preserve audited strict path errors' => sub {
    runtime_error('{"a":null,"b":2}', '.a == (.b | .[0])',
        'Cannot index number with number', 'numeric-number');
    runtime_error('{"a":null,"b":"x"}', '.a == (.b | .[0])',
        'Cannot index string with number', 'numeric-string');
    runtime_error('{"a":null,"b":true}', '.a == (.b | .[0])',
        'Cannot index boolean with number', 'numeric-bool');
    runtime_error('{"a":null,"b":{}}', '.a == (.b | .[0])',
        'Cannot index object with number', 'numeric-object');
    runtime_error('{"a":null,"b":2}', '.a == (.b | .[-1])',
        'Cannot index number with number', 'negative-number');
    runtime_error('{"a":null,"b":2}', '.a == (.b | . [ 0 ])',
        'Cannot index number with number', 'spaced-number');
    runtime_error('{"a":null,"b":{"items":2}}', '.a == (.b | .items[0])',
        'Cannot index number with number', 'named-index');
    runtime_error('{"a":null,"b":{"items":2,"i":0}}', '.a == (.b | .items[.i])',
        'Cannot index number with number', 'computed-index');
    runtime_error('{"a":null,"b":{"items":null}}', '.a == (.b | .items[])',
        'Cannot iterate over null', 'path-iterator');
    runtime_error('{"a":null,"b":2}', '.a == (.b | .["x"])',
        'Cannot index number with string "x"', 'quoted-field');
    runtime_error('{"a":null,"b":2}', '.a == (.b | ."x")',
        'Cannot index number with string "x"', 'dot-quoted-field');
    is_deeply([$jq->run_query('{"a":null,"b":2}', 'try (.a == (.b | .[0])) catch "caught"')],
        JSON::PP->new->decode('["caught"]'), 'catch');
    is_deeply([$jq->run_query('{"a":null,"b":2}', '.a == (.b | .[0]?)')],
        JSON::PP->new->decode('[]'), 'optional-number');
    is_deeply([$jq->run_query('{"a":null,"b":null}', '.a == (.b | .[0]?)')],
        JSON::PP->new->decode('[true]'), 'optional-null');
    is_deeply([$jq->run_query('{"a":null,"b":null}', '.a == (.b | .[0])')],
        JSON::PP->new->decode('[true]'), 'strict-null');
    is_deeply([$jq->run_query('{"a":null,"b":[1]}', '.a == (.b | .[3])')],
        JSON::PP->new->decode('[true]'), 'missing');
    is_deeply([$jq->run_query('{"a":2,"b":[1,2]}', '.a == (.b | .[-1])')],
        JSON::PP->new->decode('[true]'), 'negative');
    is_deeply([$jq->run_query('{"a":null,"b":{"items":2}}', '.a == (.b | .items[0]?)')],
        JSON::PP->new->decode('[]'), 'optional-chain');
    is_deeply([$jq->run_query('{"a":null,"b":2}', '.a == (.b | .items?[0])')],
        JSON::PP->new->decode('[]'), 'optional-earlier');
    runtime_error('{"a":null,"b":{"items":2}}', '.a == (.b | .items[0].x?)',
        'Cannot index number with number', 'strict-earlier');
    is_deeply([$jq->run_query('{"a":null,"b":2}', '(.b | .[0]) == empty')],
        JSON::PP->new->decode('[]'), 'empty-rhs');
    is_deeply([$jq->run_query('{"a":null,"b":2}', 'true or .a == (.b | .[0])')],
        JSON::PP->new->decode('[true]'), 'short-or');
    is_deeply([$jq->run_query('{"a":null,"b":2}', 'false and .a == (.b | .[0])')],
        JSON::PP->new->decode('[false]'), 'short-and');
    runtime_error('{"a":null,"b":2}', 'select(false or .a == (.b | .[0]))',
        'Cannot index number with number', 'select-error');
    is_deeply([$jq->run_query('{"a":[0],"b":2}', '.a == (.b | [0])')],
        JSON::PP->new->decode('[true]'), 'constructor');
};

subtest 'indexed nulls, grouped try and spaced slice sources' => sub {
    is_deeply([$jq->run_query('{}', '[.a.b[0]]')],
        JSON::PP->new->decode('[[null]]'), 'indexed-array');
    is_deeply([$jq->run_query('{}', '{x:.a.b[0]}')],
        JSON::PP->new->decode('[{"x":null}]'), 'indexed-object');
    is_deeply([$jq->run_query('{"a":null}', '[.a.b[0]]')],
        JSON::PP->new->decode('[[null]]'), 'indexed-null');
    is_deeply([$jq->run_query('{}', '[.a.b[-1]]')],
        JSON::PP->new->decode('[[null]]'), 'indexed-negative');
    is_deeply([$jq->run_query('{"a":{"b":[[1,2]]}}', '[.a.b[0][1]]')],
        JSON::PP->new->decode('[[2]]'), 'indexed-multi');
    is_deeply([$jq->run_query('{"a":{"b":[7]}}', '{x:.a.b[0]}')],
        JSON::PP->new->decode('[{"x":7}]'), 'indexed-value');
    is_deeply([$jq->run_query('{"a":{"b":2}}', '[.a.b[0]?]')],
        JSON::PP->new->decode('[[]]'), 'indexed-optional');
    runtime_error('{"a":{"b":2}}', '[.a.b[0]]',
        'Cannot index number with number', 'indexed-error');
    is_deeply([$jq->run_query('{}', 'false or .a != (try .b)')],
        JSON::PP->new->decode('[false]'), 'try-or');
    is_deeply([$jq->run_query('{}', 'select(false or .a != (try .b))')],
        JSON::PP->new->decode('[]'), 'try-select');
    is_deeply([$jq->run_query('{}', 'true and .a == (try .b)')],
        JSON::PP->new->decode('[true]'), 'try-and');
    is_deeply([$jq->run_query('{}', 'false or (try .a) != .b')],
        JSON::PP->new->decode('[false]'), 'try-left');
    is_deeply([$jq->run_query('{"a":2,"b":3}', 'false or .a[0] == (try .b[0])')],
        JSON::PP->new->decode('[]'), 'try-empty');
    is_deeply([$jq->run_query('{"a":7,"b":3}', 'false or .a == (try .b[0] catch 7)')],
        JSON::PP->new->decode('[true]'), 'try-catch');
    is_deeply([$jq->run_query('{"a":1,"b":[1,2]}', 'false or .a == (try .b[])')],
        JSON::PP->new->decode('[true,false]'), 'try-multi');
    is_deeply([$jq->run_query('{"a":2,"b":3}', 'true or .a[0] == (try .b[0])')],
        JSON::PP->new->decode('[true]'), 'try-short');
    is_deeply([$jq->run_query('{}', '[.a .b[0:1]]')],
        JSON::PP->new->decode('[[null]]'), 'space-array');
    is_deeply([$jq->run_query('{}', '{x:.a .b[0:1]}')],
        JSON::PP->new->decode('[{"x":null}]'), 'space-object');
    is_deeply([$jq->run_query('{}', '.a .b[0:1] == null')],
        JSON::PP->new->decode('[true]'), 'space-compare');
    is_deeply([$jq->run_query('{}', '[.a .b .c[0:1]]')],
        JSON::PP->new->decode('[[null]]'), 'space-multi');
    is_deeply([$jq->run_query('{"a":{"b":[1,2,3]}}', '[.a .b[1:3]]')],
        JSON::PP->new->decode('[[[2,3]]]'), 'space-value');
    is_deeply([$jq->run_query('{"a":2}', '[.a .b[0:empty]]')],
        JSON::PP->new->decode('[[]]'), 'space-empty');
    runtime_error('{"a":{"b":2}}', '[.a .b[0:1]]',
        'Cannot slice number', 'space-error');
    is_deeply([$jq->run_query('{"a":{"b":2}}', '[.a .b[0:1]?]')],
        JSON::PP->new->decode('[[]]'), 'space-optional');
    is_deeply([$jq->run_query('{"a":{"b c":[1,2]}}', '[.a ."b c"[0:1]]')],
        JSON::PP->new->decode('[[[1]]]'), 'space-quoted');
};

subtest 'grouped try keeps outer stream operators' => sub {
    is_deeply([$jq->run_query('{}',
        '.a == (try .b[0] catch 7 // 8)')],
        JSON::PP->new->decode('[false]'), 'missing');
    is_deeply([$jq->run_query('{}',
        'select(.a == (try .b[0] catch 7 // 8))')],
        JSON::PP->new->decode('[]'), 'select');
    is_deeply([$jq->run_query('{"a":8}',
        '.a == (try .b[0] catch 7 // 8)')],
        JSON::PP->new->decode('[true]'), 'fallback');
    is_deeply([$jq->run_query('{"a":7,"b":2}',
        '.a == (try .b[0] catch 7 // 8)')],
        JSON::PP->new->decode('[true]'), 'caught');
    is_deeply([$jq->run_query('{"a":8,"b":2}',
        '.a == (try .b[0] catch 7 // 8)')],
        JSON::PP->new->decode('[false]'), 'caught-not-fallback');
    is_deeply([$jq->run_query('{"a":7,"b":2}',
        '.a == (try .b[0] catch (null // 7))')],
        JSON::PP->new->decode('[true]'), 'inner');
    is_deeply([$jq->run_query('{"a":8,"b":null}',
        '.a == (try .b[0] // 8)')],
        JSON::PP->new->decode('[true]'), 'bare-null');
    is_deeply([$jq->run_query('{"a":8,"b":2}',
        '.a == (try .b[0] // 8)')],
        JSON::PP->new->decode('[true]'), 'bare-error');
    is_deeply([$jq->run_query('{"a":0,"b":[0]}',
        '.a == (try .b[0] catch 7 // 8)')],
        JSON::PP->new->decode('[true]'), 'zero');
    is_deeply([$jq->run_query('{"a":8,"b":[false]}',
        '.a == (try .b[0] catch 7 // 8)')],
        JSON::PP->new->decode('[true]'), 'false');
    is_deeply([$jq->run_query('{"a":8}',
        'false or .a == (try .b[0] catch 7 // 8)')],
        JSON::PP->new->decode('[true]'), 'nested-or');
    is_deeply([$jq->run_query('{"a":8}',
        '.a == (try .b[0] catch 7 | . // 8)')],
        JSON::PP->new->decode('[true]'), 'pipeline');
    is_deeply([$jq->run_query('{"a":8}',
        '.a == (try .b[0] catch 7, 8)')],
        JSON::PP->new->decode('[false,true]'), 'comma');
};

subtest 'grouped try preserves outer arithmetic, boolean and comparison operators' => sub {
    is_deeply([$jq->run_query('{}',
        '.a == (try .b catch 7 + 1)')],
        JSON::PP->new->decode('[false]'), 'add-missing');
    is_deeply([$jq->run_query('{"a":1}',
        '.a == (try .b catch 7 + 1)')],
        JSON::PP->new->decode('[true]'), 'add-present');
    is_deeply([$jq->run_query('{"a":8,"b":2}',
        '.a == (try .b[0] catch 7 + 1)')],
        JSON::PP->new->decode('[true]'), 'add-caught');
    is_deeply([$jq->run_query('{}',
        'select(.a == (try .b catch 7 + 1))')],
        JSON::PP->new->decode('[]'), 'add-select');
    is_deeply([$jq->run_query('{"a":1}',
        '(try .b catch 7 + 1) == .a')],
        JSON::PP->new->decode('[true]'), 'add-left');
    is_deeply([$jq->run_query('{}',
        '.a == (try .b catch 7 or true)')],
        JSON::PP->new->decode('[false]'), 'or-missing');
    is_deeply([$jq->run_query('{"a":true}',
        '.a == (try .b catch 7 or true)')],
        JSON::PP->new->decode('[true]'), 'or-present');
    is_deeply([$jq->run_query('{"a":false}',
        '.a == (try .b catch 7 and true)')],
        JSON::PP->new->decode('[true]'), 'and-false');
    is_deeply([$jq->run_query('{"a":true,"b":2}',
        '.a == (try .b[0] catch 7 and true)')],
        JSON::PP->new->decode('[true]'), 'and-caught');
    is_deeply([$jq->run_query('{}',
        '.a == (try .b catch 7 == null)')],
        JSON::PP->new->decode('[false]'), 'compare-missing');
    is_deeply([$jq->run_query('{"a":true}',
        '.a == (try .b catch 7 == null)')],
        JSON::PP->new->decode('[true]'), 'compare-true');
    is_deeply([$jq->run_query('{"a":false}',
        '.a == (try .b catch 7 != null)')],
        JSON::PP->new->decode('[true]'), 'compare-false');
    is_deeply([$jq->run_query('{"a":true}',
        '.a == (try .b catch 7 < 2)')],
        JSON::PP->new->decode('[true]'), 'compare-order');
    is_deeply([$jq->run_query('{"a":false,"b":2}',
        '.a == (try .b[0] catch 7 == null)')],
        JSON::PP->new->decode('[true]'), 'compare-caught');
    is_deeply([$jq->run_query('{"a":true}',
        '.a == (try .b catch 7 + 1 == 1)')],
        JSON::PP->new->decode('[true]'), 'compare-add');
    is_deeply([$jq->run_query('{"a":true}',
        'false or .a == (try .b catch 7 == null)')],
        JSON::PP->new->decode('[true]'), 'nested-boolean');
    is_deeply([$jq->run_query('{"a":8,"b":2}',
        '.a == (try .b[0] catch (7 + 1))')],
        JSON::PP->new->decode('[true]'), 'handler-grouped');
    is_deeply([$jq->run_query('{"a":"a or b + c == d","b":2}',
        '.a == (try .b[0] catch "a or b + c == d")')],
        JSON::PP->new->decode('[true]'), 'handler-quoted');
    is_deeply([$jq->run_query('{"a":2,"b":3}',
        'true or .a[0] == (try .b catch 7 == null)')],
        JSON::PP->new->decode('[true]'), 'outer-boolean-short');
    is_deeply([$jq->run_query('{"a":1,"b":2}',
        '.a == (try .b[0] + 1)')],
        JSON::PP->new->decode('[]'), 'empty-left');
    is_deeply([$jq->run_query('{"a":2,"b":[1,2]}',
        '.a == (try .b[] catch 7 + 1)')],
        JSON::PP->new->decode('[true,false]'), 'multi');
    is_deeply([$jq->run_query('{"a":8}',
        '.a == (try .b catch 7 + 1 == 2 // 8)')],
        JSON::PP->new->decode('[true]'), 'outer-fallback');
};

subtest 'grouped arithmetic comparison operands in boolean filters' => sub {
    is_deeply([$jq->run_query('{}',
        'false or .a != (.b + null)')],
        JSON::PP->new->decode('[false]'), 'missing');
    is_deeply([$jq->run_query('{}',
        'select(false or .a != (.b + null))')],
        JSON::PP->new->decode('[]'), 'select');
    is_deeply([$jq->run_query('{"a":3,"b":2}',
        'false or .a == (.b + 1)')],
        JSON::PP->new->decode('[true]'), 'equal');
    is_deeply([$jq->run_query('{"a":3,"b":2}',
        'true and (.b + 1) == .a')],
        JSON::PP->new->decode('[true]'), 'left');
    is_deeply([$jq->run_query('{"a":"ab","b":"a"}',
        'false or .a == (.b + "b")')],
        JSON::PP->new->decode('[true]'), 'string');
    is_deeply([$jq->run_query('{"a":3,"b":5}',
        'true and .a == (.b - 2)')],
        JSON::PP->new->decode('[true]'), 'subtract');
    is_deeply([$jq->run_query('{"a":6,"b":2}',
        'false or .a == (.b * 3)')],
        JSON::PP->new->decode('[true]'), 'multiply');
    is_deeply([$jq->run_query('{"a":3,"b":6}',
        'false or .a == (.b / 2)')],
        JSON::PP->new->decode('[true]'), 'divide');
    is_deeply([$jq->run_query('{"a":1,"b":7}',
        'true and .a == (.b % 3)')],
        JSON::PP->new->decode('[true]'), 'modulo');
    is_deeply([$jq->run_query('{}',
        'false or .a != (empty + 1)')],
        JSON::PP->new->decode('[]'), 'empty');
    is_deeply([$jq->run_query('{"a":2,"b":[1,2]}',
        'false or .a == (.b[] + 1)')],
        JSON::PP->new->decode('[true,false]'), 'multi');
    is_deeply([$jq->run_query('{"b":1}',
        'true or .a == (.b / 0)')],
        JSON::PP->new->decode('[true]'), 'short');
    is_deeply([$jq->run_query('{"b":1}',
        'false and .a == (.b / 0)')],
        JSON::PP->new->decode('[false]'), 'shortand');
    is_deeply([$jq->run_query('{"a":7,"b":1}',
        'false or .a == (.b + 2 * 3)')],
        JSON::PP->new->decode('[true]'), 'precedence');
};


subtest 'stream arithmetic retains left associativity' => sub {
    is_deeply([$jq->run_query('1',
        '. == (2 + null - 1)')],
        JSON::PP->new->decode('[true]'), 'null-left-assoc');
    is_deeply([$jq->run_query('1',
        '. == (1e30 + -1e30 + 1)')],
        JSON::PP->new->decode('[true]'), 'floating-left-assoc');
    is_deeply([$jq->run_query('5',
        'false or . == (10 - 3 + 2 - 4)')],
        JSON::PP->new->decode('[true]'), 'mixed-additive');
    is_deeply([$jq->run_query('10',
        '. == (2 + 4 * 3 - 4)')],
        JSON::PP->new->decode('[true]'), 'multiplicative-precedence');
    is_deeply([$jq->run_query('5',
        '. == (10 - (3 + 2))')],
        JSON::PP->new->decode('[true]'), 'parenthesized-right');
    is_deeply([$jq->run_query('2',
        '. == (1 - -1)')],
        JSON::PP->new->decode('[true]'), 'negative-right');
    is_deeply([$jq->run_query('2',
        '. == (1e-2 + 1.99)')],
        JSON::PP->new->decode('[true]'), 'negative-exponent');
    is_deeply([$jq->run_query('1',
        '. == ((1,2) + 1 - 1)')],
        JSON::PP->new->decode('[true,false]'), 'multi-left');
    is_deeply([$jq->run_query('2',
        '. == ((1,2) + (1,2) - 1)')],
        JSON::PP->new->decode('[false,true,true,false]'), 'right-major-product');
    is_deeply([$jq->run_query('1',
        '. == (empty + 2 - 1)')],
        JSON::PP->new->decode('[]'), 'empty-left');
    is_deeply([$jq->run_query('{"a-b":2}',
        'false or ."a-b" == (."a-b" + 1 - 1)')],
        JSON::PP->new->decode('[true]'), 'quoted-minus');
    is_deeply([$jq->run_query('1',
        'true or . == (2 + null - "x")')],
        JSON::PP->new->decode('[true]'), 'short-circuit');
};

subtest 'grouped comma and conditional comparisons; quoted computed slice suffixes' => sub {
    is_deeply([$jq->run_query('{}',
        'false or .a != (.b, .c)')],
        JSON::PP->new->decode('[false,false]'), 'comma-null');
    is_deeply([$jq->run_query('{}',
        'select(false or .a != (.b, .c))')],
        JSON::PP->new->decode('[]'), 'comma-select');
    is_deeply([$jq->run_query('{}',
        'false or .a != (if true then .b else .c end)')],
        JSON::PP->new->decode('[false]'), 'if-null');
    is_deeply([$jq->run_query('{}',
        'select(false or .a != (if true then .b else .c end))')],
        JSON::PP->new->decode('[]'), 'if-select');
    is_deeply([$jq->run_query('{"a":1,"b":1,"c":2}',
        'false or .a == (.b, .c)')],
        JSON::PP->new->decode('[true,false]'), 'comma-mixed');
    is_deeply([$jq->run_query('{"a":1,"b":1,"c":2}',
        'select(false or .a == (.b, .c))')],
        JSON::PP->new->decode('[{"a":1,"b":1,"c":2}]'), 'comma-select-mixed');
    is_deeply([$jq->run_query('{}',
        'false or .a == (empty, empty)')],
        JSON::PP->new->decode('[]'), 'comma-empty');
    is_deeply([$jq->run_query('{}',
        'false or .a == (if false then .b else empty end)')],
        JSON::PP->new->decode('[]'), 'if-empty');
    is_deeply([$jq->run_query('{}',
        'true or .a == (1/0, empty)')],
        JSON::PP->new->decode('[true]'), 'comma-short-or');
    is_deeply([$jq->run_query('{}',
        'false and .a == (if true then 1/0 else .b end)')],
        JSON::PP->new->decode('[false]'), 'if-short-and');
    is_deeply([$jq->run_query('{}',
        'false or (.b, .c) != .a')],
        JSON::PP->new->decode('[false,false]'), 'comma-left');
    is_deeply([$jq->run_query('{"a":2,"b":1,"c":2}',
        'false or .a == (if true then .b, .c else empty end)')],
        JSON::PP->new->decode('[false,true]'), 'if-multi');
    is_deeply([$jq->run_query('{"s":{"a]b":0}}',
        '[.a[0:1][.s["a]b"]]]')],
        JSON::PP->new->decode('[[null]]'), 'suffix-null-array');
    is_deeply([$jq->run_query('{"s":{"a]b":0}}',
        '{x:.a[0:1][.s["a]b"]]}')],
        JSON::PP->new->decode('[{"x":null}]'), 'suffix-null-object');
    is_deeply([$jq->run_query('{"s":{"a]b":0}}',
        '.a[0:1][.s["a]b"]] == null')],
        JSON::PP->new->decode('[true]'), 'suffix-null-compare');
    is_deeply([$jq->run_query('{"a":[10,20],"s":{"a]b":1}}',
        '[.a[0:2][.s["a]b"]]]')],
        JSON::PP->new->decode('[[20]]'), 'suffix-present');
    is_deeply([$jq->run_query('{"s":{"a[b":0}}',
        '[.a[0:1][.s["a[b"]]]')],
        JSON::PP->new->decode('[[null]]'), 'suffix-opening-bracket');
    is_deeply([$jq->run_query('{"s":{"a\\"b]":0}}',
        '[.a[0:1][.s["a\\"b]"]]]')],
        JSON::PP->new->decode('[[null]]'), 'suffix-escaped-quote');
    is_deeply([$jq->run_query('{"s":{"a]b":0}}',
        '[.a[0:1][.s["a]b"]]?]')],
        JSON::PP->new->decode('[[null]]'), 'suffix-optional');
    is_deeply([$jq->run_query('{"s":{"a]b":0}}',
        '[.a[0:empty][.s["a]b"]]]')],
        JSON::PP->new->decode('[[]]'), 'suffix-empty-bound');
    is_deeply([$jq->run_query('{"s":{"a]b":0}}',
        '[.a[0:1][empty]]')],
        JSON::PP->new->decode('[[]]'), 'suffix-empty-selector');
};

subtest 'grouped predicate literals and dotted slice indexes' => sub {
    is_deeply([$jq->run_query('{}',
        'false or .a != (null)')],
        JSON::PP->new->decode('[false]'), 'grouped-predicate-null');
    is_deeply([$jq->run_query('{}',
        'select(false or .a != (null))')],
        JSON::PP->new->decode('[]'), 'grouped-predicate-null-select');
    is_deeply([$jq->run_query('{}',
        'false or .a == ((null))')],
        JSON::PP->new->decode('[true]'), 'nested-grouped-predicate-null');
    is_deeply([$jq->run_query('{"a":1}',
        'false or .a == (1)')],
        JSON::PP->new->decode('[true]'), 'grouped-predicate-number');
    is_deeply([$jq->run_query('{"a":false}',
        'select(true and .a == (false))')],
        JSON::PP->new->decode('[{"a":false}]'), 'grouped-predicate-false');
    is_deeply([$jq->run_query('{"a":"x"}',
        'false or .a == ("x")')],
        JSON::PP->new->decode('[true]'), 'grouped-predicate-string');
    is_deeply([$jq->run_query('{}',
        '[.a[0:1].[0]]')],
        JSON::PP->new->decode('[[null]]'), 'slice-dotted-index-array');
    is_deeply([$jq->run_query('{}',
        '{x:.a[0:1].[0]}')],
        JSON::PP->new->decode('[{"x":null}]'), 'slice-dotted-index-object');
    is_deeply([$jq->run_query('{}',
        '.a[0:1].[0] == null')],
        JSON::PP->new->decode('[true]'), 'slice-dotted-index-compare');
    is_deeply([$jq->run_query('{}',
        '[.a[0:1].["b"]]')],
        JSON::PP->new->decode('[[null]]'), 'slice-dotted-key-array');
    is_deeply([$jq->run_query('{}',
        '[.a[0:1]. [0]]')],
        JSON::PP->new->decode('[[null]]'), 'slice-dotted-spaced-index');
    is_deeply([$jq->run_query('{"a":[{"b":4}]}',
        '[.a[0:1] . [0].b]')],
        JSON::PP->new->decode('[[4]]'), 'slice-dotted-mixed-index-field');
    is_deeply([$jq->run_query('{"a":[1,2]}',
        '[.a[0:2].[-1]]')],
        JSON::PP->new->decode('[[2]]'), 'slice-dotted-negative-index');
    is_deeply([$jq->run_query('{}',
        '[.a[0:empty].[0]]')],
        JSON::PP->new->decode('[[]]'), 'slice-dotted-index-empty-bound');
    is_deeply([$jq->run_query('{}',
        '[.a[0:1].[0]?]')],
        JSON::PP->new->decode('[[null]]'), 'slice-dotted-index-optional');
    is_deeply([$jq->run_query('{}',
        '[.a[0:1].["a.b"]]')],
        JSON::PP->new->decode('[[null]]'), 'slice-dotted-quoted-period');
};

subtest 'grouped getpath operands and dotted computed slice selectors' => sub {
    is_deeply([$jq->run_query('{}',
        '.a != (getpath(["b"]))')],
        JSON::PP->new->decode('[false]'), 'grouped-getpath-direct');
    is_deeply([$jq->run_query('{}',
        'false or .a != (getpath(["b"]))')],
        JSON::PP->new->decode('[false]'), 'grouped-getpath-logical');
    is_deeply([$jq->run_query('{}',
        'select(false or .a != (getpath(["b"])))')],
        JSON::PP->new->decode('[]'), 'grouped-getpath-select');
    is_deeply([$jq->run_query('{}',
        'false or .a == ((getpath(["b"])))')],
        JSON::PP->new->decode('[true]'), 'grouped-getpath-null-equals');
    is_deeply([$jq->run_query('{"a":2,"b":2}',
        'true and (getpath(["b"])) == .a')],
        JSON::PP->new->decode('[true]'), 'grouped-getpath-left');
    is_deeply([$jq->run_query('{"a":2,"b":2}',
        'select(true and .a == (getpath(["b"])))')],
        JSON::PP->new->decode('[{"a":2,"b":2}]'), 'grouped-getpath-value-select');
    is_deeply([$jq->run_query('{"a":2,"b])":2}',
        'false or .a == (getpath(["b])"]))')],
        JSON::PP->new->decode('[true]'), 'grouped-getpath-key');
    is_deeply([$jq->run_query('{}',
        'true or .a == (getpath(["a",0]))')],
        JSON::PP->new->decode('[true]'), 'grouped-getpath-short-circuit');
    is_deeply([$jq->run_query('{}',
        '[.a[0:1].[(0)]]')],
        JSON::PP->new->decode('[[null]]'), 'slice-dotted-computed-array');
    is_deeply([$jq->run_query('{}',
        '{x:.a[0:1].[(0)]}')],
        JSON::PP->new->decode('[{"x":null}]'), 'slice-dotted-computed-object');
    is_deeply([$jq->run_query('{}',
        '.a[0:1].[(0)] == null')],
        JSON::PP->new->decode('[true]'), 'slice-dotted-computed-compare');
    is_deeply([$jq->run_query('{"a":[7],"i":0}',
        '[.a[0:1]. [(.i)]]')],
        JSON::PP->new->decode('[[7]]'), 'slice-dotted-computed-present');
    is_deeply([$jq->run_query('{}',
        '[.a[0:1].[empty]]')],
        JSON::PP->new->decode('[[]]'), 'slice-dotted-computed-empty');
    is_deeply([$jq->run_query('{"a":true}',
        '[.a[0:1].[empty]]')],
        JSON::PP->new->decode('[[]]'), 'slice-dotted-computed-empty-with-invalid-source');
    is_deeply([$jq->run_query('{}',
        '[.a[0:1].[(0)]?]')],
        JSON::PP->new->decode('[[null]]'), 'slice-dotted-computed-optional');
    is_deeply([$jq->run_query('{}',
        '[.a[0:1][(0)]]')],
        JSON::PP->new->decode('[[null]]'), 'slice-bare-computed-control');
};

subtest 'slice bounds split outside quoted keys' => sub {
    is_deeply([$jq->run_query('{}',
        '[.a[0:."x:y"]]')],
        JSON::PP->new->decode('[[null]]'), 'slice-bound-dot-quoted-colon-array');
    is_deeply([$jq->run_query('{}',
        '{x:.a[0:."x:y"]}')],
        JSON::PP->new->decode('[{"x":null}]'), 'slice-bound-dot-quoted-colon-object');
    is_deeply([$jq->run_query('{"a":[1,2,3],"x:y":2}',
        '[.a[0:."x:y"]]')],
        JSON::PP->new->decode('[[[1,2]]]'), 'slice-bound-dot-quoted-colon-found');
    is_deeply([$jq->run_query('{}',
        '.a[0:."x:y"] == null')],
        JSON::PP->new->decode('[true]'), 'slice-bound-dot-quoted-colon-comparison');
    is_deeply([$jq->run_query('{}',
        '[.a[0:.["x:y"]]]')],
        JSON::PP->new->decode('[[null]]'), 'slice-bound-bracket-quoted-colon-array');
    is_deeply([$jq->run_query('{}',
        '{x:.a[0:.["x:y"]]}')],
        JSON::PP->new->decode('[{"x":null}]'), 'slice-bound-bracket-quoted-colon-object');
    is_deeply([$jq->run_query('{}',
        '.a[0:.["x:y"]] == null')],
        JSON::PP->new->decode('[true]'), 'slice-bound-bracket-quoted-colon-comparison');
    is_deeply([$jq->run_query('{"a":[1,2,3],"x:y":1}',
        '[.a[."x:y":3]]')],
        JSON::PP->new->decode('[[[2,3]]]'), 'slice-bound-dot-quoted-colon-start');
    is_deeply([$jq->run_query('{"a":[1,2,3],"x:y":1,"y:z":2}',
        '[.a[."x:y":."y:z"]]')],
        JSON::PP->new->decode('[[[2]]]'), 'slice-bound-dot-quoted-colon-both');
    is_deeply([$jq->run_query('{}',
        '[.a[0:."x:y"]?]')],
        JSON::PP->new->decode('[[null]]'), 'slice-bound-dot-quoted-colon-optional');
    is_deeply([$jq->run_query('{"a":[1,2],"x\\":y":1}',
        '[.a[0:."x\\":y"]]')],
        JSON::PP->new->decode('[[[1]]]'), 'slice-bound-dot-quoted-colon-escaped');
    is_deeply([$jq->run_query('{"a":true}',
        '[.a[0:(."x:y" | empty)]]')],
        JSON::PP->new->decode('[[]]'), 'slice-bound-dot-quoted-colon-empty');
    is_deeply([$jq->run_query('{"a:b":[1,2,3],"x:y":2}',
        '[."a:b"[0:."x:y"]]')],
        JSON::PP->new->decode('[[[1,2]]]'), 'slice-bound-quoted-source-colon-end');
    is_deeply([$jq->run_query('{}',
        '[.[0:."x:y"]?]')],
        JSON::PP->new->decode('[[]]'), 'slice-bound-root-dot-quoted-colon');
};

subtest 'logical comparisons preserve computed and iterator operand streams' => sub {
    my $json = JSON::PP->new;
    for my $case (
        ['{"i":0}', '.a != .b[.i]',
            '[false]', 'direct-computed-control'],
        ['{"i":0}', 'false or .a != .b[.i]',
            '[false]', 'computed-null'],
        ['{"i":0}', 'select(false or .a != .b[.i])',
            '[]', 'select-computed-null'],
        ['{"i":1,"a":2,"b":[1,2]}', 'true and .a == .b[.i]',
            '[true]', 'computed-index'],
        ['{"i":1,"a":2,"b":[1,2]}', 'true and .a == .b[1]',
            '[true]', 'literal-index-control'],
        ['{"i":0,"b":3}', 'false or .a != .b[.i]?',
            '[]', 'computed-optional-empty'],
        ['{"b":[]}', 'false or .a != .b[]',
            '[]', 'iterator-empty'],
        ['{"b":[]}', 'select(false or .a != .b[])',
            '[]', 'select-iterator-empty'],
        ['{"a":1,"b":[1,2,1]}', 'false or .a != .b[]',
            '[false,true,false]', 'iterator-ordered'],
        ['{"a":1,"b":[2,1,3]}', 'select(false or .a != .b[])',
            '[{"a":1,"b":[2,1,3]},{"a":1,"b":[2,1,3]}]', 'select-iterator-multiple'],
        ['{"a":1,"b":[1,2]}', 'true and .a == .b[]',
            '[true,false]', 'iterator-and'],
        ['{"b":3}', 'select(false or .a != .b[ ]?)',
            '[]', 'iterator-spaced-optional'],
        ['{"a":1,"b":[1,2]}', 'false or .a != .b[], 42',
            '[false,true,42]', 'iterator-comma-branch'],
        ['{"b":3}', 'true or .a != .b[]',
            '[true]', 'iterator-short-circuit'],
        ['{}', '(if false or true then [2,3] else [] end)[]',
            '[2,3]', 'grouped-suffix-control'],
    ) {
        my ($input, $filter, $expected, $name) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            $json->decode($expected), $name);
    }
};

subtest 'bare iterators retain logical operand stream cardinality' => sub {
    my $json = JSON::PP->new;
    for my $case (
        ['{"b":[]}', 'false or .b[]?',
            '[]', 'empty'],
        ['{"b":[]}', 'false or .b[]?, 42',
            '[42]', 'comma'],
        ['{"b":[]}', 'false or (.b[])',
            '[]', 'grouped'],
        ['{"b":[]}', 'select(false or .b[ ]?)',
            '[]', 'select-spaced'],
        ['{"b":3}', 'false or .b[]?',
            '[]', 'optional-scalar'],
        ['{"b":[false,1,null,true]}', 'false or .b[]',
            '[false,true,false,true]', 'ordered'],
        ['{"b":[false,1]}', '.b[] and true',
            '[false,true]', 'left-and'],
        ['{"b":[]}', 'false or true and .b[]',
            '[]', 'nested-chain'],
        ['{"b":3}', 'true or .b[]',
            '[true]', 'short-circuit'],
        ['{"b":[1,false,2]}', 'select(false or .b[])',
            '[{"b":[1,false,2]},{"b":[1,false,2]}]', 'select-duplicates'],
        ['{}', 'false or [1,2][]',
            '[true,true]', 'array-constructor'],
        ['{}', 'false or [][]',
            '[]', 'empty-constructor'],
        ['{}', 'false or (null)[]?',
            '[]', 'grouped-source'],
        ['{}', '(if false or true then [2,3] else [] end)[]',
            '[2,3]', 'grouped-whole-control'],
    ) {
        my ($input, $filter, $expected, $name) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            $json->decode($expected), $name);
    }
};

subtest 'computed slice sources and constructor predicate streams' => sub {
    my $json = JSON::PP->new;
    for my $case (
        ['{"i":0}', '[.a[.i][0:1]]',
            '[[null]]', 'slice-null-array'],
        ['{"i":0}', '{x:.a[.i][0:1]}',
            '[{"x":null}]', 'slice-null-object'],
        ['{"i":0}', '.a[.i][0:1] == null',
            '[true]', 'slice-null-comparison'],
        ['{"i":0}', 'select(.a[.i][0:1] == null)',
            '[{"i":0}]', 'slice-null-select'],
        ['{"i":1,"a":[[0],[2,3]]}', '[.a[.i][0:1]]',
            '[[[2]]]', 'slice-numeric'],
        ['{"key":"a","a":[1,2]}', '[.[.key][0:1]]',
            '[[[1]]]', 'slice-root-key'],
        ['{"i":0,"stop":2,"a":[[0,1,2,3]]}', '[.a[.i][1:.stop]]',
            '[[[1]]]', 'slice-original-bounds'],
        ['{"i":0,"a":42}', '[.a[.i][0:empty]]',
            '[[]]', 'slice-bound-empty'],
        ['{"i":0,"a":42}', '[.a[.i]?[0:1]]',
            '[[]]', 'slice-source-optional-empty'],
        ['{"i":0,"a":[false]}', '[.a[.i][0:1]?]',
            '[[]]', 'slice-optional-target'],
        ['{"i":0,"a":[[{"b":3},{"b":4}]]}', '[.a[.i][0:1][0].b]',
            '[[3]]', 'slice-chain'],
        ['{"i":0}', '{x:(false or .a != .b[.i])}',
            '[{"x":false}]', 'predicate-object'],
        ['{"i":0}', '[false or .a != .b[.i]]',
            '[[false]]', 'predicate-array'],
        ['{"b":[]}', '[false or .b[]?, 42]',
            '[[42]]', 'predicate-empty-array'],
        ['{"b":[]}', '{x:(false or .b[]?), y:42}',
            '[]', 'predicate-empty-object'],
        ['{"a":1,"b":[2,1,3]}', '{x:(false or .a != .b[])}',
            '[{"x":true},{"x":false},{"x":true}]', 'predicate-ordered-object'],
        ['{"b":[false,1,null,true]}', '[false or .b[]]',
            '[[false,true,false,true]]', 'predicate-ordered-array'],
        ['{"b":3}', '{x:(true or .b[])}',
            '[{"x":true}]', 'predicate-short-circuit'],
        ['{}', '{x:(false or true), y:[1,2]}',
            '[{"x":true,"y":[1,2]}]', 'predicate-ordinary-control'],
    ) {
        my ($input, $filter, $expected, $name) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            $json->decode($expected), $name);
    }
};

subtest 'conditional branch logical predicates preserve streams' => sub {
    my $json = JSON::PP->new;
    for my $case (
        ['{"i":0}', 'if true then (false or .a != .b[.i]) else false end',
            '[false]', 'then-computed'],
        ['{"i":0}', 'if false then true else (false or .a != .b[.i]) end',
            '[false]', 'else-computed'],
        ['{"i":0}', 'if false then true elif true then (false or .a != .b[.i]) else true end',
            '[false]', 'elif-computed'],
        ['{"a":1,"b":[2,1,3]}', 'if true then (false or .a != .b[]) else null end',
            '[true,false,true]', 'then-multiple'],
        ['{"b":[false,1,null,true]}', 'if false then null else (true and .b[]) end',
            '[false,true,false,true]', 'else-multiple'],
        ['{"b":[]}', 'if true then (false or .b[]?) else 42 end',
            '[]', 'then-empty'],
        ['{"b":[]}', 'if false then 42 else (true and .b[]?) end',
            '[]', 'else-empty'],
        ['{"b":[]}', '[if true then (false or .b[]?) else 42 end, 7]',
            '[[7]]', 'then-constructor'],
        ['{}', 'if false then 42 else (false or 2 == (1, 2, 3)) end',
            '[false,true,false]', 'else-grouped-stream'],
        ['{"b":3}', 'if true then (true or .b[]) else false end',
            '[true]', 'then-or-short-circuit'],
        ['{"b":3}', 'if false then true else (false and .b[]) end',
            '[false]', 'else-and-short-circuit'],
        ['{}', 'if true then (false or true) else null end',
            '[true]', 'ordinary-logic'],
        ['{"a":3}', 'if false then null else (.a > 1) end',
            '[true]', 'ordinary-compare'],
        ['{"a":[{"b":1},{"b":2}]}', 'if true then .a.b else null end',
            '[1,2]', 'retained-v2-array-projection'],
    ) {
        my ($input, $filter, $expected, $name) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            $json->decode($expected), $name);
    }
};

subtest 'bound variables in nested comparison predicates' => sub {
    my $json = JSON::PP->new;
    for my $case (
        ['{}', '.a != $x',
            '[false]', 'variable-direct', 'null'],
        ['{}', 'false or .a != $x',
            '[false]', 'variable-or', 'null'],
        ['{}', 'select(false or .a != $x)',
            '[]', 'variable-select', 'null'],
        ['{"a":1}', 'select(false or .a != $x)',
            '[{"a":1}]', 'variable-select-true', 'null'],
        ['{}', 'true and ($x == .a)',
            '[true]', 'variable-lhs-and', 'null'],
        ['{}', '{matched:(false or .a != $x)}',
            '[{"matched":false}]', 'variable-constructor', 'null'],
        ['{}', 'if true then (false or .a != $x) else true end',
            '[false]', 'variable-conditional', 'null'],
        ['{"a":2}', 'false or .a == $x.v[1]',
            '[true]', 'variable-value-path', '{"v":[1,2]}'],
        ['{}', 'true or .a == $x.v[0]',
            '[true]', 'variable-lazy-rhs', '{"v":[1,2]}'],
    ) {
        my ($input, $filter, $expected, $name, $binding) = @$case;
        my $engine = defined($binding)
            ? JQ::Lite->new(vars => { x => $json->allow_nonref->decode($binding) })
            : $jq;
        is_deeply([$engine->run_query($input, $filter)],
            $json->decode($expected), $name);
    }
};

subtest 'grouped integer slice sources preserve null and empty streams' => sub {
    my $json = JSON::PP->new;
    for my $case (
        ['{}', '[.a[(0)][0:1]]',
            '[[null]]', 'grouped-slice-array'],
        ['{}', '{x:.a[(0)][0:1]}',
            '[{"x":null}]', 'grouped-slice-object'],
        ['{}', '.a[(0)][0:1] == null',
            '[true]', 'grouped-slice-compare'],
        ['{}', 'select(.a[(0)][0:1] == null)',
            '[{}]', 'grouped-slice-select'],
        ['{}', '[.a[0][0:1]]',
            '[[null]]', 'grouped-slice-ungrouped-control'],
        ['{}', '[.a[(empty)][0:1]]',
            '[[]]', 'grouped-slice-empty-control'],
        ['{"a":[[10,20],[30,40]]}', '[.a[ (( -1 )) ][0:1]]',
            '[[[30]]]', 'grouped-slice-nested-parens'],
        ['null', '[. [(0)][0:1]]',
            '[[null]]', 'grouped-slice-spaced-root'],
        ['{"a":4}', '[.a[(0)]?[0:1]]',
            '[[]]', 'grouped-slice-optional-invalid'],
        ['{}', '[.a[(0)]?[0:1]]',
            '[[null]]', 'grouped-slice-optional-null'],
        ['{"stop":2,"a":[[10,20,30]]}', '[.a[(0)][0:.stop]]',
            '[[[10,20]]]', 'grouped-slice-bounds-original'],
        ['{"a":[[10,20,30]]}', '[.a[(0)][0:2][1:2]]',
            '[[[20]]]', 'grouped-slice-consecutive'],
        ['{"a":[[{"b":7}]]}', '[.a[(0)][0:1][0].b]',
            '[[7]]', 'grouped-slice-chain'],
    ) {
        my ($input, $filter, $expected, $name, $binding) = @$case;
        my $engine = defined($binding)
            ? JQ::Lite->new(vars => { x => $json->allow_nonref->decode($binding) })
            : $jq;
        is_deeply([$engine->run_query($input, $filter)],
            $json->decode($expected), $name);
    }
};

subtest 'deeply nested slice bounds preserve value streams' => sub {
    my $json = JSON::PP->new;
    for my $case (
        ['{"s":[1],"t":[0]}', '[.a[0:.s[.t[0]]]]',
            '[[null]]', 'array-null'],
        ['{"s":[1],"t":[0]}', '{x:.a[0:.s[.t[0]]]}',
            '[{"x":null}]', 'object-null'],
        ['{"s":[1],"t":[0]}', '.a[0:.s[.t[0]]] == null',
            '[true]', 'comparison-null'],
        ['{"s":[1],"t":[0]}', 'select(.a[0:.s[.t[0]]] == null)',
            '[{"s":[1],"t":[0]}]', 'select-null'],
        ['{"a":[0,1,2,3],"s":[1],"t":[0]}', '[.a[.s[.t[0]]:3]]',
            '[[[1,2]]]', 'start'],
        ['{"a":[0,1,2,3],"s":[2],"t":[0]}', '[.a[0:.s[.t[0]]]]',
            '[[[0,1]]]', 'end'],
        ['{"a":42,"s":[1],"t":[0]}', '[.a[0:(empty | .s[.t[0]])]]',
            '[[]]', 'nested-empty'],
        ['{"a":42,"s":[1],"t":[0]}', '[.a[(empty | .s[.t[0]]):1]]',
            '[[]]', 'empty-start'],
        ['{"s":[1],"t":[0]}', '[.a[0:(.s[.t[0]], 2)]]',
            '[[null,null]]', 'multiple'],
        ['{"a":42,"s":[1],"t":[0]}', '[.a[0:.s[.t[0]]]?]',
            '[[]]', 'optional'],
        ['{"s":[1],"t":{"x]:\\"":0}}', '[.a[0:.s[.t["x]:\\""]]]]',
            '[[null]]', 'literal-key'],
        ['{"s":[1],"t":[0]}', '[.a[0:({bound:.s[.t[0]]} | .bound)]]',
            '[[null]]', 'selector-object'],
        ['{"a":[0,1,2,3],"s":[2],"t":[0]}', '[.a[0:.s[.t[0]]][1:2]]',
            '[[[1]]]', 'previous-slice'],
        ['{"a":[{},{"b":[3,4]}],"s":[1],"t":[0]}', '[.a[].b[0:.s[.t[0]]]]',
            '[[null,[3]]]', 'iterator-source'],
        ['{"a":[{"x":3},{"x":4}],"s":[1],"t":[0]}', '[.a[0:.s[.t[0]]][0].x]',
            '[[3]]', 'post-index'],
    ) {
        my ($input, $filter, $expected, $name) = @$case;
        is_deeply([$jq->run_query($input, $filter)],
            $json->decode($expected), $name);
    }
};

done_testing;
