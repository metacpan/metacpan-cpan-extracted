package Logic::Relational::Query::Plan;

use v5.38;
use feature 'try';
no warnings 'experimental::try';
use builtin qw(blessed);
no warnings 'experimental::builtin';

use Carp qw(croak);

our $VERSION = '0.11';

my %SUPPORTED_OPS =
    map {$_ => 1} ('=', '!=', '<', '<=', '>', '>=', 'contains', 'ilike');
my %SUPPORTED_AGG_FNS =
    map {$_ => 1} ('count', 'count_distinct', 'sum', 'min', 'max', 'avg');

=head1 NAME

Logic::Relational::Query::Plan - Query validator, safety checker, and goal planner.

=head1 SYNOPSIS

    use Logic::Relational::Query::Plan;

    my $plan = Logic::Relational::Query::Plan->plan($program, $spec);
    if (!$plan->is_valid) {
        die $plan->error;
    }

=head1 DESCRIPTION

C<Logic::Relational::Query::Plan> validates a JSON-Datalog query specification
against a target L<Logic::Relational::Program>, verifies predicate arities,
enforces groundness requirements, ensures negation safety (no unground free
variables in negated goals), and reorders goals dynamically for optimal
search tree exploration.

=head1 METHODS

=head2 plan

    my $plan = Logic::Relational::Query::Plan->plan($program, $spec);

Validates and plans a QuerySpec hashref against a Program. Returns a Plan instance.

=head2 is_valid

Returns true if the query specification was valid, or false if validation failed.

=head2 error

Returns the human-readable error message if validation failed, or undef.

=head2 error_code

Returns the standard uppercase error code (e.g. C<'INVALID_SPEC'>, C<'UNSAFE_NEGATION'>).

=head2 goals

Returns the arrayref of planned goal descriptor hashrefs.

=head2 select_vars

Returns the arrayref of projected variable names (e.g. C<['who', 'role']>).

=head2 goal_strings

Returns an arrayref of stringified representations of planned goals in execution order.

=head2 distinct

Returns boolean indicating whether set deduplication is enabled.

=head2 limit

Returns the integer row cap.

=head2 offset

Returns the non-negative integer row offset (default 0).

=head2 group_by

Returns the arrayref of grouping variable names, or empty arrayref.

=head2 aggregates

Returns the arrayref of normalized aggregate descriptors, or empty arrayref.

=head2 order_by

Returns the arrayref of normalized sort descriptors (C<{ var =E<gt> ..., dir =E<gt> 'asc'|'desc' }>), or empty arrayref.

=head2 all_vars

Returns the arrayref of all positive variable names appearing in the planned goals.

=head2 max_scan_rows

Returns the maximum number of raw solution rows to scan during materialized aggregation or sorting, or undef.

=head2 max_steps

Returns the resolution step budget, or undef.

=head2 timeout_ms

Returns the wall-clock deadline in milliseconds, or undef.

=cut

sub plan ($class, $program, $spec) {
    my $self = bless {
        program       => $program,
        spec          => $spec,
        is_valid      => 0,
        error         => undef,
        error_code    => undef,
        goals         => [],
        select_vars   => [],
        all_vars      => [],
        goal_strings  => [],
        distinct      => 1,
        limit         => 50,
        offset        => 0,
        group_by      => [],
        aggregates    => [],
        order_by      => [],
        max_scan_rows => undef,
        max_steps     => undef,
        timeout_ms    => undef,
    }, $class;

    $self->_validate_and_plan;
    return $self;
}

sub is_valid      ($self) {return $self->{is_valid};}
sub error         ($self) {return $self->{error};}
sub error_code    ($self) {return $self->{error_code};}
sub goals         ($self) {return $self->{goals};}
sub select_vars   ($self) {return $self->{select_vars};}
sub all_vars      ($self) {return $self->{all_vars};}
sub goal_strings  ($self) {return $self->{goal_strings};}
sub distinct      ($self) {return $self->{distinct};}
sub limit         ($self) {return $self->{limit};}
sub offset        ($self) {return $self->{offset};}
sub group_by      ($self) {return $self->{group_by};}
sub aggregates    ($self) {return $self->{aggregates};}
sub order_by      ($self) {return $self->{order_by};}
sub max_scan_rows ($self) {return $self->{max_scan_rows};}
sub max_steps     ($self) {return $self->{max_steps};}
sub timeout_ms    ($self) {return $self->{timeout_ms};}

