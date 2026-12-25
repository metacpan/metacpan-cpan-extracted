package Test2::Tools::FastCheck::Arbitrary::Function;

use v5.36;

# Ported from src/arbitrary/{func,compareFunc,compareBooleanFunc,gen,iterator}.ts,
# src/arbitrary/_internals/{Generator,Iterator}Arbitrary.ts and
# src/arbitrary/_internals/builders/{CompareFunctionArbitrary,GeneratorValue,StableArbitraryGenerator}*.ts

use Exporter 'import';
use Scalar::Util qw(blessed refaddr reftype);
use Test2::Tools::FastCheck::Arbitrary qw(is_arbitrary);
use Test2::Tools::FastCheck::Arbitrary::Array qw(array);
use Test2::Tools::FastCheck::Arbitrary::Integer qw(integer);
use Test2::Tools::FastCheck::Arbitrary::Tuple qw(tuple tuple_shrink);
use Test2::Tools::FastCheck::Arbitrary::Wrappers qw(no_shrink);
use Test2::Tools::FastCheck::Callable;
use Test2::Tools::FastCheck::Size qw(max_generated_length_from_size);
use Test2::Tools::FastCheck::Stringify qw(hash stringify);
use Test2::Tools::FastCheck::Util
    qw(INFINITY MAX_SAFE_INTEGER fail is_integer parse_options same_value);
use Test2::Tools::FastCheck::Value qw(clone_if_needed);

our @EXPORT_OK = qw(func compare_func compare_boolean_func gen iterator);

sub _seen_values ($recorded) {
    map { "$_ => " . stringify($recorded->{$_}) } sort keys %$recorded;
}

sub _print_function (@lines) {
    return join "\n", 'sub (@args) {', '  # With hash and stringify coming from fc',
         (map { "  $_" } @lines), '}';
}

