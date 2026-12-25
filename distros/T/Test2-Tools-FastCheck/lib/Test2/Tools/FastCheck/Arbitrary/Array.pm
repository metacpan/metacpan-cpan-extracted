package Test2::Tools::FastCheck::Arbitrary::Array;

use v5.36;

# Ported from src/arbitrary/_internals/ArrayArbitrary.ts, src/arbitrary/array.ts,
# src/arbitrary/uniqueArray.ts, src/arbitrary/sparseArray.ts,
# src/arbitrary/_internals/implementations/{NoopSliced,SlicedBased}Generator.ts and
# src/arbitrary/_internals/helpers/{CustomEqual,StrictlyEqual,SameValue,SameValueZero}Set.ts

use parent 'Test2::Tools::FastCheck::Arbitrary';
use Exporter ();
use Test2::Tools::FastCheck::Arbitrary qw(is_arbitrary);
use Test2::Tools::FastCheck::Arbitrary::Integer qw(integer);
use Test2::Tools::FastCheck::Arbitrary::Tuple qw(tuple);
use Test2::Tools::FastCheck::Arbitrary::Wrappers qw(restricted_integer);
use Test2::Tools::FastCheck::Size qw(
    MAX_LENGTH_UPPER_BOUND depth_bias_from_size get_depth_context_for
    max_generated_length_from_size
);
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util
    qw(MAX_SAFE_INTEGER assert_unmappable fail floor_log2 max min parse_options);
use Test2::Tools::FastCheck::Value qw(clone_if_needed has_clone_method set_clone_method);

our @EXPORT_OK = qw(array unique_array sparse_array array_with_slices);

BEGIN {
    *import = \&Exporter::import
}

use constant {
    Value  => 'Test2::Tools::FastCheck::Value',
    Stream => 'Test2::Tools::FastCheck::Stream'
};

# Named parameters: arb, min_length, max_generated_length, max_length,
# depth_identifier, depth_bias, set_builder, custom_slices
sub new ($class, %args) {
    my ($min_length, $max_generated_length) = @args{ qw(min_length max_generated_length) };

    my $biased_max_length =
        $min_length == $max_generated_length
        ? $min_length
        : $min_length + floor_log2($max_generated_length - $min_length);

    return bless {
        %args,
        custom_slices     => $args{custom_slices} // [],
        length_arb        => integer(min => $min_length, max => $max_generated_length),
        depth_context     => get_depth_context_for($args{depth_identifier}),
        biased_max_length => $biased_max_length,
    }, $class;
}

sub _pre_filter ($self, $items) {
    my $set_builder = $self->{set_builder} or return $items;
    my $set         = $set_builder->();
    $set->try_add($_) for @$items;
    return $set->get_data;
}

sub _make_it_cloneable ($vs, $items) {
    return set_clone_method(
        $vs,
        sub {
            _make_it_cloneable([ map { $_->value } @$items ], $items);
        }
    );
}

sub _generate_n_items_no_duplicates ($self, $n, $mrng, $bias_factor_items) {
    my $num_skipped_in_row = 0;
    my $set                = $self->{set_builder}->();
    my $generator          =
        _sliced_generator($self->{arb}, $mrng, $self->{custom_slices}, $bias_factor_items);

    # Give up after too many duplicates: the arbitrary may not have enough values
    while ($set->size < $n && $num_skipped_in_row < $self->{max_generated_length}) {
        if ($set->try_add($generator->next)) {
            $num_skipped_in_row = 0;
        } else {
            ++$num_skipped_in_row;
        }
    }

    return $set->get_data;
}

sub _generate_n_items ($self, $n, $mrng, $bias_factor_items) {
    my $generator =
        _sliced_generator($self->{arb}, $mrng, $self->{custom_slices}, $bias_factor_items);
    $generator->attempt_exact($n);
    return [ map { $generator->next } 1 .. $n ];
}

