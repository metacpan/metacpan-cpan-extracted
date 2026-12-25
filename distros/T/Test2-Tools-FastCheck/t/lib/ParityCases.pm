package ParityCases;

use v5.36;

# One-to-one with author/parity/cases.mjs: same names, same arbitraries

use Exporter 'import';
use Test2::Tools::FastCheck;
use Test2::Tools::FastCheck::Util qw(INFINITY MAX_SAFE_INTEGER NEG_ZERO);

our @EXPORT = qw(parity_cases);

sub _int ($min, $max) { fc->integer(min => $min, max => $max) }

sub _append ($tuple) {
    return $tuple->[-1] > 10 ? fc->nat->map(sub ($n) { [ @$tuple, $n ] }) : undef;
}

sub _tree_of (%constraints) {
    return fc->letrec(sub ($tie) {
        return {
            tree => fc->oneof(\%constraints, $tie->('leaf'), $tie->('node')),
            node => fc->record([ map { $_ => $tie->('tree') } qw(a b c) ]),
            leaf => fc->nat(21),
        };
    })->{tree};
}

# Links between entities replaced by names, or the output would grow exponentially
sub _graph_view ($graph) {
    my %names;

    for my $type (keys %$graph) {
        $names{ $graph->{$type}[$_] } = "<$type#$_>" for 0 .. $#{ $graph->{$type} };
    }

    my $view;
    $view = sub ($v) {
        ref $v ? $names{$v} // [ map { $view->($_) } @$v ] : $v;
    };

    return {
        map {
            $_ => [
                map {
                    my $e = $_;
                    +{ map { $_ => $view->($e->{$_}) } keys %$e }
                } @{ $graph->{$_} }
            ]
        } keys %$graph
    };
}

sub _parse_json ($s) { JSON::PP->new->allow_nonref->boolean_values(!!0, !!1)->decode($s) }