sub _set_error ($self, $msg, $code = 'INVALID_SPEC') {
    $self->{is_valid}   = 0;
    $self->{error}      = $msg;
    $self->{error_code} = $code;
    return;
}

sub _parse_query_options ($self, $spec) {
    $self->{distinct} =
        exists $spec->{distinct} ? ($spec->{distinct} ? 1 : 0) : 1;
    $self->{limit} =
        defined $spec->{limit} && $spec->{limit} > 0 ? int($spec->{limit}) : 50;
    $self->{max_steps} =
        defined $spec->{max_steps} ? int($spec->{max_steps}) : undef;
    $self->{timeout_ms} =
        defined $spec->{timeout_ms} ? int($spec->{timeout_ms}) : undef;

    if (defined $spec->{offset}) {
        if (ref($spec->{offset}) || $spec->{offset} !~ m{\A\d+\z}x) {
            $self->_set_error('"offset" must be a non-negative integer', 'INVALID_SPEC');
            return 0;
        }
        $self->{offset} = int($spec->{offset});
    }

    if (defined $spec->{max_scan_rows}) {
        if (ref($spec->{max_scan_rows}) || $spec->{max_scan_rows} !~ m{\A\d+\z}x) {
            $self->_set_error('"max_scan_rows" must be a non-negative integer', 'INVALID_SPEC');
            return 0;
        }
        $self->{max_scan_rows} = int($spec->{max_scan_rows});
    }
    return 1;
}

sub _validate_and_plan ($self) {
    my $spec = $self->{spec};
    if (!defined $spec || ref($spec) ne 'HASH') {
        return $self->_set_error('Query specification must be a JSON object (hash)',
            'INVALID_SPEC');
    }

    my $raw_goals = $spec->{goals};
    if (!defined $raw_goals || ref($raw_goals) ne 'ARRAY' || !@$raw_goals) {
        return $self->_set_error('Query requires a non-empty "goals" array', 'INVALID_SPEC');
    }

    return unless $self->_parse_query_options($spec);

    my $schema_info      = $self->_build_schema_info;
    my $normalized_goals = $self->_normalize_and_validate_goals($raw_goals, $schema_info);
    return unless defined $normalized_goals;

    my $planned = $self->_plan_goal_order($normalized_goals);
    return unless defined $planned;

    my ($all_vars_list, $all_vars_map) = $self->_collect_positive_vars($planned);

    my $group_by = $self->_resolve_group_by($spec->{group_by}, $all_vars_map);
    return unless defined $group_by;

    my $aggregates = $self->_resolve_aggregates($spec->{aggregates}, $group_by, $all_vars_map);
    return unless defined $aggregates;

    my $is_grouped = (@$group_by || @$aggregates) ? 1 : 0;
    my $selected_vars =
        $self->_resolve_select_vars($spec->{select}, $all_vars_list, $all_vars_map, $group_by,
        $aggregates);
    return unless defined $selected_vars;

    my $order_by =
        $self->_resolve_order_by($spec->{order_by}, $is_grouped, $all_vars_map, $group_by,
        $aggregates);
    return unless defined $order_by;

    $self->{goals}       = $planned;
    $self->{all_vars}    = $all_vars_list;
    $self->{select_vars} = $selected_vars;
    $self->{group_by}    = $group_by;
    $self->{aggregates}  = $aggregates;
    $self->{order_by}    = $order_by;
    $self->{goal_strings} =
        [map {$self->_format_goal_string($_)} @$planned];
    $self->{is_valid} = 1;
    return;
}