sub _safe_generate_n_items ($self, $n, $mrng, $bias_factor_items) {
    my $method       = $self->{set_builder} ? '_generate_n_items_no_duplicates' : '_generate_n_items';
    my $depth_impact = max(0, $n - $self->{biased_max_length});

    # Restores the depth even if the generation throws
    local $self->{depth_context}{depth} = $self->{depth_context}{depth} + $depth_impact;
    return $self->$method($n, $mrng, $bias_factor_items);
}

sub _wrapper ($self, $items_raw, $shrunk_once, $items_raw_length_context, $start_index) {
    my $items     = $shrunk_once ? $self->_pre_filter($items_raw) : $items_raw;
    my $cloneable = grep { $_->{has_to_be_cloned} } @$items;
    my @vs        = map { $cloneable ? $_->value : $_->{value_} } @$items;

    _make_it_cloneable(\@vs, $items) if $cloneable;

    return Value->new(
        \@vs,
        {
            shrunk_once    => $shrunk_once,
            length_context => @$items_raw == @$items ? $items_raw_length_context : undef,
            items_contexts => [ map { $_->{context} } @$items ],
            start_index    => $start_index,
        }
    );
}

sub _depth_benefit ($self) {
    my $depth = $self->{depth_context}{depth};
    return 0 if $depth <= 0 || $self->{depth_bias} <= 0;
    return min(int((1 + $self->{depth_bias}) ** $depth) - 1, MAX_SAFE_INTEGER);
}

sub generate ($self, $mrng, $bias_factor) {
    my $length_arb = $self->{length_arb};
    my ($target_size, $bias_factor_items);
    my $depth_benefit = $self->_depth_benefit;

    if ($depth_benefit > 0 && $mrng->next_int(0, $depth_benefit) != 0) {
        $target_size       = $self->{min_length};
        $bias_factor_items = $bias_factor;
    } elsif (!defined $bias_factor) {
        $target_size = $length_arb->generate($mrng, undef)->value;
    } elsif ($self->{min_length} == $self->{max_generated_length}) {
        $target_size       = $length_arb->generate($mrng, undef)->value;
        $bias_factor_items = $bias_factor;
    } elsif ($mrng->next_int(1, $bias_factor) != 1) {
        $target_size = $length_arb->generate($mrng, undef)->value;
    } elsif ($mrng->next_int(1, $bias_factor) != 1) {
        $target_size       = $length_arb->generate($mrng, undef)->value;
        $bias_factor_items = $bias_factor;
    } else {
        $target_size       = $mrng->next_int($self->{min_length}, $self->{biased_max_length});
        $bias_factor_items = $bias_factor;
    }

    my $items = $self->_safe_generate_n_items($target_size, $mrng, $bias_factor_items);
    return $self->_wrapper($items, !!0, undef, 0);
}

sub can_shrink_without_context ($self, $value) {
    return !!0
        unless ref $value eq 'ARRAY'
        && $self->{min_length} <= @$value
        && @$value <= $self->{max_length};

    for my $index (0 .. $#$value) {
        return !!0
            unless exists $value->[$index]
            && $self->{arb}->can_shrink_without_context($value->[$index]);
    }

    return @{ $self->_pre_filter([ map { Value->new($_) } @$value ]) } == @$value;
}

# The items of a candidate, except the one being shrunk. Values which do not have
# to be cloned are immutable: they can be shared by all the candidates.
sub _items_provider ($value, $ctxs) {
    if (grep { ref $_ && has_clone_method($_) } @$value) {
        return sub ($from, $to) {
            map { Value->new(clone_if_needed($value->[$_]), $ctxs->[$_]) } $from .. $to;
        };
    }

    my @items;
    return sub ($from, $to) {
        @items = map { Value->new($value->[$_], $ctxs->[$_]) } 0 .. $#$value if !@items;
        return @items[ $from .. $to ];
    };
}