# Pure function: the output only depends on the arguments
sub func ($arb) {
    return tuple(array($arb, min_length => 1), no_shrink(integer()))->map(
        sub ($data) {
            my ($outs, $seed) = @$data;
            my $producer;

            $producer = sub ($producer) {
                my %recorded;
                return Test2::Tools::FastCheck::Callable->new(
                    sub (@args) {
                        my $repr  = stringify(\@args);
                        my $value = $outs->[ hash("$seed$repr") % @$outs ];
                        $recorded{$repr} = $value;
                        return clone_if_needed($value);
                    },
                    clone     => sub { $producer->($producer) },
                    to_string => sub {
                        return _print_function(
                            (map { s/^/# /gmr } _seen_values(\%recorded)),
                            'my $outs = ' . stringify($outs) . ';',
                            "\$outs->[ hash('$seed' . stringify(\\\@args)) % \@\$outs ];",
                        );
                    },
                );
            };

            my $function = $producer->($producer);
            undef $producer;    # no cycle: the producer only receives itself as an argument

            return $function;
        }
    );
}

sub _compare_function ($cmp, $cmp_code) {
    return tuple(no_shrink(integer()), no_shrink(integer(min => 1, max => 0xffffffff)))
        ->map(sub ($data) {
            my ($seed, $hash_env_size) = @$data;

            my $producer = sub ($producer) {
                my %recorded;
                return Test2::Tools::FastCheck::Callable->new(
                    sub ($x, $y) {
                        my ($repr_x, $repr_y) = (stringify($x), stringify($y));
                        my $value = $cmp->(
                            hash("$seed$repr_x") % $hash_env_size,
                            hash("$seed$repr_y") % $hash_env_size
                        );

                        $recorded{"[$repr_x,$repr_y]"} = $value;
                        return $value;
                    },
                    clone     => sub { $producer->($producer) },
                    to_string => sub {
                        return _print_function(
                            (map { s/^/# /gmr } _seen_values(\%recorded)),
                            "my (\$h_a, \$h_b) = map { hash('$seed' . stringify(\$_)) % $hash_env_size } \@args;",
                            "$cmp_code;",
                        );
                    },
                );
            };

            return $producer->($producer);
        });
}

sub compare_func () {
    _compare_function(sub ($x, $y) { $x - $y }, '$h_a - $h_b');
}

sub compare_boolean_func () {
    _compare_function(sub ($x, $y) { $x < $y }, '$h_a < $h_b');
}

sub gen () { Test2::Tools::FastCheck::Arbitrary::Generator->new }

sub iterator ($arb, @args) {
    my $c = parse_options(
        'fc->iterator',
        [ qw(min_length max_length size no_default_infinity no_history) ],
        \@args
    );

    my $min_length = $c->{min_length} // 0;
    my $max_length = $c->{max_length} // ($c->{no_default_infinity} ? MAX_SAFE_INTEGER : INFINITY);

    for my $bound ([ min_length => $min_length ], [ max_length => $max_length ]) {
        fail("fc->iterator expects $bound->[0] to be a positive integer or infinity")
            if $bound->[1] < 0 || $bound->[1] != INFINITY && !is_integer($bound->[1] + 0);
    }

    fail('fc->iterator expects min_length to be smaller than or equal to max_length')
        if $min_length > $max_length;

    my $specified_max_length = defined $c->{max_length} && $max_length != INFINITY;

    my $max_generated_length =
        $min_length == INFINITY
        ? INFINITY
        : max_generated_length_from_size(
            $c->{size},
            $min_length,
            $max_length != INFINITY ? $max_length : MAX_SAFE_INTEGER,
            $specified_max_length
        );

    return bless {
        arb                  => $arb,
        history              => !$c->{no_history},
        min_length           => $min_length,
        max_length           => $max_length,
        max_generated_length => $max_generated_length,
    }, 'Test2::Tools::FastCheck::Arbitrary::Iterator';
}

package Test2::Tools::FastCheck::Arbitrary::Iterator;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary');

use Test2::Tools::FastCheck::Util qw(INFINITY);

sub _draw_target_length ($self, $mrng) {
    my ($min_length, $max_length, $max_generated_length) =
        @$self{ qw(min_length max_length max_generated_length) };
    return INFINITY if $min_length == INFINITY;
    return $mrng->next_int($min_length, $max_generated_length) if $max_length != INFINITY;

    my $drawn = $mrng->next_int($min_length - 1, $max_generated_length);
    return $drawn < $min_length ? INFINITY : $drawn;
}

sub _print ($num_seen, $num_target_values, $seen_values) {
    my $is_infinite = $num_target_values == INFINITY;

    if (!$seen_values) {
        return
            "iterator(# $num_seen emitted" . ($is_infinite ? '' : " over $num_target_values") . ')';
    }

    my @items     = map { Test2::Tools::FastCheck::Stringify::stringify($_) } @$seen_values;
    my $num_other = $is_infinite ? INFINITY : $num_target_values - $num_seen;

    push @items, '...' if $is_infinite;
    push @items, "... $num_other other" . ($num_other > 1 ? 's' : '')
        if !$is_infinite && $num_other > 0;

    return 'iterator(' . join(',', @items) . ')';
}

sub generate ($self, $mrng, $bias_factor) {
    my $applied_bias_factor =
        defined $bias_factor && $mrng->next_int(1, $bias_factor) == 1 ? $bias_factor : undef;
    my $target_length = $self->_draw_target_length($mrng);

    # Unlike the original, all the clones start from the same state even if $mrng
    # gets used by others in-between: they emit the same values
    my $initial_mrng = $mrng->clone;
    my ($arb, $history) = @$self{ qw(arb history) };

    my $producer = sub ($producer) {
        my $own_mrng = $initial_mrng->clone;
        my @seen_values;
        my $num_seen = 0;

        return Test2::Tools::FastCheck::Callable::Iterator->new(
            sub {
                return if $num_seen >= $target_length;

                my $value = $arb->generate($own_mrng, $applied_bias_factor)->value;
                ++$num_seen;
                push @seen_values, $value if $history;

                return $value;
            },
            clone     => sub { $producer->($producer) },
            to_string =>
                sub { _print($num_seen, $target_length, $history ? \@seen_values : undef) },
        );
    };

    return Test2::Tools::FastCheck::Value->new($producer->($producer));
}

package Test2::Tools::FastCheck::Arbitrary::Generator;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary');

use Scalar::Util qw(blessed refaddr reftype);

sub new ($class) { bless { cache => {} }, $class }

# Same call, same arbitrary: values can be preserved from one shrink to another
# only when the arbitrary they come from is the same one.
sub _is_equal ($x, $y, $depth = 0) {
    if (ref $x && ref $y) {
        return !!1 if refaddr($x) == refaddr($y);
        return !!0 if (blessed($x) // '') ne (blessed($y) // '') || $depth > 50;

        my $type = reftype $x;
        return !!0 if $type ne reftype $y;

        if ($type eq 'ARRAY') {
            return !!0 unless @$x == @$y;
            _is_equal($x->[$_], $y->[$_], $depth + 1) || return !!0 for 0 .. $#$x;
            return !!1;
        }

        if ($type eq 'HASH') {
            return !!0 unless keys %$x == keys %$y;
            exists $y->{$_} && _is_equal($x->{$_}, $y->{$_}, $depth + 1) || return !!0 for keys %$x;
            return !!1;
        }

        return !!0;
    }

    return Test2::Tools::FastCheck::Util::same_value($x, $y);
}

# $builder: a code reference, the name of a method of fc, or directly an arbitrary
sub _arbitrary_for ($self, $builder, $args) {
    if (Test2::Tools::FastCheck::Arbitrary::is_arbitrary($builder)) {
        Test2::Tools::FastCheck::Util::fail(
            'No arguments expected when passing an arbitrary to the function received from fc->gen'
        )
            if @$args;

        return $builder;
    }

    # Keeping the builder: its address must not be reused by another one
    my $entries = $self->{cache}{$builder} //= { builder => $builder, calls => [] };

    for my $call (@{ $entries->{calls} }) {
        return $call->{arb} if _is_equal($args, $call->{args});
    }

    my $arb = ref $builder ? $builder->(@$args) : Test2::Tools::FastCheck::API->$builder(@$args);
    push @{ $entries->{calls} }, { args => $args, arb => $arb };

    return $arb;
}

sub _build_value ($self, $mrng, $bias_factor, $pre_built_values) {
    my $local_mrng = $mrng->clone;
    my @history;
    my $context = { mrng => $mrng->clone, bias_factor => $bias_factor, history => \@history };

    my $function = Test2::Tools::FastCheck::Callable::Gen->new(
        sub ($builder, @args) {
            my $arb       = $self->_arbitrary_for($builder, \@args);
            my $pre_built = $pre_built_values->[@history];

            if ($pre_built && $pre_built->{arb} == $arb) {
                push @history, {%$pre_built};
                $local_mrng = $pre_built->{mrng}->clone;
                return $pre_built->{get_value}->();
            }

            my $g = $arb->generate($local_mrng, $bias_factor);

            push @history, {
                arb     => $arb,
                value   => $g->value_,
                context => $g->context,
                mrng    => $local_mrng->clone
            };

            return $g->value;
        },
        values => sub {
            map { $_->{value} } @history;
        },
        clone =>
            sub { $self->_build_value($context->{mrng}, $bias_factor, $pre_built_values)->value },
        to_string => sub {
            Test2::Tools::FastCheck::Stringify::stringify([ map { $_->{value} } @history ]);
        },
    );

    return Test2::Tools::FastCheck::Value->new($function, $context);
}

sub generate ($self, $mrng, $bias_factor) { $self->_build_value($mrng, $bias_factor, []) }

sub shrink ($self, $value, $context) {
    return Test2::Tools::FastCheck::Stream->nil unless defined $context;

    my ($mrng, $bias_factor) = @$context{ qw(mrng bias_factor) };
    my @history = @{ $context->{history} };

    return Test2::Tools::FastCheck::Arbitrary::Tuple::tuple_shrink(
        [ map { $_->{arb} } @history ],
        [ map { $_->{value} } @history ],
        [ map { $_->{context} } @history ],
    )
        ->map(sub ($shrunk) {
            my $values   = $shrunk->value;
            my $contexts = $shrunk->context;

            my @pre_built_values = map {
                my $value = $values->[$_];
                {
                    arb       => $history[$_]{arb},
                    value     => $value,
                    context   => $contexts->[$_],
                    mrng      => $history[$_]{mrng},
                    get_value => sub { Test2::Tools::FastCheck::Value::clone_if_needed($value) },
                };
            } 0 .. $#history;

            return $self->_build_value($mrng, $bias_factor, \@pre_built_values);
        });
}

1;