sub _build_schema_info ($self) {
    my $desc = $self->{program}->describe(include_stdlib => 1, include_private => 1);
    my %cat_map;
    my %arities_by_name;
    for my $p (@{ $desc->{predicates} // [] }) {
        my $key = "$p->{name}/$p->{arity}";
        $cat_map{$key} = $p;
        push @{ $arities_by_name{ $p->{name} } }, $p->{arity};
    }
    return { cat_map => \%cat_map, arities => \%arities_by_name };
}

sub _normalize_and_validate_goals ($self, $raw_goals, $schema_info) {
    my $cat_map         = $schema_info->{cat_map};
    my $arities_by_name = $schema_info->{arities};
    my @normalized;
    for my $idx (0 .. $#$raw_goals) {
        my $g = $raw_goals->[$idx];
        if (!defined $g || ref($g) ne 'HASH') {
            $self->_set_error("Goal #$idx must be a JSON object", 'INVALID_SPEC');
            return undef;
        }

        if (exists $g->{op}) {
            my $op_goal = $self->_normalize_op_goal($g, $idx);
            return undef unless defined $op_goal;
            push @normalized, $op_goal;
            next;
        }

        my ($pred, $args, $negated);
        if (exists $g->{not} && ref($g->{not}) eq 'HASH') {
            $pred    = $g->{not}{pred};
            $args    = $g->{not}{args};
            $negated = 1;
        } else {
            $pred    = $g->{pred};
            $args    = $g->{args};
            $negated = $g->{negated} ? 1 : 0;
        }

        if (!defined $pred || !length($pred)) {
            $self->_set_error("Goal #$idx missing 'pred' name", 'INVALID_SPEC');
            return undef;
        }
        if (!defined $args || ref($args) ne 'ARRAY') {
            $self->_set_error("Goal #$idx missing 'args' array", 'INVALID_SPEC');
            return undef;
        }

        # Normalize stripped arity suffix if user passed "parent/2"
        $pred =~ s{/\d+\z}{}x;
        my $arity = scalar(@$args);
        my $key   = "$pred/$arity";

        if (!exists $cat_map->{$key}) {
            if (exists $arities_by_name->{$pred}) {
                my $expected = join(', ', sort {$a <=> $b} @{ $arities_by_name->{$pred} });
                $self->_set_error(
                    "Predicate '$pred' expects arity $expected, got $arity in goal #$idx",
                    'ARITY_MISMATCH');
                return undef;
            }
            $self->_set_error("Unknown predicate '$pred' in goal #$idx", 'UNKNOWN_PREDICATE');
            return undef;
        }

        push @normalized,
            {
            pred     => $pred,
            arity    => $arity,
            args     => [@$args],
            negated  => $negated,
            spec     => $cat_map->{$key},
            orig_idx => $idx,
            };
    }
    return \@normalized;
}

sub _normalize_op_goal ($self, $g, $idx) {
    my $op = $g->{op};
    if (!defined $op || ref($op) || !exists $SUPPORTED_OPS{$op}) {
        my $label = defined $op ? "$op" : 'undef';
        $self->_set_error(
            "Unknown operator '$label' in goal #$idx "
                . '(supported: =, !=, <, <=, >, >=, contains, ilike)',
            'INVALID_SPEC'
        );
        return undef;
    }

    my $args = $g->{args};
    if (!defined $args || ref($args) ne 'ARRAY') {
        $self->_set_error("Operator '$op' in goal #$idx missing 'args' array", 'INVALID_SPEC');
        return undef;
    }
    if (scalar(@{$args}) != 2) {
        my $got = scalar(@{$args});
        $self->_set_error("Operator '$op' expects arity 2, got $got in goal #$idx",
            'ARITY_MISMATCH');
        return undef;
    }

    return {
        is_op    => 1,
        op       => $op,
        args     => [@{$args}],
        negated  => 0,
        orig_idx => $idx,
    };
}

sub _candidate_goal_score ($self, $g, $bound_vars) {
    if ($g->{is_op}) {
        return $self->_op_goal_score($g, $bound_vars);
    }

    if ($g->{negated}) {

        # Negated goals can only be scheduled when ALL their variables are already bound
        for my $arg (@{ $g->{args} }) {
            my $vn = $self->_var_name($arg);
            if (defined $vn && $vn ne '_' && !$bound_vars->{$vn}) {
                return undef;
            }
        }
        return 1;
    }

    # Positive goal: check ground requirements
    if ($self->_ground_reqs_met($g, $bound_vars)) {
        return $self->_goal_selectivity($g, $bound_vars);
    }
    return undef;
}

sub _op_goal_score ($self, $g, $bound_vars) {
    my @args = @{ $g->{args} };
    if ($g->{op} eq '=') {
        my $ground_count = 0;
        for my $arg (@args) {
            my $vn = $self->_var_name($arg);
            if (!defined $vn) {
                $ground_count++;
            } elsif ($vn ne '_' && $bound_vars->{$vn}) {
                $ground_count++;
            }
        }
        return $ground_count >= 1 ? 5 : undef;
    }

    for my $arg (@args) {
        my $vn = $self->_var_name($arg);
        if (defined $vn && ($vn eq '_' || !$bound_vars->{$vn})) {
            return undef;
        }
    }
    return 3;
}

sub _plan_goal_order ($self, $goals) {
    my @remaining = @$goals;
    my @scheduled;
    my %bound_vars;

    while (@remaining) {
        my $best_idx;
        my $best_score = -1000;

        for my $i (0 .. $#remaining) {
            my $g     = $remaining[$i];
            my $score = $self->_candidate_goal_score($g, \%bound_vars);
            if (defined $score && $score > $best_score) {
                $best_score = $score;
                $best_idx   = $i;
            }
        }

        if (!defined $best_idx) {
            return $self->_report_unschedulable_goal($remaining[0], \%bound_vars);
        }

        my $chosen = splice(@remaining, $best_idx, 1);
        push @scheduled, $chosen;

        # Record newly bound variables from positive predicate goals or '=' unification
        if (!$chosen->{negated}
            && (!$chosen->{is_op} || $chosen->{op} eq '=')) {
            for my $arg (@{ $chosen->{args} }) {
                my $vn = $self->_var_name($arg);
                $bound_vars{$vn} = 1 if defined $vn && $vn ne '_';
            }
        }
    }

    return \@scheduled;
}

sub _report_unschedulable_goal ($self, $blocked, $bound_vars) {
    if ($blocked->{is_op}) {
        my @unground;
        for my $arg (@{ $blocked->{args} }) {
            my $vn = $self->_var_name($arg);
            if (defined $vn && ($vn eq '_' || !$bound_vars->{$vn})) {
                push @unground, "\$$vn";
            }
        }
        my $vlist = join(', ', @unground);
        $self->_set_error("Operator '$blocked->{op}' requires bound operand(s): $vlist",
            'UNBOUND_REQUIRED_ARG');
        return undef;
    }

    if ($blocked->{negated}) {
        my @unground;
        for my $arg (@{ $blocked->{args} }) {
            my $vn = $self->_var_name($arg);
            push @unground, "\$$vn"
                if defined $vn && $vn ne '_' && !$bound_vars->{$vn};
        }
        my $vlist = join(', ', @unground);
        $self->_set_error(
"Negated goal '$blocked->{pred}/$blocked->{arity}' contains unground free variable(s): $vlist",
            'UNSAFE_NEGATION'
        );
        return undef;
    }

    my $args_spec = $blocked->{spec}{args} // [];
    my @req_labels;
    for my $req (@{ $blocked->{spec}{ground_required} // [] }) {
        if (   $req =~ m{\A\d+\z}x
            && defined $args_spec->[$req]
            && defined $args_spec->[$req]{name}) {
            push @req_labels, "$req ('$args_spec->[$req]{name}')";
        } else {
            push @req_labels, $req;
        }
    }
    my $reqs = join(', ', @req_labels);
    $self->_set_error(
        "Predicate '$blocked->{pred}/$blocked->{arity}' requires ground (bound) argument(s): $reqs",
        'UNBOUND_REQUIRED_ARG'
    );
    return undef;
}

sub _ground_reqs_met ($self, $goal, $bound_vars) {
    my $reqs = $goal->{spec}{ground_required} // [];
    return 1 unless @$reqs;

    my %name_to_idx;
    my $args_spec = $goal->{spec}{args} // [];
    for my $i (0 .. $#$args_spec) {
        $name_to_idx{ $args_spec->[$i]{name} } = $i;
    }

    for my $req (@$reqs) {
        my $idx = ($req =~ m{\A\d+\z}x) ? int($req) : $name_to_idx{$req};
        next unless defined $idx;
        my $val = $goal->{args}[$idx];
        return 0 if !defined $val || ref($val);
        my $vn = $self->_var_name($val);
        if (defined $vn) {
            return 0 if $vn eq '_' || !$bound_vars->{$vn};
        }
    }
    return 1;
}

sub _goal_selectivity ($self, $goal, $bound_vars) {
    my $score = 10;    # Base priority for positive goals
    for my $arg (@{ $goal->{args} }) {
        my $vn = $self->_var_name($arg);
        if (defined $vn) {
            $score += ($vn ne '_' && $bound_vars->{$vn}) ? 2 : 0;
        } else {
            $score += 5;    # Literal constants provide high selectivity
        }
    }
    return $score;
}

sub _collect_positive_vars ($self, $planned_goals) {
    my %all_vars;
    my @first_seen_vars;

    for my $g (@$planned_goals) {
        next if $g->{negated};
        for my $arg (@{ $g->{args} }) {
            my $vn = $self->_var_name($arg);
            if (defined $vn && $vn ne '_') {
                if (!$all_vars{$vn}++) {
                    push @first_seen_vars, $vn;
                }
            }
        }
    }

    return (\@first_seen_vars, \%all_vars);
}

sub _resolve_group_by ($self, $group_spec, $all_vars) {
    return [] unless defined $group_spec;
    if (ref($group_spec) ne 'ARRAY') {
        $self->_set_error('"group_by" must be an array of variable names', 'INVALID_SPEC');
        return undef;
    }

    my @groups;
    my %seen;
    for my $raw (@$group_spec) {
        if (!defined $raw || ref($raw) || !length $raw) {
            $self->_set_error('"group_by" entries must be non-empty variable names',
                'INVALID_SPEC');
            return undef;
        }
        my $vname = $raw =~ s{\A\$}{}grx;
        if (!$all_vars->{$vname}) {
            $self->_set_error("group_by variable '\$$vname' does not appear in positive goals",
                'INVALID_SPEC');
            return undef;
        }
        push @groups, $vname if !$seen{$vname}++;
    }
    return \@groups;
}

sub _resolve_aggregates ($self, $agg_spec, $group_by, $all_vars)    ## no critic (Subroutines::ProhibitManyArgs)
{
    return [] unless defined $agg_spec;
    if (ref($agg_spec) ne 'ARRAY') {
        $self->_set_error('"aggregates" must be an array of aggregate objects', 'INVALID_SPEC');
        return undef;
    }

    my %used_names = map {$_ => 1} @$group_by;
    my @resolved;

    for my $idx (0 .. $#$agg_spec) {
        my $entry = $self->_resolve_one_aggregate($agg_spec->[$idx], $idx, $all_vars, \%used_names);
        return undef unless defined $entry;
        push @resolved, $entry;
    }

    return \@resolved;
}

sub _resolve_one_aggregate ($self, $item, $idx, $all_vars, $used_names)    ## no critic (Subroutines::ProhibitManyArgs)
{
    if (!defined $item || ref($item) ne 'HASH') {
        $self->_set_error("Aggregate #$idx must be a JSON object", 'INVALID_SPEC');
        return undef;
    }

    my $fn = $item->{fn};
    if (!defined $fn || ref($fn) || !exists $SUPPORTED_AGG_FNS{$fn}) {
        my $label = defined $fn ? "$fn" : 'undef';
        $self->_set_error(
            "Unknown aggregate function '$label' in aggregate #$idx "
                . '(supported: count, count_distinct, sum, min, max, avg)',
            'INVALID_SPEC'
        );
        return undef;
    }

    my $vname;
    if (defined $item->{var} && length $item->{var}) {
        if (ref($item->{var})) {
            $self->_set_error("Aggregate #$idx 'var' must be a variable name string",
                'INVALID_SPEC');
            return undef;
        }
        $vname = $item->{var} =~ s{\A\$}{}grx;
        if (!$all_vars->{$vname}) {
            $self->_set_error(
                "Aggregate #$idx variable '\$$vname' does not appear in positive goals",
                'INVALID_SPEC');
            return undef;
        }
    } elsif ($fn ne 'count') {
        $self->_set_error("Aggregate '$fn' in aggregate #$idx requires a 'var' field",
            'INVALID_SPEC');
        return undef;
    }

    my $alias = $item->{as};
    if (!defined $alias || !length $alias) {
        $alias = defined $vname ? "${fn}_${vname}" : $fn;
    } else {
        if (ref($alias)) {
            $self->_set_error("Aggregate #$idx 'as' must be a string", 'INVALID_SPEC');
            return undef;
        }
        $alias =~ s{\A\$}{}x;
    }

    if ($used_names->{$alias}++) {
        $self->_set_error("Duplicate output column name '$alias' in aggregate #$idx",
            'INVALID_SPEC');
        return undef;
    }

    return { fn => $fn, var => $vname, as => $alias };
}

sub _resolve_select_vars ($self, $select_spec, $all_vars_list, $all_vars, $group_by, $aggregates)  ## no critic (Subroutines::ProhibitManyArgs)
{
    my $is_grouped = (@$group_by || @$aggregates) ? 1 : 0;
    my @default_out =
        $is_grouped ? (@$group_by, map {$_->{as}} @$aggregates) : @$all_vars_list;
    my %allowed = $is_grouped ? (map {$_ => 1} @default_out) : %$all_vars;

    if (defined $select_spec) {
        if (ref($select_spec) ne 'ARRAY') {
            $self->_set_error('"select" must be an array of variable names', 'INVALID_SPEC');
            return undef;
        }
        my @selected;
        for my $raw_name (@$select_spec) {
            my $vname = $raw_name =~ s{\A\$}{}grx;
            if (!$allowed{$vname}) {
                my $avail = join(', ', sort keys %allowed);
                my $msg =
                    $is_grouped
                    ? "Selected column '$vname' must be in group_by or aggregates (available: $avail)"
                    : "Selected variable '\$$vname' does not appear in positive goals (available: $avail)";
                $self->_set_error($msg, 'INVALID_SPEC');
                return undef;
            }
            push @selected, $vname;
        }
        return \@selected;
    }

    return \@default_out;
}

sub _resolve_order_by ($self, $order_spec, $is_grouped, $all_vars, $group_by, $aggregates)    ## no critic (Subroutines::ProhibitManyArgs)
{
    return [] unless defined $order_spec;
    if (ref($order_spec) ne 'ARRAY') {
        $self->_set_error('"order_by" must be an array of sort descriptors', 'INVALID_SPEC');
        return undef;
    }

    my %allowed =
        $is_grouped
        ? (map {$_ => 1} (@$group_by, map {$_->{as}} @$aggregates))
        : %$all_vars;

    my @resolved;
    for my $idx (0 .. $#$order_spec) {
        my $item = $order_spec->[$idx];
        my ($raw_var, $dir);

        if (defined $item && !ref($item)) {
            $raw_var = $item;
            $dir     = 'asc';
        } elsif (defined $item && ref($item) eq 'HASH') {
            $raw_var = $item->{var};
            $dir     = lc($item->{dir} // 'asc');
        } else {
            $self->_set_error("order_by #$idx must be a {var, dir} object or variable string",
                'INVALID_SPEC');
            return undef;
        }

        if (!defined $raw_var || ref($raw_var) || !length $raw_var) {
            $self->_set_error("order_by #$idx missing 'var'", 'INVALID_SPEC');
            return undef;
        }
        if ($dir ne 'asc' && $dir ne 'desc') {
            $self->_set_error("order_by #$idx invalid dir '$dir' (expected 'asc' or 'desc')",
                'INVALID_SPEC');
            return undef;
        }

        my $vname = $raw_var =~ s{\A\$}{}grx;
        if (!$allowed{$vname}) {
            my $avail = join(', ', sort keys %allowed);
            $self->_set_error(
                "order_by #$idx references unknown variable/column '$vname' (available: $avail)",
                'INVALID_SPEC');
            return undef;
        }

        push @resolved, { var => $vname, dir => $dir };
    }

    return \@resolved;
}

sub _var_name ($self, $term) {
    return undef if !defined $term || ref($term);
    if ($term =~ m{\A\$([a-zA-Z_]\w*)\z}x) {
        return $1;
    }
    return undef;
}

sub _format_goal_string ($self, $goal) {
    my @arg_strs;
    for my $arg (@{ $goal->{args} }) {
        if (!defined $arg) {
            push @arg_strs, 'undef';
        } elsif ($self->_var_name($arg)) {
            push @arg_strs, $arg;
        } elsif ($arg =~ m{\A-?\d+(?:\.\d+)?\z}x) {
            push @arg_strs, $arg;
        } else {
            my $escaped = $arg =~ s/'/\\'/grx;
            push @arg_strs, "'$escaped'";
        }
    }
    if ($goal->{is_op}) {
        return "$arg_strs[0] $goal->{op} $arg_strs[1]";
    }
    my $args_joined = join(', ', @arg_strs);
    my $prefix      = $goal->{negated} ? '\\+ ' : '';
    return "$prefix$goal->{pred}($args_joined)";
}

1;