# name => sub { $arb } or name => [ sub { $arb }, sub ($value) { $view } ]
sub parity_cases () {
    my $nan         = INFINITY - INFINITY;
    my @graph_types = [ node => [ id => fc->string(size => 'xsmall') ] ];
    my @compare     = sub ($f) { [ $f->(1, 2), $f->(2, 1), $f->(1, 1) ] };
    my $big         = sub ($n) { Math::BigInt->new(2)->bpow($n) };
    my $email       = qr/^[a-zA-Z0-9_.+-]+@[a-zA-Z0-9-]+\.[a-zA-Z0-9-.]+$/;

    return (
        integer                => sub { fc->integer },
        'integer 0..0'         => sub { _int(0, 0) },
        'integer 1..2**32'     => sub { _int(1, 2 ** 32) },
        'integer -5..10'       => sub { _int(-5, 10) },
        'integer 100..5000'    => sub { _int(100, 5000) },
        'integer -5000..-100'  => sub { _int(-5000, -100) },
        'integer safe'         => sub { _int(-MAX_SAFE_INTEGER, MAX_SAFE_INTEGER) },
        'integer 2**40..2**45' => sub { _int(2 ** 40, 2 ** 45) },
        nat                    => sub { fc->nat },
        'nat 1000'             => sub { fc->nat(1000) },
        max_safe_integer       => sub { fc->max_safe_integer },
        max_safe_nat           => sub { fc->max_safe_nat },
        big_int                => sub { fc->big_int },
        'big_int min'          => sub { fc->big_int(min => $big->(16)) },
        'big_int max'          => sub { fc->big_int(max => $big->(64)) },
        'big_int min max'      => sub { fc->big_int(min => $big->(16), max => $big->(64)) },
        'big_int negative'     => sub { fc->big_int(min => -$big->(80), max => -5) },
        'big_int small'        => sub { fc->big_int(-3, 12) },
        boolean                => sub { fc->boolean },
        constant               => sub { fc->constant('x') },
        constant_from          => sub { fc->constant_from('a', 1, undef, 'b', !!1, 2.5) },
        map_to_constant        => sub {
            fc->map_to_constant(
                { num => 26, build => sub ($v) { chr($v + 97) } },
                { num => 10, build => sub ($v) { chr($v + 48) } }
            );
        },
        filter => sub {
            fc->nat->filter(sub ($n) { $n % 3 != 0 });
        },
        map => sub {
            fc->nat->map(sub ($n) { "$n" });
        },
        'map unmapper' => sub {
            fc->nat->map(
                sub ($n) { "$n" },
                sub ($s) {
                    $s =~ /\A\d+\z/ or die;
                    $s + 0;
                }
            );
        },
        chain => sub {
            fc->nat(20)->chain(sub ($n) { fc->clone(fc->nat($n), $n) });
        },
        'chain array' => sub {
            fc->nat(5)
                ->chain(
                    sub ($n) { fc->array(fc->nat(100), min_length => $n, max_length => $n + 3) }
                );
        },
        chain_until => sub {
            fc->chain_until(
                fc->nat->map(sub ($n) { [$n] }),
                \&_append
            );
        },
        no_bias              => sub { fc->no_bias(fc->integer) },
        no_shrink            => sub { fc->no_shrink(fc->integer) },
        limit_shrink         => sub { fc->limit_shrink(fc->nat, 4) },
        'limit_shrink array' => sub { fc->limit_shrink(fc->array(fc->nat), 7) },
        tuple                => sub { fc->tuple(fc->nat, fc->string, fc->boolean) },
        'tuple empty'        => sub { fc->tuple },
        clone                => sub { fc->clone(fc->nat, 2) },
        'clone array'        => sub { fc->clone(fc->array(fc->nat(9)), 3) },
        option               => sub { fc->option(fc->nat) },
        'option freq nil'    => sub { fc->option(fc->string, freq => 2, nil => 'none') },
        oneof                => sub {
            fc->oneof(
                fc->nat,
                fc->string(unit => 'grapheme-ascii', min_length => 1, max_length => 1)
            );
        },
        'oneof weighted' => sub {
            fc->oneof(
                { weight => 1, arbitrary => fc->nat },
                {
                    weight    => 5,
                    arbitrary =>
                        fc->string(unit => 'grapheme-ascii', min_length => 1, max_length => 1)
                },
            );
        },
        'oneof cross shrink' =>
            sub { fc->oneof({ with_cross_shrink => 1 }, fc->boolean, fc->nat, fc->array(fc->nat)) },
        'letrec chain' => sub {
            fc->letrec(sub ($tie) {
                return {
                    tree =>
                        fc->nat(1)->chain(sub ($id) { $id == 0 ? $tie->('leaf') : $tie->('node') }),
                    node => fc->record([ left => $tie->('tree'), right => $tie->('tree') ]),
                    leaf => fc->nat(21),
                };
            })->{tree};
        },
        'letrec max_depth'         => sub { _tree_of(with_cross_shrink => 1, max_depth => 2) },
        'letrec depth_size'        => sub { _tree_of(with_cross_shrink => 1, depth_size => 'small') },
        'letrec depth_size xsmall' => sub { _tree_of(depth_size => 'xsmall') },
        'letrec depth_size number' => sub { _tree_of(depth_size => 3, max_depth => 5) },
        'letrec depth_identifier'  => sub {
            fc->letrec(sub ($tie) {
                my @depth_identifier = (depth_identifier => fc->create_depth_identifier);

                return {
                    list => fc->array(
                        fc->oneof({@depth_identifier}, fc->nat(9), $tie->('list')),
                        @depth_identifier
                    )
                };
            })->{list};
        },
        memo => sub {
            my $node;
            my $tree = fc->memo(sub ($n) {
                $n <= 1 ? fc->nat(9) : fc->oneof(fc->nat(9), $node->($n));
            });

            $node = fc->memo(sub ($n) { $n <= 1 ? fc->nat(9) : fc->tuple($tree->(), $tree->()) });

            return $tree->(4);
        },
        array                   => sub { fc->array(fc->nat) },
        'array lengths'         => sub { fc->array(fc->integer, min_length => 2, max_length => 5) },
        'array max_length'      => sub { fc->array(fc->nat, max_length => 30) },
        'array xsmall'          => sub { fc->array(fc->nat, size => 'xsmall') },
        'array medium'          => sub { fc->array(fc->nat(9), size => 'medium') },
        'array +1'              => sub { fc->array(fc->nat(9), size => '+1') },
        'array size max'        => sub { fc->array(fc->nat(9), max_length => 40, size => 'max') },
        'array of arrays'       => sub { fc->array(fc->array(fc->string)) },
        unique_array            => sub { fc->unique_array(fc->nat) },
        'unique_array narrow'   => sub { fc->unique_array(fc->nat(6), min_length => 3) },
        'unique_array selector' => sub {
            fc->unique_array(
                fc->tuple(fc->nat(9), fc->string),
                selector => sub ($t) { $t->[0] }
            );
        },
        'unique_array comparator' => sub {
            fc->unique_array(fc->nat(50), comparator => sub ($x, $y) { $x % 7 == $y % 7 });
        },
        'unique_array SameValue' =>
            sub { fc->unique_array(fc->double(min => -1, max => 1), comparator => 'SameValue') },
        'unique_array SameValueZero' => sub {
            fc->unique_array(
                fc->constant_from(0, NEG_ZERO, $nan, 1, 'a'),
                comparator => 'SameValueZero'
            );
        },
        'unique_array IsStrictlyEqual' => sub {
            fc->unique_array(
                fc->constant_from(0, NEG_ZERO, $nan, 1, 'a'),
                comparator => 'IsStrictlyEqual'
            );
        },
        sparse_array               => sub { fc->sparse_array(fc->nat) },
        'sparse_array no trailing' => sub { fc->sparse_array(fc->nat, no_trailing_hole => 1) },
        'sparse_array constraints' => sub {
            fc->sparse_array(
                fc->nat,
                min_num_elements => 2,
                max_num_elements => 5,
                max_length       => 20
            );
        },
        subarray           => sub { fc->subarray([ 0 .. 9, 0 .. 3 ]) },
        'subarray lengths' =>
            sub { fc->subarray([ 'a' .. 'f' ], min_length => 2, max_length => 4) },
        shuffled_subarray           => sub { fc->shuffled_subarray([ 0 .. 9, 0 .. 3 ]) },
        'shuffled_subarray full'    => sub { fc->shuffled_subarray([ 1 .. 6 ], min_length => 6) },
        string                      => sub { fc->string },
        'string lengths'            => sub { fc->string(min_length => 3, max_length => 8) },
        'string grapheme'           => sub { fc->string(unit => 'grapheme') },
        'string grapheme-composite' => sub { fc->string(unit => 'grapheme-composite') },
        'string binary'             => sub { fc->string(unit => 'binary') },
        'string binary-ascii'       => sub { fc->string(unit => 'binary-ascii') },
        'string custom unit'        => sub { fc->string(unit => fc->constant_from('ab', 'c', 'bc')) },
        'string medium'             => sub { fc->string(size => 'medium') },
        base64_string               => sub { fc->base64_string },
        'base64_string lengths'     => sub { fc->base64_string(min_length => 5, max_length => 17) },
        mixed_case                  =>
            sub { fc->mixed_case(fc->constant('cCbAabBAcaBCcCACcABaCAaAabBACaBcBb')) },
        'mixed_case string' =>
            sub { fc->mixed_case(fc->string(unit => fc->constant_from('a', 'b', 'c'))) },
        'mixed_case long'   => sub { fc->mixed_case(fc->constant('abcdefghij' x 8)) },
        'mixed_case toggle' => sub {
            fc->mixed_case(
                fc->string(unit => fc->constant_from('a', '1')),
                toggle_case  => sub ($c) { $c eq '1' ? '!' : $c eq '!' ? '1' : $c },
                untoggle_all => sub ($s) { $s =~ tr/!/1/r },
            );
        },
        lorem             => sub { fc->lorem },
        'lorem max_count' => sub { fc->lorem(max_count => 3) },
        'lorem sentences' => sub { fc->lorem(mode => 'sentences') },
        double            => sub { fc->double },
        'double -1..1'    => sub { fc->double(min => -1, max => 1) },
        'double below -0' =>
            sub { fc->double(min => -1, max => -0.0, max_excluded => 1, no_nan => 1) },
        'double above -0'      => sub { fc->double(min => -0.0, max => 1e-323, no_nan => 1) },
        'double 0..1 excluded' => sub {
            fc->double(min => 0, max => 1, min_excluded => 1, max_excluded => 1, no_nan => 1);
        },
        'double finite'           => sub { fc->double(no_default_infinity => 1, no_nan => 1) },
        'double no_integer'       => sub { fc->double(no_integer => 1) },
        'double no_integer range' =>
            sub { fc->double(no_integer => 1, min => -10, max => 1e300) },
        float                  => sub { fc->float },
        'float 0..1'           => sub { fc->float(min => 0, max => 1, no_nan => 1) },
        'float no_integer'     => sub { fc->float(no_integer => 1, no_default_infinity => 1) },
        uuid                   => sub { fc->uuid },
        'uuid 4'               => sub { fc->uuid(version => 4) },
        'uuid 1,7'             => sub { fc->uuid(version => [ 1, 7 ]) },
        ulid                   => sub { fc->ulid },
        ip_v4                  => sub { fc->ip_v4 },
        ip_v4_extended         => sub { fc->ip_v4_extended },
        ip_v6                  => sub { fc->ip_v6 },
        domain                 => sub { fc->domain },
        'domain medium'        => sub { fc->domain(size => 'medium') },
        email_address          => sub { fc->email_address },
        'email_address medium' => sub { fc->email_address(size => 'medium') },
        web_authority          => sub { fc->web_authority },
        'web_authority all'    => sub {
            fc->web_authority(
                with_user_info      => 1,
                with_port           => 1,
                with_ip_v4          => 1,
                with_ip_v6          => 1,
                with_ip_v4_extended => 1
            );
        },
        web_segment          => sub { fc->web_segment },
        web_fragments        => sub { fc->web_fragments },
        web_query_parameters => sub { fc->web_query_parameters },
        web_path             => sub { fc->web_path },
        'web_path large'     => sub { fc->web_path(size => 'medium') },
        web_url              => sub { fc->web_url },
        'web_url all'        => sub {
            fc->web_url(
                with_fragments        => 1,
                with_query_parameters => 1,
                valid_schemes         => [ 'ftp', 'https' ],
                authority_settings    => { with_port => 1, size => '-1' },
            );
        },
        record            => sub { fc->record([ k1 => fc->nat, k2 => fc->string ]) },
        'record optional' =>
            sub { fc->record([ k1 => fc->nat, k2 => fc->nat ], required_keys => []) },
        'record required_keys' => sub {
            fc->record(
                [ b => fc->nat, a => fc->option(fc->nat), c => fc->boolean ],
                required_keys => ['a']
            );
        },
        dictionary        => sub { fc->dictionary(fc->string, fc->nat) },
        'dictionary keys' => sub {
            fc->dictionary(
                fc->constant_from('a' .. 'd'),
                fc->nat,
                min_keys => 1,
                max_keys => 3
            );
        },
        object             => sub { fc->object },
        'object max_depth' => sub { fc->object(max_depth => 1, max_keys => 3) },
        anything           => sub { fc->anything },
        'anything options' => sub {
            fc->anything(
                key               => fc->constant_from('k', 'l'),
                values            => [ fc->nat, fc->boolean ],
                with_big_int      => 1,
                with_sparse_array => 1,
                depth_size        => 'medium',
                size              => 'xsmall',
            );
        },
        json_value             => sub { fc->json_value },
        'json_value max_depth' =>
            sub { fc->json_value(max_depth => 1, string_unit => 'grapheme-ascii') },
        json => [ sub { fc->json }, \&_parse_json ],
        func =>
            [ sub { fc->func(fc->nat) }, sub ($f) { [ $f->(), $f->(1), $f->(1, 2), $f->([3]) ] } ],
        compare_func         => [ sub { fc->compare_func }, @compare ],
        compare_boolean_func => [ sub { fc->compare_boolean_func }, @compare ],
        iterator             => [ sub { fc->iterator(fc->nat) }, sub ($it) { [ $it->take(4) ] } ],
        'iterator bounds'    => [
            sub { fc->iterator(fc->string, min_length => 1, max_length => 3) },
            sub ($it) { [ $it->take(9) ] }
        ],
        'iterator infinite' => [
            sub { fc->iterator(fc->nat(9), min_length => INFINITY) },
            sub ($it) { [ $it->take(6) ] }
        ],
        gen         => [ sub { fc->gen }, sub ($g) { [ $g->('integer'), $g->('integer') ] } ],
        'gen mixed' => [
            sub { fc->gen },
            sub ($g) {
                my $n     = $g->('nat', max => 5);
                my @items = map { $g->('string', max_length => 3) } 1 .. $n;
                return [ $n, \@items, $g->('boolean') ];
            },
        ],
        'gen in array' => [
            sub { fc->array(fc->gen, max_length => 3) },
            sub ($gs) {
                [
                    map {
                        my $g = $_;
                        [ $g->('nat'), $g->('nat', 9) ]
                    } @$gs
                ]
            },
        ],
        'context in tuple' => [
            sub { fc->tuple(fc->context, fc->nat) },
            sub ($t) {
                my ($c, $n) = @$t;
                $c->log("v$n");
                [ $c->size, $n ];
            },
        ],
        'entity_graph successor' => [
            sub {
                fc->entity_graph(
                    @graph_types,
                    {
                        node =>
                            { next => { arity => '0-1', type => 'node', strategy => 'successor' } }
                    }
                );
            },
            \&_graph_view
        ],
        'entity_graph many' => [
            sub {
                fc->entity_graph(
                    @graph_types,
                    { node => { links => { arity => 'many', type => 'node' } } }
                );
            },
            \&_graph_view
        ],
        'entity_graph inverse' => [
            sub {
                fc->entity_graph(
                    [ employee => { name => fc->nat(99) }, team => { label => fc->nat(99) } ],
                    {
                        employee => [
                            team => { arity => '1', type => 'team' },
                            boss =>
                                { arity => '0-1', type => 'employee', strategy => 'successor' },
                        ],
                        team => {
                            members => {
                                arity                => 'inverse',
                                type                 => 'employee',
                                forward_relationship => 'team'
                            }
                        },
                    },
                    initial_pool_constraints => {
                        team     => { max_length => 0 },
                        employee => { min_length => 1, max_length => 3 }
                    },
                    unicity_constraints => { team => sub ($t) { $t->{label} } },
                );
            },
            \&_graph_view
        ],
        'entity_graph exclusive' => [
            sub {
                fc->entity_graph(
                    [
                        user    => { id => fc->nat(9) },
                        profile => { bio => fc->string(size => 'xsmall') }
                    ],
                    [
                        user => [
                            profile =>
                                { arity => '1', type => 'profile', strategy => 'exclusive' },
                            others => { arity => 'many', type => 'user' },
                        ],
                        profile => [],
                    ],
                );
            },
            \&_graph_view
        ],
        're email'             => sub { fc->string_matching($email) },
        're email max_length'  => sub { fc->string_matching($email, max_length => 10) },
        're unanchored'        => sub { fc->string_matching(qr/foo|b[^x]r|(?:z{2,3}y?)*/) },
        're escapes'           => sub { fc->string_matching(qr/^\d+\s\w\W\D\S.\x41\x{1f431}\n[^\d\s]$/) },
        're groups'            => sub { fc->string_matching(qr/^(a|b(?:c|)|(?<n>d+)){1,4}?$/) },
        're groups max_length' =>
            sub { fc->string_matching(qr/^(a|bb(?:c|)|(?<n>d+)){1,4}x{2,}y?$/, max_length => 9) },
        're property' =>
            sub { fc->string_matching(qr/^\p{Script=Thai}{2}\p{ASCII_Hex_Digit}\P{ASCII}$/) },
        're xsmall' => sub { fc->string_matching(qr/^[\w-]*$/, size => 'xsmall') },
    );
}

1;