# Streams [ $items, $length_context, $start_index ]
#
# fast-check keeps the first item and recursively shrinks the others as if they
# were another array. The recursion got replaced by a loop on the number of items
# being kept, as each level would have to go through all the ones above it.
sub _shrink_impl ($self, $value, $context) {
    my $length = @$value;
    return Stream->nil if $length == 0;

    $context //=
        { shrunk_once => !!0, length_context => undef, items_contexts => [], start_index => 0 };

    my $ctxs       = $context->{items_contexts};
    my $min_length = $self->{min_length};
    my $items      = _items_provider($value, $ctxs);

    # Reduce the size, keeping the $num_kept first items and the last ones
    my $by_length = sub ($num_kept) {
        my $sub_length     = $length - $num_kept;
        my $length_context = $num_kept ? undef : $context->{length_context};

        my $skip_first =
            !$num_kept
            && $context->{shrunk_once}
            && !defined $length_context
            && $length > $min_length + 1 ? 1 : 0;

        return $self->{length_arb}->shrink($sub_length, $length_context)
            ->drop($skip_first)
            ->map(sub ($l) {
                return [
                    [ $items->(0, $num_kept - 1), $items->($length - $l->value, $length - 1) ],
                    $num_kept ? undef : $l->context,
                    0,
                ];
            });
    };

    my $by_item = sub ($num_kept, $index) {
        return $self->{arb}->shrink($value->[$index], $ctxs->[$index])->map(sub ($v) {
            return [
                [ $items->(0, $index - 1), $v, $items->($index + 1, $length - 1) ],
                undef,
                $num_kept ? 0 : $index
            ];
        });
    };

    my $num_kept = 0;
    my @pending  = (sub { $by_length->(0) });

    my $enqueue_items = sub {
        # Only the first one as long as the size can be reduced
        my $start = $num_kept ? $num_kept : $context->{start_index};
        my $end   = $length - $num_kept > $min_length ? $num_kept : $length - 1;
        my $kept  = $num_kept;

        push @pending, map {
            my $index = $_;
            sub { $by_item->($kept, $index) }
        } $start .. $end;
    };

    $enqueue_items->();

    my $current;
    return Stream->new(sub {
        while (1) {
            if ($current) {
                my $item = $current->();
                return $item if defined $item;
                $current = undef;
            }

            if (!@pending) {
                return undef if $num_kept >= $length - 1 || $length - $num_kept <= $min_length;

                ++$num_kept;
                my $kept = $num_kept;
                push @pending, sub { $by_length->($kept) };
                $enqueue_items->();
            }

            $current = (shift @pending)->();
        }
    });
}

sub shrink ($self, $value, $context) {
    return $self->_shrink_impl($value, $context)
        ->map(sub ($c) { $self->_wrapper($c->[0], !!1, $c->[1], $c->[2]) });
}

my @ARRAY_CONSTRAINTS = qw(min_length max_length size depth_identifier);

sub _build ($label, $arb, $c, %extra) {
    fail("$label expects to receive an arbitrary") unless is_arbitrary($arb);

    my $min_length = $c->{min_length} // 0;
    my $max_length = $c->{max_length} // MAX_LENGTH_UPPER_BOUND;
    my $specified  = defined $c->{max_length};
    fail("$label expects max_length to be greater than or equal to min_length")
        if $min_length > $max_length;

    return __PACKAGE__->new(
        arb                  => $arb,
        min_length           => $min_length,
        max_length           => $max_length,
        max_generated_length =>
            max_generated_length_from_size($c->{size}, $min_length, $max_length, $specified),
        depth_identifier => $c->{depth_identifier},
        depth_bias       => depth_bias_from_size($c->{size}, $specified),
        %extra,
    );
}

sub array ($arb, @args) {
    _build('fc->array', $arb, parse_options('fc->array', \@ARRAY_CONSTRAINTS, \@args));
}

# Internal: some sequences of items get generated more often than others
sub array_with_slices ($arb, $custom_slices, @args) {
    return _build(
        'fc->array',
        $arb,
        parse_options('fc->array', \@ARRAY_CONSTRAINTS, \@args),
        custom_slices => $custom_slices
    );
}

