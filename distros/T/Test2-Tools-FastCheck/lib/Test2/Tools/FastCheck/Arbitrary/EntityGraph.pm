package Test2::Tools::FastCheck::Arbitrary::EntityGraph;

use v5.36;

# Ported from src/arbitrary/entityGraph.ts,
# src/arbitrary/_internals/{InitialPool,OnTheFlyLinks,UnlinkedEntities}ForEntityGraph*.ts,
# src/arbitrary/_internals/helpers/BuildInversedRelationsMapping.ts and
# src/arbitrary/_internals/mappers/UnlinkedToLinkedEntities.ts

use Exporter 'import';
use Test2::Tools::FastCheck::Arbitrary::Array qw(array unique_array);
use Test2::Tools::FastCheck::Arbitrary::Constant qw(constant);
use Test2::Tools::FastCheck::Arbitrary::Frequency qw(option);
use Test2::Tools::FastCheck::Arbitrary::Integer qw(integer);
use Test2::Tools::FastCheck::Arbitrary::Object qw(record);
use Test2::Tools::FastCheck::Arbitrary::Recursive qw(chain_until);
use Test2::Tools::FastCheck::Arbitrary::Tuple qw(tuple);
use Test2::Tools::FastCheck::Arbitrary::Wrappers qw(no_bias);
use Test2::Tools::FastCheck::Stringify qw(set_to_string_method stringify);
use Test2::Tools::FastCheck::Util qw(fail is_number ordered_pairs parse_options);

our @EXPORT_OK = qw(entity_graph);

# Which types of entities we start from
sub _initial_pool ($keys, $constraints) {
    return constant([]) unless @$keys;
    fail(
        'fc->entity_graph: constraints on pool must accept at least one entity, max_length cannot sum to 0'
    ) unless grep { ($constraints->{$_}{max_length} // 1) > 0 } @$keys;

    return tuple(map { array(constant($_), $constraints->{$_} // {}) } @$keys)
        ->map(sub ($values) { [ map { @$_ } @$values ] })
        ->filter(sub ($names) { @$names > 0 });
}

# $relations: [ [ $type => [ [ $field => { arity, type, strategy, forward_relationship } ], ... ] ], ... ]
sub _qualify_relations ($relations) {
    return [ map { [ $_->[0], [ ordered_pairs('fc->entity_graph', $_->[1]) ] ] }
        ordered_pairs('fc->entity_graph', $relations) ];
}

sub _assert_acceptable_relations ($relations, $known_types) {
    my (%non_exclusive, %exclusive);

    for my $entry (@$relations) {
        my ($name, $fields) = @$entry;
        fail("fc->entity_graph: unknown type '$name' in relations") unless $known_types->{$name};

        for my $field (@$fields) {
            my ($field_name, $relation) = @$field;
            my $arity    = $relation->{arity}    // '';
            my $type     = $relation->{type}     // '';
            my $strategy = $relation->{strategy} // 'any';
            fail("fc->entity_graph: unknown arity '$arity' for $name.$field_name")
                unless $arity =~ /\A(?:0-1|1|many|inverse)\z/;
            fail("fc->entity_graph: unknown type '$type' for $name.$field_name")
                unless $known_types->{$type};
            next if $arity eq 'inverse';
            fail("fc->entity_graph: unknown strategy '$strategy' for $name.$field_name")
                unless $strategy =~ /\A(?:any|exclusive|successor)\z/;
            fail("Cannot mix exclusive with other strategies for type $type")
                if $strategy eq 'exclusive' ? $non_exclusive{$type} : $exclusive{$type};

            $strategy eq 'exclusive' ? $exclusive{$type}++ : $non_exclusive{$type}++;
            next unless $strategy eq 'successor';
            fail('Cannot mix types for the strategy successor') if $type ne $name;
            fail('Cannot use an arity of 1 for the strategy successor') if $arity eq '1';
        }
    }
}

# { $type => { $field => name of the inverse field } } for the forward relationships
sub _inversed_relations ($relations) {
    my (%requested, %inversed);
    my $num_requested = 0;

    for my $entry (@$relations) {
        my ($name, $fields) = @$entry;

        for my $field (grep { $_->[1]{arity} eq 'inverse' } @$fields) {
            my ($field_name, $relation) = @$field;
            my $forward = $relation->{forward_relationship} // '';
            fail(
                "Cannot declare multiple inverse relationships for the same forward relationship $forward on type $relation->{type}"
            ) if $requested{ $relation->{type} }{$forward};

            $requested{ $relation->{type} }{$forward} = { type => $name, property => $field_name };
            ++$num_requested;
        }
    }

    for my $entry (@$relations) {
        my ($name, $fields) = @$entry;

        for my $field (grep { $_->[1]{arity} ne 'inverse' } @$fields) {
            my ($field_name, $relation) = @$field;
            my $requested = $requested{$name}{$field_name} or next;
            fail(
                "Inverse relationship $requested->{property} on type $requested->{type} references forward relationship $field_name but types do not match"
            ) if $requested->{type} ne $relation->{type};

            $inversed{$name}{$field_name} = $requested->{property};
            --$num_requested;
        }
    }

    fail(
        'Some inverse relationships could not be matched with their corresponding forward relationships'
    ) if $num_requested != 0;

    return \%inversed;
}

# An index equal to $count_in_target_type stands for "a new entity"
sub _link_index_arbitrary (
    $relation,
    $current_index_if_same_type,
    $count_in_target_type,
    $depth_identifier
) {
    my $strategy = $relation->{strategy} // 'any';

    my $link_arb =
        $strategy eq 'exclusive' ? constant($count_in_target_type)
        : $strategy eq 'successor' ? no_bias(
            integer(min => ($current_index_if_same_type // -1) + 1, max => $count_in_target_type)
        )
        : no_bias(integer(min => 0, max => $count_in_target_type));

    return $link_arb if $relation->{arity} eq '1';
    return option($link_arb, depth_identifier => $depth_identifier) if $relation->{arity} eq '0-1';

    my $random_unicity = 0;

    return unique_array(
        $link_arb,
        depth_identifier => $depth_identifier,
        selector         => sub ($v) { $v == $count_in_target_type ? $v + ++$random_unicity : $v },
    )
        ->map(sub ($values) {
            my $offset = 0;
            return [ map { $_ == $count_in_target_type ? $_ + $offset++ : $_ } @$values ];
        });
}

sub _empty_links ($relations_of, $type) {
    return {
        map {
            $_->[1]{arity} eq 'inverse'
                ? ($_->[0] => { type => $_->[1]{type}, index => [] })
                : ()
        } @{ $relations_of->{$type} // [] }
    };
}

# The states are immutable: they are shared between runs. Only copy what changes.
sub _next_state ($state, $offset, $relations_of, $inversed_relations, $link_contexts, $results) {
    my %produced_links =
        map { $_ => [ @{ $state->{produced_links}{$_} } ] } keys %{ $state->{produced_links} };
    my @to_be_produced = @{ $state->{to_be_produced} };
    my $current_index  = $state->{next_index} + $offset;
    my $current        = $to_be_produced[$current_index];

    for my $result_index (0 .. $#$results) {
        my $link_or_links = $results->[$result_index];
        my ($name, $relation, $sentinel) = @{ $link_contexts->[$result_index] };
        my $target_type = $relation->{type};
        my $inverse     = $inversed_relations->{ $current->{type} }{$name};
        my @effective_links;

        for my $link (
            !defined $link_or_links ? ()
                : ref $link_or_links ? @$link_or_links
                : $link_or_links
        ) {
            my $index_in_type = $link;

            if ($link >= $sentinel) {
                $index_in_type = @{ $produced_links{$target_type} };

                push @to_be_produced, {
                    type          => $target_type,
                    index_in_type => $index_in_type,
                    depth         => $current->{depth} + 1
                };

                push @{ $produced_links{$target_type} }, _empty_links($relations_of, $target_type);
            }

            push @effective_links, $index_in_type;

            if (defined $inverse) {
                my %links = %{ $produced_links{$target_type}[$index_in_type] };
                $links{$inverse} = {
                    type  => $links{$inverse}{type},
                    index => [ @{ $links{$inverse}{index} }, $current->{index_in_type} ],
                };

                $produced_links{$target_type}[$index_in_type] = \%links;
            }
        }

        my $slot = \$produced_links{ $current->{type} }[ $current->{index_in_type} ];

        $$slot = {
            %$$slot,
            $name => {
                type  => $target_type,
                index => ref $link_or_links ? \@effective_links : $effective_links[0]
            },
        };
    }

    return {
        produced_links => \%produced_links,
        to_be_produced => \@to_be_produced,
        next_index     => $current_index + 1
    };
}

sub _entity_step ($relations_of, $inversed_relations, $state, $offset) {
    my $entity           = $state->{to_be_produced}[ $state->{next_index} + $offset ];
    my $depth_identifier = { depth => $entity->{depth} };
    my (@arbs, @link_contexts);

    for my $field (@{ $relations_of->{ $entity->{type} } // [] }) {
        my ($name, $relation) = @$field;
        next if $relation->{arity} eq 'inverse';

        my $count = @{ $state->{produced_links}{ $relation->{type} } };

        push @arbs, _link_index_arbitrary(
            $relation,
            $relation->{type} eq $entity->{type} ? $entity->{index_in_type} : undef,
            $count,
            $depth_identifier
        );

        push @link_contexts, [ $name, $relation, $count ];
    }

    return undef unless @arbs;

    return tuple(@arbs)->map(sub ($results) {
        _next_state(
            $state,
            $offset,
            $relations_of,
            $inversed_relations,
            \@link_contexts,
            $results
        );
    });
}

sub _on_the_fly_links ($types, $relations, $inversed_relations, $default_entities) {
    my %relations_of = map { $_->[0] => $_->[1] } @$relations;
    my %links        = map { $_ => [] } @$types;
    my @to_be_produced;

    for my $type (@$default_entities) {
        push @to_be_produced,
             { type => $type, index_in_type => scalar @{ $links{$type} }, depth => 0 };
        push @{ $links{$type} }, _empty_links(\%relations_of, $type);
    }

    my $initial_state =
        { produced_links => \%links, to_be_produced => \@to_be_produced, next_index => 0 };

    return chain_until(
        constant($initial_state),
        sub ($state) {
            for my $offset (0 .. $#{ $state->{to_be_produced} } - $state->{next_index}) {
                my $next = _entity_step(\%relations_of, $inversed_relations, $state, $offset);
                return $next if $next;
            }

            return undef;
        }
    )
        ->map(sub ($state) { $state->{produced_links} });
}

# Entities may reference each others: graphs with cycles are not released by perl
sub _link_entities ($types, $unlinked_entities, $produced_links) {
    my %linked = map {
        $_ => [ map { +{%$_} } @{ $unlinked_entities->{$_} } ]
    } @$types;

    for my $type (@$types) {
        for my $entity_index (0 .. $#{ $produced_links->{$type} }) {
            my $links  = $produced_links->{$type}[$entity_index];
            my $entity = $linked{$type}[$entity_index];

            my $resolve = sub ($get) {
                return map {
                    my $link  = $links->{$_};
                    my $index = $link->{index};
                    $_ => ref $index ? [ map { $get->($link->{type}, $_) } @$index ]
                        : defined $index ? $get->($link->{type}, $index)
                        : undef;
                } sort keys %$links;
            };

            %$entity = (%$entity, $resolve->(sub ($to, $index) { $linked{$to}[$index] }));
            my $unlinked = $unlinked_entities->{$type}[$entity_index];

            set_to_string_method(
                $entity,
                sub {
                    stringify({
                        %$unlinked,
                        $resolve->(
                            sub ($to, $index) {
                                set_to_string_method({}, sub { "<$to#$index>" });
                            }
                        )
                    });
                }
            );
        }
    }

    return \%linked;
}

sub _entities_arbitrary ($entity_arb, $count, $unicity_selector) {
    my @size = (min_length => $count, max_length => $count);
    return array($entity_arb, @size) unless $unicity_selector;
    return unique_array($entity_arb, @size, selector => $unicity_selector);
}

sub entity_graph ($arbitraries, $relations, @args) {
    my $c = parse_options(
        'fc->entity_graph',
        [ qw(initial_pool_constraints unicity_constraints) ],
        \@args
    );

    my @pairs               = ordered_pairs('fc->entity_graph', $arbitraries);
    my @types               = map { $_->[0] } @pairs;
    my $qualified_relations = _qualify_relations($relations);

    _assert_acceptable_relations($qualified_relations, { map { $_ => 1 } @types });
    my $inversed_relations = _inversed_relations($qualified_relations);
    my $unicity            = $c->{unicity_constraints} // {};
    my %entity_arb         = map { $_->[0] => record($_->[1]) } @pairs;

    return _initial_pool(\@types, $c->{initial_pool_constraints} // {})
        ->chain(sub ($default_entities) {
            _on_the_fly_links(\@types, $qualified_relations, $inversed_relations, $default_entities)
                ->chain(sub ($produced_links) {
                    my @model = map {
                        my $count = @{ $produced_links->{$_} };
                        $_ => _entities_arbitrary($entity_arb{$_}, $count, $unicity->{$_});
                    } @types;

                    return record(\@model)
                        ->map(sub ($unlinked) { _link_entities(\@types, $unlinked, $produced_links) });
                });
        });
}

1;