sub _set_builder_for ($c) {
    my $selector   = $c->{selector}   // sub ($v) { $v };
    my $comparator = $c->{comparator} // 'SameValue';

    if (ref $comparator eq 'CODE') {
        return sub { Test2::Tools::FastCheck::CustomEqualSet->new($selector, $comparator) };
    }

    fail("fc->unique_array received an unknown comparator '$comparator'")
        unless $comparator =~ /\A(?:SameValue|SameValueZero|IsStrictlyEqual)\z/;

    return sub { Test2::Tools::FastCheck::KeySet->new($selector, $comparator) };
}

sub unique_array ($arb, @args) {
    my $c =
        parse_options('fc->unique_array', [ @ARRAY_CONSTRAINTS, qw(selector comparator) ], \@args);
    my $array_arb  = _build('fc->unique_array', $arb, $c, set_builder => _set_builder_for($c));
    my $min_length = $c->{min_length} // 0;
    return $array_arb if $min_length == 0;

    return $array_arb->filter(sub ($tab) { @$tab >= $min_length });
}

# Arrays having holes: indexes for which exists($array->[$index]) is false
sub sparse_array ($arb, @args) {
    my $c = parse_options(
        'fc->sparse_array',
        [
            qw(size min_num_elements max_length max_num_elements no_trailing_hole depth_identifier)
        ],
        \@args
    );

    my $size             = $c->{size};
    my $min_num_elements = $c->{min_num_elements} // 0;
    my $max_length       = $c->{max_length}       // MAX_LENGTH_UPPER_BOUND;
    my $max_num_elements = $c->{max_num_elements} // $max_length;
    my $no_trailing_hole = $c->{no_trailing_hole};

    my $max_generated_num_elements = max_generated_length_from_size(
        $size,
        $min_num_elements,
        $max_num_elements,
        defined $c->{max_num_elements}
    );

    my $max_generated_length = max_generated_length_from_size(
        $size,
        $max_generated_num_elements,
        $max_length,
        defined $c->{max_length}
    );

    fail(
        'fc->sparse_array: the minimal number of non-hole elements cannot be higher than the maximal length of the array'
    ) if $min_num_elements > $max_length;

    fail(
        'fc->sparse_array: the minimal number of non-hole elements cannot be higher than the maximal number of non-holes'
    ) if $min_num_elements > $max_num_elements;

    my $without_trailing_hole = unique_array(
        tuple(
            restricted_integer(0, max($max_generated_length - 1, 0), max($max_length - 1, 0)),
            $arb
        ),
        size             => defined $c->{max_num_elements} || defined $size ? $size : '=',
        min_length       => $min_num_elements,
        max_length       => min($max_num_elements, $max_length),
        selector         => sub ($item) { $item->[0] },
        depth_identifier => $c->{depth_identifier},
    )->map(
        sub ($items) {
            my @array;
            $array[ $_->[0] ] = $_->[1] for @$items;
            return \@array;
        },
        sub ($value) {
            assert_unmappable(ref $value eq 'ARRAY');
            assert_unmappable(!$no_trailing_hole || !@$value || exists $value->[-1]);
            return [ map { exists $value->[$_] ? [ $_, $value->[$_] ] : () } 0 .. $#$value ];
        },
    );

    return $without_trailing_hole if $no_trailing_hole || $max_length == $min_num_elements;

    return tuple(
        $without_trailing_hole,
        restricted_integer($min_num_elements, $max_generated_length, $max_length)
    )->map(
        sub ($data) {
            my ($sparse, $target_length) = @$data;
            return $sparse if @$sparse >= $target_length;

            my @longer;
            exists $sparse->[$_] and $longer[$_] = $sparse->[$_] for 0 .. $#$sparse;
            $#longer                             = $target_length - 1;

            return \@longer;
        },
        sub ($value) {
            assert_unmappable(ref $value eq 'ARRAY');
            return [ $value, scalar @$value ];
        },
    );
}

sub _sliced_generator ($arb, $mrng, $slices, $bias_factor) {
    my $class =
        !defined $bias_factor || !@$slices || $mrng->next_int(1, $bias_factor) != 1
        ? 'Test2::Tools::FastCheck::NoopSlicedGenerator'
        : 'Test2::Tools::FastCheck::SliceBasedGenerator';

    return bless {
        arb          => $arb,
        mrng         => $mrng,
        slices       => $slices,
        bias_factor  => $bias_factor,
        active_slice => 0,
        next_index   => 0,
        last_index   => -1,
    }, $class;
}

package Test2::Tools::FastCheck::NoopSlicedGenerator;

sub attempt_exact ($self, $n) { return }

sub next ($self) { $self->{arb}->generate($self->{mrng}, $self->{bias_factor}) }

package Test2::Tools::FastCheck::SliceBasedGenerator;

sub attempt_exact ($self, $target_length) {
    my ($mrng, $slices) = @$self{ qw(mrng slices) };
    return unless $target_length != 0 && $mrng->next_int(1, $self->{bias_factor}) == 1;

    my @eligible = grep { @{ $slices->[$_] } == $target_length } 0 .. $#$slices;
    return unless @eligible;

    $self->{active_slice} = $eligible[ $mrng->next_int(0, $#eligible) ];
    $self->{next_index}   = 0;
    $self->{last_index}   = $target_length - 1;

    return;
}

sub next ($self) {
    my ($mrng, $slices, $bias_factor) = @$self{ qw(mrng slices bias_factor) };

    if ($self->{next_index} <= $self->{last_index}) {
        return Test2::Tools::FastCheck::Value->new(
            $slices->[ $self->{active_slice} ][ $self->{next_index}++ ]
        );
    }

    return $self->{arb}->generate($mrng, $bias_factor) if $mrng->next_int(1, $bias_factor) != 1;

    $self->{active_slice} = $mrng->next_int(0, $#$slices);
    my $slice = $slices->[ $self->{active_slice} ];

    if ($mrng->next_int(1, $bias_factor) != 1) {
        $self->{next_index} = 1;
        $self->{last_index} = $#$slice;
        return Test2::Tools::FastCheck::Value->new($slice->[0]);
    }

    my $a = $mrng->next_int(0, $#$slice);
    my $b = $mrng->next_int(0, $#$slice);
    ($a, $b)            = ($b, $a) if $a > $b;
    $self->{next_index} = $a + 1;
    $self->{last_index} = $b;

    return Test2::Tools::FastCheck::Value->new($slice->[$a]);
}

# Unicity based on value_key, see Object.is, SameValueZero and === in JavaScript
package Test2::Tools::FastCheck::KeySet;

sub new ($class, $selector, $mode) {
    bless { selector => $selector, mode => $mode, seen => {}, data => [] }, $class;
}

sub try_add ($self, $value) {
    my $selected = $self->{selector}->($value->value_);
    my $mode     = $self->{mode};

    if ($mode ne 'SameValue' && Test2::Tools::FastCheck::Util::is_number($selected)) {
        $selected = 0 if $selected == 0;    # -0 is the same as 0

        if ($mode eq 'IsStrictlyEqual' && $selected != $selected) {
            push @{ $self->{data} }, $value;
            return !!1;
        }
    }

    return !!0 if $self->{seen}{ Test2::Tools::FastCheck::Util::value_key($selected) }++;

    push @{ $self->{data} }, $value;
    return !!1;
}

sub size ($self) { scalar @{ $self->{data} } }

sub get_data ($self) { $self->{data} }

package Test2::Tools::FastCheck::CustomEqualSet;

sub new ($class, $selector, $is_equal) {
    return bless { selector => $selector, is_equal => $is_equal, selected => [], data => [] },
          $class;
}

sub try_add ($self, $value) {
    my $selected = $self->{selector}->($value->value_);

    for my $other (@{ $self->{selected} }) {
        return !!0 if $self->{is_equal}->($other, $selected);
    }

    push @{ $self->{selected} }, $selected;
    push @{ $self->{data} }, $value;

    return !!1;
}

sub size ($self) { scalar @{ $self->{data} } }

sub get_data ($self) { $self->{data} }

1;
