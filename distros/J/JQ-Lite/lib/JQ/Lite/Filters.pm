package JQ::Lite::Filters;

use strict;
use warnings;

use List::Util qw(sum);
use JQ::Lite::Util ();
use JQ::Lite::Value ();
use JQ::Lite::Builtin ();

# Constructor members use the shared value evaluator for audited expressions
# and fall back to general filter dispatch for the rest.
sub _evaluate_constructor_member {
    my ($self, $item, $expression) = @_;
    my ($values, $ok) = JQ::Lite::Util::_evaluate_value_expression(
        $self, $item, $expression
    );
    return @$values if $ok;
    return $self->run_query(
        JQ::Lite::Util::_encode_json($item), $expression
    );
}

sub apply {
    my ($self, $part, $results_ref, $out_ref) = @_;

    my @results = @$results_ref;
    my @next_results;

    my $normalized = JQ::Lite::Util::_strip_wrapping_parens($part);

    # Yield complete audited paths to the ordered v3 visitor before
    # legacy expression shortcuts. Check the existing syntax triggers
    # together so an expression is parsed at most once here. Bare array
    # constructors, slices and arbitrary computed expressions still need
    # to pass the full path parser before they can bypass those shortcuts.
    if (($normalized =~ /\s+\.(?:[A-Za-z_]|"|\[)/
            || $normalized =~ /\[\s+\]|\s+\[\s*\]/
            || $normalized =~ /\s+\[\s*-?\d+\s*\]/
            || $normalized =~ /\[(?:\s+-?\d+\s*|-?\d+\s+)\]/
            || $normalized =~ /\[\d+\]/
            || $normalized =~ /\[-[1-9]\d*\]/
            || $normalized =~ /\]\s*\./
            || index($normalized, '?') >= 0
            || $normalized =~ /\[\s*\./
            || index($normalized, '"') >= 0)
        && JQ::Lite::Util::_parse_v3_literal_iterator_path($normalized))
    {
        return 0;
    }

    # Comma alternatives are separate filters on the original input.
    # Split them before checking for update assignment, so .a |= 1, .b
    # does not treat the .b branch as part of the update RHS.
    my @sequence_parts = JQ::Lite::Util::_split_top_level_commas($normalized);

    # v3 update assignment runs before expression/arithmetic shortcuts, but
    # only for a single comma branch. Its RHS filters the old target value.
    my ($update_lhs, $update_rhs) = @sequence_parts == 1
        ? JQ::Lite::Util::_split_top_level_operator($normalized, '|=')
        : ();
    if (defined $update_lhs) {
        my ($path, $rhs) = ($update_lhs, $update_rhs);
        $path =~ s/^\s+|\s+$//g;
        $rhs =~ s/^\s+|\s+$//g;
        if ($path !~ s/^\.//
            || !defined($rhs) || $rhs !~ /\S/)
        {
            die JQ::Lite::Error::Parse->new(
                message => 'Invalid update-assignment syntax'
            );
        }

        @next_results = map {
            JQ::Lite::Util::_apply_update_assignment($self, $_, $path, $rhs)
        } @results;

        @$out_ref = @next_results;
        return 1;
    }

        if (@sequence_parts > 1) {
            @next_results = ();

            for my $item (@results) {
                my $json = JQ::Lite::Util::_encode_json($item);

                for my $segment (@sequence_parts) {
                    next unless defined $segment;
                    my $filter = $segment;
                    $filter =~ s/^\s+|\s+$//g;
                    $filter = JQ::Lite::Util::_strip_wrapping_parens($filter);
                    next if $filter eq '';

                    # An audited ordered iterator/computed path must
                    # run through the scoped path visitor, not the
                    # legacy expression shortcut. In comma alternatives
                    # that shortcut can return an incorrect null for
                    # e.g. .items[][0]? before the visitor sees it.
                    if ($filter !~ /^\s*[\[{(]/
                        && index($filter, '|=') < 0
                        && !JQ::Lite::Util::_is_streaming_logical_predicate($filter)
                        && !JQ::Lite::Util::_parse_v3_literal_iterator_path($filter))
                    {
                        my ($values, $ok) = JQ::Lite::Util::_evaluate_value_expression($self, $item, $filter);
                        if ($ok) {
                            if (@$values) {
                                push @next_results, @$values;
                                next;
                            }
                            # fall through to the full evaluator when the shortcut produced no
                            # values so we don't accidentally drop a legitimate branch
                        }
                    }

                    my @outputs = $self->run_query($json, $filter);
                    push @next_results, @outputs;
                }
            }

            @$out_ref = @next_results;
            return 1;
        }

        # support for variable references like $var or $var.path
        if ($normalized =~ /^\$(\w+)(.*)$/s) {
            my ($var_name, $suffix) = ($1, $2 // '');
            my (undef, $operator) =
                JQ::Lite::Util::_split_top_level_comparison($normalized);
            # Do not swallow a complete comparison or stream-aware
            # logical filter as if it were the variable's path suffix.
            unless (defined($operator)
                || JQ::Lite::Util::_is_streaming_logical_predicate($normalized))
            {
                for my $item (@results) {
                    my @values = JQ::Lite::Util::_evaluate_variable_reference($self, $var_name, $suffix);
                    if (@values) {
                        push @next_results, @values;
                    } else {
                        push @next_results, undef;
                    }
                }
                @$out_ref = @next_results;
                return 1;
            }
        }

        # support for binding the current value to a variable: . as $x | ...
        if ($normalized =~ /^as\s+\$(\w+)$/) {
            my $var_name = $1;
            @next_results = ();

            for my $item (@results) {
                $self->{_vars}{$var_name} = $item;
                push @next_results, $item;
            }

            @$out_ref = @next_results;
            return 1;
        }

        if ($normalized =~ /^try\b/) {
            my $body = $normalized;
            $body =~ s/^try\s*//;

            my ($try_expr, $catch_expr) = ($body, '');

            my %pairs = (
                '(' => ')',
                '[' => ']',
                '{' => '}',
            );
            my %closing = reverse %pairs;

            my @stack;
            my $string;
            my $escape = 0;
            my $catch_index = undef;
            my $nested_try_depth = 0;
            for (my $i = 0; $i < length $body; $i++) {
                my $ch = substr($body, $i, 1);

                if (defined $string) {
                    if ($escape) {
                        $escape = 0;
                        next;
                    }

                    if ($ch eq '\\') {
                        $escape = 1;
                        next;
                    }

                    if ($ch eq $string) {
                        undef $string;
                    }

                    next;
                }

                if ($ch eq "'" || $ch eq '"') {
                    $string = $ch;
                    next;
                }

                if (exists $pairs{$ch}) {
                    push @stack, $ch;
                    next;
                }

                if (exists $closing{$ch}) {
                    last unless @stack;
                    my $open = pop @stack;
                    last unless $pairs{$open} eq $ch;
                    next;
                }

                next if @stack;

                if (substr($body, $i) =~ /^try\b/) {
                    if ($i > 0) {
                        my $prev = substr($body, $i - 1, 1);
                        next unless $prev =~ /[\s\(\[\{\|,]/;
                    }
                    $nested_try_depth++;
                    next;
                }

                if (substr($body, $i) =~ /^catch\b/) {
                    if ($i > 0) {
                        my $prev = substr($body, $i - 1, 1);
                        next unless $prev =~ /[\s\)\]\}\|,]/;
                    }

                    if ($nested_try_depth > 0) {
                        $nested_try_depth--;
                        next;
                    }

                    $catch_index = $i;
                    last;
                }
            }

            if (defined $catch_index) {
                $try_expr   = substr($body, 0, $catch_index);
                $catch_expr = substr($body, $catch_index + 5);
            }

            $try_expr   = JQ::Lite::Util::_strip_wrapping_parens($try_expr // '');
            $catch_expr = JQ::Lite::Util::_strip_wrapping_parens($catch_expr // '');
            $catch_expr =~ s/^\s+// if defined $catch_expr;

            @next_results = ();

            VALUE: for my $value (@results) {
                my $json   = JQ::Lite::Util::_encode_json($value);
                my @outputs;
                my $error;

                # jq retains the outputs of completed comma branches
                # before a later branch fails inside try. The evaluator
                # returns eagerly, so evaluate each top-level alternative
                # independently and retain its completed output stream.
                # This does not preserve partial output from a failure
                # within one branch (general streaming is a separate audit).
                my @try_stages =
                    JQ::Lite::Util::_split_top_level_pipes($try_expr);
                my @try_branches = @try_stages > 1
                    ? ($try_expr)
                    : JQ::Lite::Util::_split_top_level_commas($try_expr);
                for my $branch (@try_branches) {
                    my @branch_outputs;
                    {
                        local $@;
                        eval {
                            # A leading root/named-field iterator (or
                            # multiple nested iterators) can supply several
                            # pipeline inputs or be a bare nested try
                            # expression. Visit each member in depth-first
                            # source order; retain earlier completed
                            # results if a subsequent member fails.
                            # Simple range(...) and default/optional
                            # recurse generators reuse existing on-demand
                            # visitors; strict recurse(.[]) has a scoped
                            # yield-then-expand visitor, and custom recurse
                            # child filters use the update-RHS visitor.
                            # Other paths and failing leaf filters stay eager.
                            my $unwrapped =
                                JQ::Lite::Util::_strip_wrapping_parens($branch);
                            my @stages =
                                JQ::Lite::Util::_split_top_level_pipes($unwrapped);

                            # Fully parenthesized comma stages, including
                            # consecutive stages, retain each completed
                            # alternative's downstream output before trying
                            # the next one. Prefixes and individual filter
                            # leaves retain their existing eager evaluator.
                            my @pipeline_comma_parts;
                            if (@stages > 1) {
                                for (my $i = 1; $i < @stages; $i++) {
                                    # A tail comma stage need not have
                                    # explicit parentheses after try(...)
                                    # has been unwrapped; preserve the
                                    # outputs of completed alternatives.
                                    my $inner =
                                        JQ::Lite::Util::_strip_wrapping_parens(
                                            $stages[$i]
                                        );
                                    my @alternatives =
                                        JQ::Lite::Util::_split_top_level_commas(
                                            $inner
                                        );
                                    if (@alternatives > 1) {
                                        @pipeline_comma_parts = @alternatives;
                                        last;
                                    }
                                }
                            }
                            my $emit_tail = sub {
                                my ($tail_json, $tail) = @_;
                                my @parts =
                                    JQ::Lite::Util::_split_top_level_pipes($tail);
                                my ($comma_index, @alternatives);
                                for (my $i = 0; $i < @parts; $i++) {
                                    # Unwrapped tail alternatives are
                                    # filters too: visit each before an
                                    # eventual failing later alternative.
                                    my $inner =
                                        JQ::Lite::Util::_strip_wrapping_parens(
                                            $parts[$i]
                                        );
                                    my @candidates =
                                        JQ::Lite::Util::_split_top_level_commas(
                                            $inner
                                        );
                                    if (@candidates > 1) {
                                        $comma_index = $i;
                                        @alternatives = @candidates;
                                        last;
                                    }
                                }
                                # Iterative continuation stack keeps
                                # outputs in jq's depth-first stream order
                                # across multiple comma stages, including
                                # fully parenthesized nested alternatives.
                                # Each stage completes its suffix before
                                # the next alternative. No closure cycle.
                                my @pending = (
                                    ['pipeline', $tail_json, $tail]
                                );
                                while (@pending) {
                                    my $task = pop @pending;
                                    if ($task->[0] eq 'alternative') {
                                        my ($kind, $stage_json, $alternative,
                                            $suffix) = @$task;
                                        # A single comma alternative may
                                        # itself contain a fully wrapped
                                        # comma expression: ((0, 1/0), 9).
                                        # Expand the nested expression into
                                        # continuation tasks, not one eager
                                        # run_query, or its completed first
                                        # output would be lost on error.
                                        if ($alternative =~ /\A\s*\(/s) {
                                            my $inner =
                                                JQ::Lite::Util::_strip_wrapping_parens(
                                                    $alternative
                                                );
                                            my $trimmed = $alternative;
                                            $trimmed =~ s/^\s+|\s+$//g;
                                            if ($inner ne $trimmed) {
                                                my @nested =
                                                    JQ::Lite::Util::_split_top_level_commas(
                                                        $inner
                                                    );
                                                if (@nested > 1) {
                                                    push @pending, map {
                                                        ['alternative',
                                                            $stage_json,
                                                            $_, $suffix]
                                                    } reverse @nested;
                                                    next;
                                                }
                                            }
                                        }
                                        my @values = $self->run_query(
                                            $stage_json, $alternative
                                        );
                                        if (length $suffix) {
                                            push @pending, map {
                                                ['pipeline',
                                                    JQ::Lite::Util::_encode_json($_),
                                                    $suffix]
                                            } reverse @values;
                                        }
                                        else {
                                            push @branch_outputs, @values;
                                        }
                                        next;
                                    }

                                    my ($kind, $input_json, $remaining) = @$task;
                                    my @parts =
                                        JQ::Lite::Util::_split_top_level_pipes(
                                            $remaining
                                        );
                                    my ($comma_index, @alternatives);
                                    for (my $i = 0; $i < @parts; $i++) {
                                        # Unwrapped tail alternatives are
                                    # filters too: visit each before an
                                    # eventual failing later alternative.
                                        my $inner =
                                            JQ::Lite::Util::_strip_wrapping_parens(
                                                $parts[$i]
                                            );
                                        my @candidates =
                                            JQ::Lite::Util::_split_top_level_commas(
                                                $inner
                                            );
                                        if (@candidates > 1) {
                                            $comma_index = $i;
                                            @alternatives = @candidates;
                                            last;
                                        }
                                    }
                                    if (!defined $comma_index) {
                                        push @branch_outputs,
                                            $self->run_query(
                                                $input_json, $remaining
                                            );
                                        next;
                                    }

                                    my @prefix = $comma_index > 0
                                        ? @parts[0 .. $comma_index - 1] : ();
                                    my @suffix = $comma_index < $#parts
                                        ? @parts[$comma_index + 1 .. $#parts]
                                        : ();
                                    my @prefix_values = @prefix
                                        ? $self->run_query(
                                            $input_json, join(' | ', @prefix)
                                        )
                                        : ();
                                    my @input_jsons = @prefix
                                        ? map {
                                            JQ::Lite::Util::_encode_json($_)
                                        } @prefix_values
                                        : ($input_json);
                                    my $suffix = join(' | ', @suffix);
                                    # LIFO: push inputs and alternatives
                                    # in reverse, but evaluate them in
                                    # original left-to-right order.
                                    for my $stage_json (reverse @input_jsons) {
                                        push @pending, map {
                                            ['alternative',
                                                $stage_json, $_, $suffix]
                                        } reverse @alternatives;
                                    }
                                }
                            };

                            # A parenthesized comma expression can
                            # generate multiple inputs for one pipeline,
                            # for example (0, 1/0) | . + 1. Run its
                            # alternatives in source order so a later
                            # failing alternative cannot erase outputs
                            # from earlier completed alternatives.
                            my @comma_head_parts;
                            if (@stages > 1) {
                                my $head = $stages[0];
                                my $inner =
                                    JQ::Lite::Util::_strip_wrapping_parens($head);
                                # A comma-producing head need not have
                                # explicit parentheses after the enclosing
                                # try(...) wrapper has been stripped.
                                # Route each head alternative through every
                                # downstream pipeline stage in source order.
                                @comma_head_parts =
                                    JQ::Lite::Util::_split_top_level_commas(
                                        $inner
                                    );
                            }
                            my @iterator_heads;
                            if (@stages) {
                                my $head = $stages[0];
                                if (@stages > 1 && $head =~
                                    /\A\s*\.(?:\[\s*\]|[A-Za-z_]\w*\[\s*\])\??\s*\z/s)
                                {
                                    @iterator_heads = ($head);
                                }
                                elsif ($head =~
                                    /\A\s*(\.(?:\[\s*\]|[A-Za-z_]\w*\[\s*\])\??)((?:\[\s*\]\??)+)\s*\z/s)
                                {
                                    # A simple iterator head can contain
                                    # two or more nested stages, e.g.
                                    # .[][][], .items[][], or .[][][]?.
                                    # Split only complete literal suffixes:
                                    # evaluate every level independently,
                                    # so a later inner error cannot erase
                                    # already completed member outputs.
                                    my ($first, $suffixes) = ($1, $2);
                                    @iterator_heads = ($first);
                                    while ($suffixes =~ /(\[\s*\]\??)/g) {
                                        push @iterator_heads, '.' . $1;
                                    }
                                }
                            }
                            if (@stages > 1
                                && ($unwrapped =~
                                    /\(\s*(?:range\([^()]*\)|recurse(?:\(\s*\.\[\s*\]\??\s*\))?)\s*\|/s
                                    || $unwrapped =~
                                    /\(\s*recurse\(\s*\.\[\s*\]\?\s*\|/s
                                    || $unwrapped =~
                                    /\(\s*recurse\(\s*\.[A-Za-z_]\w*\[\s*\]\??\s*\|/s
                                    || $unwrapped =~
                                    /\(\s*recurse\(\s*\.\[\s*"(?:\\.|[^"\\])*"\s*\]\[\s*\]\??\s*\|/s
                                    || $unwrapped =~
                                    /\(\s*recurse\(\s*\."(?:\\.|[^"\\])*"\s*\[\s*\]\??\s*\|/s
                                    || JQ::Lite::Util::_is_nested_scoped_computed_recurse($unwrapped)))
                            {
                                # Nested default, optional, strict, and
                                # literal range generators can complete
                                # outputs before a later tail error.
                                # Reuse the shared audited computed-child
                                # matcher for nested custom recurse pipelines.
                                # This keeps routing and the null-node error
                                # guard in sync for one to three simple
                                # computed selectors, literal quoted fields,
                                # and bounded signed numeric indices.
                                # Other expressions remain on the original
                                # evaluation path.
                                JQ::Lite::Util::_visit_update_rhs_results(
                                    $self, $value, $unwrapped, sub {
                                        push @branch_outputs, $_[0];
                                        return 0;
                                    }
                                );
                            }
                            elsif (@comma_head_parts > 1) {
                                shift @stages;
                                my $tail = join(' | ', @stages);
                                for my $alternative (@comma_head_parts) {
                                    # A completed alternative is a stream.
                                    # Feed each emitted value through the
                                    # tail immediately, before attempting
                                    # the next alternative. Exceptions
                                    # propagate to the surrounding try.
                                    my @head_values = $self->run_query(
                                        $json, $alternative
                                    );
                                    for my $head_value (@head_values) {
                                        $emit_tail->(
                                            JQ::Lite::Util::_encode_json(
                                                $head_value
                                            ),
                                            $tail
                                        );
                                    }
                                }
                            }
                            elsif (@stages > 1 && $stages[0] =~
                                /\A\s*range\(([^()]*)\)\s*\z/s)
                            {
                                # Reuse the update-RHS range visitor to
                                # generate each number on demand. A later
                                # tail error terminates this visitor before
                                # generating unused numbers, while retaining
                                # outputs from already completed numbers.
                                # Scope this to simple range(...) heads;
                                # more complex argument filters need their
                                # own semantic audit.
                                my @args =
                                    JQ::Lite::Util::_parse_range_arguments($1);
                                shift @stages;
                                my $tail = join(' | ', @stages);
                                JQ::Lite::Util::_visit_range_sequence(
                                    \@args, sub {
                                        my ($number) = @_;
                                        $emit_tail->(
                                            JQ::Lite::Util::_encode_json($number),
                                            $tail
                                        );
                                        return 0;
                                    }
                                );
                            }
                            elsif (@stages > 1 && $stages[0] =~
                                /\A\s*recurse(?:\(\s*(\.\[\s*\]\?)\s*\))?\s*\z/s)
                            {
                                # Reuse the update RHS depth-first recurse
                                # visitor for the default generator and its
                                # optional child iterator, recurse(.[]?).
                                # Pass each emitted value directly to the
                                # remaining try pipeline before expanding
                                # any unneeded descendants. A later tail
                                # error leaves earlier completed outputs
                                # intact and stops traversal immediately.
                                my $child_filter = defined($1) ? $1 : undef;
                                shift @stages;
                                my $tail = join(' | ', @stages);
                                JQ::Lite::Util::_visit_update_rhs_recurse(
                                    $self, $value, $child_filter, sub {
                                        my ($recur_value) = @_;
                                        $emit_tail->(
                                            JQ::Lite::Util::_encode_json($recur_value),
                                            $tail
                                        );
                                        return 0;
                                    }
                                );
                            }
                            elsif (@stages && $stages[0] =~
                                /\A\s*recurse\(\s*\.\[\s*\]\s*\)\s*\z/s)
                            {
                                # Strict recurse(.[]) yields the current
                                # node before attempting its child iterator.
                                # A scalar/null leaf therefore remains a
                                # completed output, then triggers an error
                                # when its strict .[] expansion is required.
                                # An explicit iterative enter/expand stack
                                # preserves that jq order and avoids adding
                                # call-stack depth for nested arrays.
                                shift @stages;
                                my $tail = @stages
                                    ? join(' | ', @stages) : '.';
                                my @pending = ([$value, 0]);
                                while (@pending) {
                                    my ($node, $expand) = @{ pop @pending };
                                    my $node_json =
                                        JQ::Lite::Util::_encode_json($node);
                                    if (!$expand) {
                                        $emit_tail->($node_json, $tail);
                                        push @pending, [$node, 1];
                                        next;
                                    }
                                    my @children = $self->run_query(
                                        $node_json, '.[]'
                                    );
                                    push @pending, map {
                                        [$_, 0]
                                    } reverse @children;
                                }
                            }
                            elsif (@stages && $stages[0] =~
                                /\A\s*recurse\((.+)\)\s*\z/s)
                            {
                                # Custom recurse child filters have the
                                # same yield-then-expand ordering as jq.
                                # Reuse the existing update-RHS visitor:
                                # it evaluates each child filter output,
                                # recursively emits the child's subtree,
                                # and only then requests the next sibling.
                                # An error in the custom filter or tail
                                # keeps all previously completed results.
                                my $child_filter = $1;
                                $child_filter =~ s/^\s+|\s+$//g;
                                shift @stages;
                                my $tail = @stages
                                    ? join(' | ', @stages) : '.';
                                JQ::Lite::Util::_visit_update_rhs_recurse(
                                    $self, $value, $child_filter, sub {
                                        my ($node) = @_;
                                        $emit_tail->(
                                            JQ::Lite::Util::_encode_json($node),
                                            $tail
                                        );
                                        return 0;
                                    }
                                );
                            }
                            elsif (@iterator_heads) {
                                shift @stages;
                                # With no downstream pipeline, each nested
                                # iterator value is itself the final result.
                                # Evaluating a complete nested head eagerly
                                # used to yield synthetic null instead.
                                my $tail = @stages
                                    ? join(' | ', @stages) : '.';
                                # Explicit DFS stack retains stream order
                                # without a self-referential callback and
                                # stops before visiting later members when
                                # an inner iterator or tail raises an error.
                                my @pending = ([$value, 0]);
                                while (@pending) {
                                    my ($current, $depth) =
                                        @{ pop @pending };
                                    my $current_json =
                                        JQ::Lite::Util::_encode_json($current);
                                    if ($depth == @iterator_heads) {
                                        $emit_tail->($current_json, $tail);
                                        next;
                                    }
                                    my @members = $self->run_query(
                                        $current_json,
                                        $iterator_heads[$depth]
                                    );
                                    push @pending, map {
                                        [$_, $depth + 1]
                                    } reverse @members;
                                }
                            }
                            elsif (@pipeline_comma_parts > 1) {
                                # For a general non-generator head, feed
                                # its values to the streaming comma stage
                                # and its remaining downstream stages.
                                my $head = shift @stages;
                                my @head_values = $self->run_query(
                                    $json, $head
                                );
                                my $tail = join(' | ', @stages);
                                for my $head_value (@head_values) {
                                    $emit_tail->(
                                        JQ::Lite::Util::_encode_json($head_value),
                                        $tail
                                    );
                                }
                            }
                            else {
                                @branch_outputs = $self->run_query($json, $branch);
                            }
                            1;
                        } or $error = $@;
                    }
                    # A failed member leaves its preceding, already
                    # completed member results intact; do not discard
                    # those just because the branch later threw.
                    push @outputs, @branch_outputs;
                    last if $error;
                }

                if (!$error) {
                    push @next_results, @outputs;
                    next VALUE;
                }

                # Successful branches remain visible before a later
                # failure is dropped or replaced by a catch handler.
                push @next_results, @outputs;

                # Structured evaluation errors are blessed references.
                # Explicitly stringify before passing their diagnostics
                # as jq catch input or storing the legacy $error variable.
                my $message = "$error";
                $message =~ s/\s+$// if defined $message;

                if (defined $catch_expr && length $catch_expr) {
                    my %existing = %{ $self->{_vars} || {} };
                    local $self->{_vars} = { %existing, error => $message };

                    # A catch handler is a filter, so its result is a stream.
                    # Evaluating it through the scalar expression shortcut
                    # turned a legitimate empty result into JSON null.
                    # Running the filter directly preserves empty/null/false
                    # outputs and lets errors propagate to an enclosing try.
                    # jq evaluates a catch handler on the error message,
                    # not on the input which caused the failure. Preserve
                    # the historical $error variable as a compatibility
                    # alias, but use the message as the filter input.
                    my $error_json = JQ::Lite::Util::_encode_json($message);
                    my @catch_outputs = $self->run_query($error_json, $catch_expr);
                    push @next_results, @catch_outputs;

                    next VALUE;
                }

                # jq 1.7 defines 'try f' as 'try f catch empty'.
                # Without an explicit catch, an error drops only this
                # input's results; do not turn it into JSON null.
                # Explicit 'catch null' still emits a real null value.
                next VALUE;
            }

            @$out_ref = @next_results;
            return 1;
        }

        # jq's // is weaker than comparison. For comparison-bearing
        # fallbacks, let the existing stream evaluator resolve the outer //
        # before comparison; empty left streams must select the fallback
        # instead of being swallowed as an operand of the right comparison.
        my ($fallback_lhs, $fallback_rhs) =
            JQ::Lite::Util::_split_top_level_operator($normalized, '//');
        if (defined($fallback_lhs) && defined($fallback_rhs)
            && $fallback_lhs =~ /\S/ && $fallback_rhs =~ /\S/)
        {
            my (undef, $left_compare) =
                JQ::Lite::Util::_split_top_level_comparison($fallback_lhs);
            my (undef, $right_compare) =
                JQ::Lite::Util::_split_top_level_comparison($fallback_rhs);
            if (defined($left_compare) || defined($right_compare)) {
                @next_results = ();
                for my $item (@results) {
                    JQ::Lite::Util::_emit_slice_bound_stream(
                        $self, $item, $normalized, sub {
                            push @next_results, $_[0];
                        }
                    );
                }
                @$out_ref = @next_results;
                return 1;
            }
        }

        # Stream-valued operands inside
        # "or"/"and" need stream semantics at each leaf. The legacy scalar
        # condition helper can misclassify filter operands as literals.
        if (JQ::Lite::Util::_is_streaming_logical_predicate($normalized)) {
            @next_results = ();
            for my $item (@results) {
                JQ::Lite::Util::_emit_slice_bound_stream(
                    $self, $item, $normalized, sub {
                        push @next_results, $_[0];
                    }
                );
            }
            @$out_ref = @next_results;
            return 1;
        }

        # Comparisons treat each operand as a filter evaluated against the
        # current input.  This is important after a pipe, where `length > 0`
        # must compare the length of the piped array rather than look for a
        # field named "length" on the original document.
        my ($comparison_lhs, $comparison_operator, $comparison_rhs)
            = JQ::Lite::Util::_split_top_level_comparison($normalized);
        if (defined($comparison_operator)) {
            my ($lhs_expr, $operator, $rhs_expr)
                = ($comparison_lhs, $comparison_operator, $comparison_rhs);
            $lhs_expr =~ s/^\s+|\s+$//g;
            $rhs_expr =~ s/^\s+|\s+$//g;

            if (length($lhs_expr) && length($rhs_expr)) {
                @next_results = ();
                for my $item (@results) {
                    # jq evaluates the right operand first. An empty stream
                    # yields no comparison, unlike one explicit JSON null.
                    my @rhs_values = _evaluate_comparison_operand($self, $item, $rhs_expr);
                    next unless @rhs_values;
                    my @lhs_values = _evaluate_comparison_operand($self, $item, $lhs_expr);

                    for my $rhs (@rhs_values) {
                        for my $lhs (@lhs_values) {
                            push @next_results,
                                JQ::Lite::Util::_compare_values($lhs, $operator, $rhs)
                                ? JSON::PP::true
                                : JSON::PP::false;
                        }
                    }
                }
                @$out_ref = @next_results;
                return 1;
            }
        }

        # Complete slices and supported literal suffix paths must retain
        # every value from their stream, including one null on a missing
        # source or no values from an empty computed bound. Otherwise the
        # scalar arithmetic fallback below collapses the slice result.
        my ($literal_slice_chain) =
            JQ::Lite::Util::_split_simple_bracket_slice_chain($normalized);
        if (JQ::Lite::Util::_is_complete_simple_bracket_slice($normalized)
            || JQ::Lite::Util::_is_complete_indexed_source_bracket_slice($normalized)
            || defined($literal_slice_chain)) {
            my @slice_values;
            my $all_slice_ok = 1;
            for my $item (@results) {
                my ($values, $ok) =
                    JQ::Lite::Util::_evaluate_value_expression(
                        $self, $item, $normalized
                    );
                if (!$ok) {
                    $all_slice_ok = 0;
                    last;
                }
                push @slice_values, @$values;
            }
            if ($all_slice_ok) {
                @$out_ref = @slice_values;
                return 1;
            }
        }

        if (JQ::Lite::Util::_looks_like_expression($normalized)) {
            my @evaluated;
            my $all_ok = 1;

            for my $item (@results) {
                my ($values, $ok) = JQ::Lite::Util::_evaluate_value_expression($self, $item, $normalized);
                if ($ok) {
                    if (@$values) {
                        push @evaluated, $values->[0];
                    }
                    else {
                        push @evaluated, undef;
                    }
                }
                else {
                    $all_ok = 0;
                    last;
                }
            }

            if ($all_ok) {
                @$out_ref = @evaluated;
                return 1;
            }
        }

        # support for addition (. + expr)
        if ($normalized =~ /^\.\s*\+\s*(.+)$/s) {
            my $rhs_expr = $1;
            @next_results = map {
                my $lhs = $_;
                my ($rhs_values, $rhs_ok) = JQ::Lite::Util::_evaluate_value_expression($self, $lhs, $rhs_expr);
                my $rhs = ($rhs_ok && @$rhs_values) ? $rhs_values->[0] : undef;
                JQ::Lite::Util::_apply_addition($lhs, $rhs);
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        my ($add_lhs, $add_rhs) = JQ::Lite::Util::_split_top_level_operator($normalized, '+');
        if (defined $add_lhs && defined $add_rhs) {
            @next_results = map {
                my ($values, $ok) = JQ::Lite::Util::_evaluate_value_expression($self, $_, $normalized);
                ($ok && @$values) ? $values->[0] : undef;
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for array constructors [expr, expr, ...]
        if ($normalized =~ /^\[(.*)\]$/s) {
            my $inner = $1;
            my @elements = ();
            if ($inner =~ /\S/) {
                @elements = JQ::Lite::Util::_split_top_level_commas($inner);
            }

            for my $item (@results) {
                my @built;

                for my $element (@elements) {
                    next if !defined $element;
                    $element =~ s/^\s+|\s+$//g;
                    next if $element eq '';

                    # An empty filter stream contributes no array element.
                    push @built, _evaluate_constructor_member(
                        $self, $item, $element
                    );
                }

                push @next_results, \@built;
            }

            # handle empty [] constructor
            if (!@elements) {
                @next_results = map { [] } @results;
            }

            @$out_ref = @next_results;
            return 1;
        }

        # support for object constructors {key: expr, ...}
        if ($normalized =~ /^\{(.*)\}$/s) {
            my $inner = $1;
            my @pairs = ();
            if ($inner =~ /\S/) {
                @pairs = JQ::Lite::Util::_split_top_level_commas($inner);
            }

            for my $item (@results) {
                my @built = ({});

                for my $pair (@pairs) {
                    next if !defined $pair;

                    my ($raw_key, $raw_expr) = JQ::Lite::Util::_split_top_level_colon($pair);
                    next if !defined $raw_key;

                    my $key = JQ::Lite::Util::_interpret_object_key($raw_key);
                    next if !defined $key;

                    my $value_expr = defined $raw_expr ? $raw_expr : '';
                    $value_expr =~ s/^\s+|\s+$//g;
                    next if $value_expr eq '';

                    my @values = _evaluate_constructor_member(
                        $self, $item, $value_expr
                    );

                    # jq emits an object for each combination of emitted
                    # field values. A zero-value field suppresses the entire
                    # object stream; a single JSON null is still one value.
                    if (!@values) {
                        @built = ();
                        last;
                    }
                    my @next_built;
                    for my $partial (@built) {
                        for my $value (@values) {
                            push @next_built, { %$partial, $key => $value };
                        }
                    }
                    @built = @next_built;
                }

                push @next_results, @built;
            }

            if (!@pairs) {
                @next_results = map { {} } @results;
            }

            @$out_ref = @next_results;
            return 1;
        }

        if (my $foreach = JQ::Lite::Util::_parse_foreach_expression($normalized)) {
            @next_results = ();

            for my $value (@results) {
                my $json = JQ::Lite::Util::_encode_json($value);
                my @items = $self->run_query($json, $foreach->{generator});

                my $acc = _evaluate_scalar_expression($self, $value, $foreach->{init_expr});

                for my $element (@items) {
                    my %existing = %{ $self->{_vars} || {} };
                    local $self->{_vars} = { %existing, $foreach->{var_name} => $element };

                    $acc = _evaluate_scalar_expression($self, $acc, $foreach->{update_expr});

                    if (defined $foreach->{extract_expr} && length $foreach->{extract_expr}) {
                        my $output = _evaluate_scalar_expression($self, $acc, $foreach->{extract_expr});

                        push @next_results, $output;
                    }
                    else {
                        push @next_results, $acc;
                    }
                }
            }

            @$out_ref = @next_results;
            return 1;
        }

        if (my $if_expr = JQ::Lite::Util::_parse_if_expression($normalized)) {
            @next_results = ();

            for my $value (@results) {
                my $json     = JQ::Lite::Util::_encode_json($value);
                my $matched  = 0;

                BRANCH: for my $branch (@{ $if_expr->{branches} }) {
                    my @cond_results = $self->run_query($json, $branch->{condition});
                    my $truthy       = 0;

                    for my $cond_value (@cond_results) {
                        if (JQ::Lite::Util::_is_truthy($cond_value)) {
                            $truthy = 1;
                            last;
                        }
                    }

                    if (!$truthy && !@cond_results) {
                        $truthy = JQ::Lite::Util::_evaluate_condition($value, $branch->{condition}) ? 1 : 0;
                    }

                    next BRANCH unless $truthy;

                    my ($branch_values, $branch_ok) = JQ::Lite::Util::_evaluate_value_expression($self, $value, $branch->{then});

                    if ($branch_ok) {
                        push @next_results, @$branch_values;
                    }
                    else {
                        my @outputs = $self->run_query($json, $branch->{then});
                        push @next_results, @outputs;
                    }

                    $matched = 1;
                    last BRANCH;
                }

                next if $matched;

                if (defined $if_expr->{else}) {
                    my ($else_values, $else_ok) = JQ::Lite::Util::_evaluate_value_expression($self, $value, $if_expr->{else});

                    if ($else_ok) {
                        push @next_results, @$else_values;
                    }
                    else {
                        my @else_outputs = $self->run_query($json, $if_expr->{else});
                        push @next_results, @else_outputs;
                    }
                }
            }

            @$out_ref = @next_results;
            return 1;
        }

        if (my $reduce = JQ::Lite::Util::_parse_reduce_expression($normalized)) {
            @next_results = ();

            for my $value (@results) {
                my $json = JQ::Lite::Util::_encode_json($value);
                my @items = $self->run_query($json, $reduce->{generator});

                my $acc = _evaluate_scalar_expression($self, $value, $reduce->{init_expr});

                for my $element (@items) {
                    my %existing = %{ $self->{_vars} || {} };
                    local $self->{_vars} = { %existing, $reduce->{var_name} => $element };

                    $acc = _evaluate_scalar_expression($self, $acc, $reduce->{update_expr});
                }

                push @next_results, $acc;
            }

            @$out_ref = @next_results;
            return 1;
        }

        # Standalone and path-local iterators share type and optional rules.
        if ($part eq '.[]' || $part eq '.[]?') {
            my $optional = $part eq '.[]?';
            @next_results = ();
            for my $item (@results) {
                push @next_results,
                    JQ::Lite::Util::_v3_iterate_values($item, $optional);
            }
            @$out_ref = @next_results;
            return 1;
        }

        # support for select(...)
        if ($part =~ /^select\((.+)\)$/) {
            my $cond = $1;
            @next_results = ();

            my $has_wildcard_array = index($cond, '[]') != -1;
            my $has_comparison = ($cond =~ /(==|!=|>=|<=|>|<|\band\b|\bor\b|\bcontains\b|\bhas\b|\bmatch\b)/i);
            my $use_streaming_eval = $has_wildcard_array || !$has_comparison;

            # allow built-in filters like match() and test() to run so their errors surface
            $use_streaming_eval ||= ($cond =~ /^\s*(match|test|contains)\s*\(/);

            # A scoped slice comparison is a filter expression. The legacy
            # scalar condition helper can misclassify computed bounds on a
            # missing/null field, so use the established comparison stream.
            my ($select_lhs, $select_op, $select_rhs) =
                JQ::Lite::Util::_split_top_level_comparison($cond);
            my $has_streaming_predicate = 0;
            if (defined $select_op) {
                $select_lhs =~ s/^\s+|\s+$//g;
                $select_rhs =~ s/^\s+|\s+$//g;
                $has_streaming_predicate =
                    JQ::Lite::Util::_is_complete_simple_bracket_slice($select_lhs)
                    || JQ::Lite::Util::_is_complete_simple_bracket_slice($select_rhs);
            }
            # Stream-valued leaves can also be nested below an outer
            # or/and; the scalar predicate cannot preserve their cardinality.
            $has_streaming_predicate ||=
                JQ::Lite::Util::_has_streaming_predicate($cond);

            # A nonliteral comparison RHS is a filter, not a string literal.
            # The scalar legacy predicate interprets .b and empty as the
            # string ".b" and "empty", so select(.a != .b) and
            # select(.a != empty) can incorrectly select null-valued inputs.
            # Evaluate those through the full comparison filter and do not
            # resurrect a value when its RHS stream is empty.
            my $normalized_rhs = defined($select_op)
                ? JQ::Lite::Util::_strip_wrapping_parens($select_rhs) : '';
            my $has_filter_rhs_comparison = defined($select_op)
                && $normalized_rhs =~ /\A(?:\.|empty\b)/;
            $use_streaming_eval ||= $has_streaming_predicate
                || $has_filter_rhs_comparison;

            my $prepared = !$use_streaming_eval && defined($select_op)
                ? JQ::Lite::Util::_prepare_simple_select(
                    $select_lhs, $select_op, $select_rhs
                ) : undef;

            VALUE: for my $value (@results) {
                # Defer the scalar fallback only for stream-aware comparisons:
                # an empty RHS must prevent evaluating an invalid LHS.
                # Other legacy predicates still validate errors eagerly (e.g.
                # malformed =~ regexes), preserving the established API.
                my $simple;
                # The stream is authoritative even for nested comparisons.
                # A legacy-only predicate remains on its established scalar
                # path; reached legacy infix leaves in a stream are evaluated
                # at the leaf instead of eagerly visiting the whole condition.
                unless ($has_filter_rhs_comparison || $has_streaming_predicate) {
                    $simple = ($prepared ? $prepared->($value)
                        : JQ::Lite::Util::_evaluate_condition($value, $cond)) ? 1 : 0;
                }
                if ($use_streaming_eval) {
                    my $json = JQ::Lite::Util::_encode_json($value);
                    my $error;
                    my @cond_results;

                    {
                        local $@;
                        @cond_results = eval { $self->run_query($json, $cond) };
                        $error = $@;
                    }

                    die $error if $error;

                    if (@cond_results) {
                        my $truthy = 0;

                        for my $cond_value (@cond_results) {
                            # jq considers ONLY false and null falsy.
                            # Perl's scalar truth check also rejects 0
                            # and "", which are valid truthy filters.
                            next unless defined $cond_value;
                            my $type = JQ::Lite::Value::type_of($cond_value);
                            next if $type eq 'boolean' && !$cond_value;
                            $truthy++;
                        }

                        if ($truthy) {
                            push @next_results, (($value) x $truthy);
                        }

                        next VALUE;
                    }
                    # An empty comparison stream cannot select the input.
                    # Never resurrect a value via legacy scalar fallback.
                    next VALUE if $has_streaming_predicate
                        || $has_filter_rhs_comparison;
                }

                $simple = JQ::Lite::Util::_evaluate_condition($value, $cond) ? 1 : 0
                    unless defined $simple;
                if ($simple) {
                    push @next_results, $value;
                }
            }

            @$out_ref = @next_results;
            return 1;
        }

        my ($builtin_matched, $builtin_outputs)
            = JQ::Lite::Builtin->dispatch($self, $part, \@results);
        if ($builtin_matched) {
            @$out_ref = @{$builtin_outputs};
            return 1;
        }

        # Legacy built-in implementations below are retained temporarily while
        # parameterized handlers move to the registry. Exact-name built-ins are
        # dispatched by their category modules above.

        # support for assignment (e.g., .spec.replicas = 3)
        if (JQ::Lite::Util::_looks_like_assignment($part)) {
            my ($path, $value_spec, $operator) = JQ::Lite::Util::_parse_assignment_expression($part);

            @next_results = map {
                JQ::Lite::Util::_apply_assignment($self, $_, $path, $value_spec, $operator)
            } @results;

            @$out_ref = @next_results;
            return 1;
        }

        # Share the array dispatch; only comparison direction differs.
        if ($part eq 'sort' || $part eq 'sort_desc') {
            my $desc = $part eq 'sort_desc';
            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    my $cmp = JQ::Lite::Util::_smart_cmp();
                    [ sort { $desc ? $cmp->($b, $a) : $cmp->($a, $b) } @$_ ]
                }
                else { $_ }
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for unique
        if ($part eq 'unique') {
            @next_results = map {
                ref $_ eq 'ARRAY' ? [ JQ::Lite::Util::_uniq(@$_) ] : $_
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for unique_by(path)
        if ($part =~ /^unique_by\((.+?)\)$/) {
            my ($key_path, $use_entire_item)
                = JQ::Lite::Util::_normalize_path_argument($1);

            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    my %seen;
                    my @deduped;

                    for my $element (@$_) {
                        my $key_value = JQ::Lite::Util::_first_projected_key(
                            $element, $key_path, $use_entire_item
                        );

                        my $signature;
                        if (defined $key_value) {
                            $signature = JQ::Lite::Util::_key($key_value);
                        } else {
                            $signature = "\0__JQ_LITE_UNDEF__";
                        }

                        next if $seen{$signature}++;
                        push @deduped, $element;
                    }

                    \@deduped;
                } else {
                    $_;
                }
            } @results;

            @$out_ref = @next_results;
            return 1;
        }

        # support for limit(n)
        if ($part =~ /^limit\((.+)\)$/) {
            my $limit = _parse_nonnegative_count($1, 'limit', 'count');

            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    my $arr = $_;
                    my $end = $limit - 1;
                    $end = $#$arr if $end > $#$arr;
                    [ @$arr[0 .. $end] ]
                } else {
                    $_
                }
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # drop/tail differ only in the start of the retained suffix.
        if ($part =~ /^(drop|tail)\((.+)\)$/) {
            my ($name, $raw_count) = ($1, $2);
            my $count = _parse_nonnegative_count($raw_count, $name, 'count');

            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    my $arr = $_;
                    my $start = $name eq 'tail' ? @$arr - $count : $count;
                    $start = 0 if $start < 0;
                    $start > $#$arr ? [] : [ @$arr[$start .. $#$arr] ];
                }
                else { $_ }
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for chunks(n)
        if ($part =~ /^chunks\((.+)\)$/) {
            my $size = _parse_nonnegative_count($1, 'chunks', 'size');
            $size = 1 if $size < 1;

            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    my $arr = $_;
                    if (!@$arr) {
                        [];
                    } else {
                        my @chunks;
                        for (my $i = 0; $i < @$arr; $i += $size) {
                            my $end = $i + $size - 1;
                            $end = $#$arr if $end > $#$arr;
                            push @chunks, [ @$arr[$i .. $end] ];
                        }
                        \@chunks;
                    }
                } else {
                    $_;
                }
            } @results;

            @$out_ref = @next_results;
            return 1;
        }

        # support for range(...)
        if ($part =~ /^range\((.*)\)$/) {
            my $args_raw = $1;
            my @args     = JQ::Lite::Util::_parse_range_arguments($args_raw);

            @next_results = ();
            for my $value (@results) {
                push @next_results, JQ::Lite::Util::_apply_range($value, \@args);
            }

            @$out_ref = @next_results;
            return 1;
        }

        # support for map(...)
        if ($part =~ /^map\((.+)\)$/) {
            my $filter = $1;
            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    my @mapped;

                    for my $element (@$_) {
                        my @outputs = $self->run_query(JQ::Lite::Util::_encode_json($element), $filter);
                        push @mapped, @outputs if @outputs;
                    }

                    \@mapped;
                } else {
                    $_;
                }
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for map_values(filter)
        if ($part =~ /^map_values\((.+)\)$/) {
            my $filter = $1;
            @next_results = map { JQ::Lite::Util::_apply_map_values($self, $_, $filter) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for walk(filter)
        if ($part =~ /^walk\((.+)\)$/) {
            my $filter = $1;
            @next_results = map { JQ::Lite::Util::_apply_walk($self, $_, $filter) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for recurse([filter])
        if ($part =~ /^recurse(?:\((.*)\))?$/) {
            my $filter = defined $1 ? $1 : '';
            $filter =~ s/^\s+|\s+$//g;
            $filter = undef if $filter eq '';

            @next_results = map { JQ::Lite::Util::_apply_recurse($self, $_, $filter) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for enumerate()
        if ($part =~ /^enumerate(?:\(\))?$/) {
            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    my $arr = $_;
                    my @pairs;
                    for (my $idx = 0; $idx < @$arr; $idx++) {
                        push @pairs, { index => $idx, value => $arr->[$idx] };
                    }
                    \@pairs;
                } else {
                    $_;
                }
            } @results;

            @$out_ref = @next_results;
            return 1;
        }

        # support for with_entries(filter)
        if ($part =~ /^with_entries\((.+)\)$/) {
            my $filter = $1;
            @next_results = map { JQ::Lite::Util::_apply_with_entries($self, $_, $filter) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for transpose()
        if ($part eq 'transpose()' || $part eq 'transpose') {
            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    my $outer = $_;

                    if (!@$outer) {
                        [];
                    }
                    elsif (grep { ref $_ ne 'ARRAY' } @$outer) {
                        $_;
                    }
                    else {
                        my $limit = scalar(@{ $outer->[0] });
                        for (my $row = 1; $row < @$outer; $row++) {
                            my $length = scalar(@{ $outer->[$row] });
                            $limit = $length if $length < $limit;
                        }

                        if ($limit <= 0) {
                            [];
                        } else {
                            my @transposed;
                            for (my $idx = 0; $idx < $limit; $idx++) {
                                push @transposed, [ map { $_->[$idx] } @$outer ];
                            }
                            \@transposed;
                        }
                    }
                } else {
                    $_;
                }
            } @results;

            @$out_ref = @next_results;
            return 1;
        }

        # support for slice(start[, length])
        if ($part =~ /^slice(?:\((.*)\))?$/) {
            my $args_raw = defined $1 ? $1 : '';
            my @args     = JQ::Lite::Util::_parse_slice_arguments($args_raw);

            @next_results = map { JQ::Lite::Util::_apply_slice($_, @args) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for pluck(key)
        if ($part =~ /^pluck\((.+)\)$/) {
            my $key_path = $1;
            $key_path =~ s/^['"](.*)['"]$/$1/;
            $key_path =~ s/^\.//;

            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    my @collected = map {
                        my $item = $_;
                        my @values = JQ::Lite::Util::_traverse($item, $key_path);
                        @values ? $values[0] : undef;
                    } @$_;
                    \@collected;
                } else {
                    $_;
                }
            } @results;

            @$out_ref = @next_results;
            return 1;
        }

        # support for pick(key1, key2, ...)
        if ($part =~ /^pick\((.*)\)$/) {
            # Filter nulls while stringifying once, without materializing
            # an intermediate list of converted arguments.
            my @keys;
            for my $arg (JQ::Lite::Util::_parse_arguments($1)) {
                push @keys, "$arg" if defined $arg;
            }

            @next_results = map { JQ::Lite::Util::_apply_pick($_, \@keys) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # sum_by/avg_by share path normalization, array dispatch and numeric
        # projection; the final division is the only difference.
        if ($part =~ /^(sum|avg)_by\((.+)\)$/) {
            my ($average, $raw_path) = ($1 eq 'avg', $2);
            my ($key_path, $use_entire_item)
                = JQ::Lite::Util::_normalize_path_argument($raw_path);
            @next_results = map {
                ref($_) eq 'ARRAY'
                    ? _sum_or_avg_by($_, $key_path, $use_entire_item, $average)
                    : $_
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for median_by(path)
        if ($part =~ /^median_by\((.+)\)$/) {
            my ($key_path, $use_entire_item) = JQ::Lite::Util::_normalize_path_argument($1);

            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    my @numbers;
                    for my $element (@$_) {
                        push @numbers, JQ::Lite::Util::_project_numeric_values($element, $key_path, $use_entire_item);
                    }

                    JQ::Lite::Util::_median_value(@numbers);
                }
                else {
                    $_;
                }
            } @results;

            @$out_ref = @next_results;
            return 1;
        }

        # max_by/min_by share path validation and array dispatch; only the
        # comparison direction differs in the existing extreme-value helper.
        if ($part =~ /^(max|min)_by\((.+)\)$/) {
            my ($mode, $raw_path) = ($1, $2);
            my ($key_path, $use_entire_item)
                = JQ::Lite::Util::_normalize_path_argument($raw_path);

            @next_results = map {
                ref($_) eq 'ARRAY'
                    ? JQ::Lite::Util::_extreme_by($_, $key_path, $use_entire_item, $mode)
                    : $_
            } @results;

            @$out_ref = @next_results;
            return 1;
        }

        if ($part eq 'tonumber()' || $part eq 'tonumber') {
            @next_results = map { JQ::Lite::Util::_tonumber($_) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for percentile(p)
        if ($part =~ /^percentile(?:\((.*)\))?$/) {
            my $args_raw = defined $1 ? $1 : '';
            my @args     = length $args_raw ? JQ::Lite::Util::_parse_arguments($args_raw) : ();
            my $fraction = @args ? JQ::Lite::Util::_normalize_percentile($args[0]) : 0.5;

            @next_results = map {
                if (ref $_ eq 'ARRAY' && @$_) {
                    my @numbers = sort { $a <=> $b }
                        JQ::Lite::Util::_extract_numeric_values($_);

                    if (@numbers) {
                        defined $fraction ? JQ::Lite::Util::_percentile_value(\@numbers, $fraction) : undef;
                    }
                    else {
                        undef;
                    }
                }
                else {
                    $_;
                }
            } @results;

            @$out_ref = @next_results;
            return 1;
        }

        # support for mode
        if ($part eq 'mode') {
            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    if (!@$_) {
                        undef;
                    } else {
                        my %counts;
                        my %values;
                        my %first_index;
                        my $max_count  = 0;
                        my $best_index = undef;
                        my $mode_key;

                        for (my $i = 0; $i < @{$_}; $i++) {
                            my $item = $_->[$i];
                            next unless defined $item;

                            my $key = JQ::Lite::Util::_key($item);
                            next unless defined $key;

                            $counts{$key}++;
                            $values{$key}      //= $item;
                            $first_index{$key} //= $i;

                            my $count = $counts{$key};
                            my $index = $first_index{$key};

                            if (!defined $mode_key
                                || $count > $max_count
                                || ($count == $max_count
                                    && (!defined $best_index || $index < $best_index))) {
                                $mode_key   = $key;
                                $max_count  = $count;
                                $best_index = $index;
                            }
                        }

                        defined $mode_key ? $values{$mode_key} : undef;
                    }
                } else {
                    $_;
                }
            } @results;

            @$out_ref = @next_results;
            return 1;
        }

        # Both array statistics share population variance calculation.
        # Standard deviation alone takes the square root.
        if ($part eq 'variance' || $part eq 'stddev') {
            my $stddev = $part eq 'stddev';
            @next_results = map {
                if (ref $_ eq 'ARRAY') {
                    my @numbers = JQ::Lite::Util::_extract_numeric_values($_);
                    if (@numbers) {
                        my $mean = sum(@numbers) / @numbers;
                        my $variance = sum(map { ($_ - $mean) ** 2 } @numbers) / @numbers;
                        $stddev ? sqrt($variance) : $variance;
                    }
                    else { undef }
                }
                else { $_ }
            } @results;

            @$out_ref = @next_results;
            return 1;
        }

        # Legacy groupers share path dispatch, not their output semantics.
        if ($part =~ /^(group_count|group_by)\((.+)\)$/) {
            my ($name, $key_path) = ($1, $2);
            my $apply = $name eq 'group_by'
                ? \&JQ::Lite::Util::_group_by
                : \&JQ::Lite::Util::_group_count;
            @next_results = map { $apply->($_, $key_path) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # all()/any() share the supported spelling and stream dispatcher.
        # Their private implementations preserve opposite quantifier semantics.
        if ($part =~ /^(all|any)(?:\((.*)\))?$/) {
            my ($name, $expr) = ($1, $2);
            $expr = undef if defined($expr) && $expr eq '';
            my $apply = $name eq 'all'
                ? \&JQ::Lite::Util::_apply_all
                : \&JQ::Lite::Util::_apply_any;

            @next_results = map { $apply->($self, $_, $expr) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for join(", ")
        if ($part =~ /^join\((.*?)\)$/) {
            my $sep = JQ::Lite::Util::_parse_string_argument($1);

            @next_results = map {
                die 'join(): input must be an array' if ref($_) ne 'ARRAY';
                my @parts;
                for my $item (@$_) {
                    if (!defined $item) {
                        push @parts, '';
                        next;
                    }

                    if (ref($item) eq 'JSON::PP::Boolean') {
                        push @parts, $item ? 'true' : 'false';
                        next;
                    }

                    if (ref $item) {
                        die 'join(): array elements must be scalars';
                    }

                    push @parts, "$item";
                }

                join($sep, @parts)
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for sort_by(key)
        if ($part =~ /^sort_by\((.+?)\)$/) {
            my $key_path = $1;
            $key_path =~ s/^\.//;  # Remove leading dot
        
            my $cmp = JQ::Lite::Util::_smart_cmp();
            my $simple_key = $part =~ /\Asort_by\(\.[A-Za-z_]\w*\)\z/;
            @next_results = ();

            for my $item (@results) {
                if (ref $item eq 'ARRAY') {
                    my @sorted = sort {
                        # The default one-step traversal on a plain hash
                        # only probes that field. Keep the generic visitor
                        # for nested arrays, complex keys and tied hashes.
                        if ($simple_key && ref($a) eq 'HASH' && ref($b) eq 'HASH'
                            && !defined(tied %$a) && !defined(tied %$b)) {
                            my $a_val = exists $a->{$key_path} ? $a->{$key_path} : undef;
                            my $b_val = exists $b->{$key_path} ? $b->{$key_path} : undef;
                            $cmp->($a_val // '', $b_val // '');
                        }
                        else {
                            my $a_val = (JQ::Lite::Util::_traverse($a, $key_path))[0] // '';
                            my $b_val = (JQ::Lite::Util::_traverse($b, $key_path))[0] // '';
                            $cmp->($a_val, $b_val);
                        }
                    } @$item;
        
                    push @next_results, \@sorted;
                } else {
                    push @next_results, $item;
                }
            }
        
            @$out_ref = @next_results;
            return 1;
        }

        # support for del(key)
        if ($part =~ /^del\((.+?)\)$/) {
            my $key = $1;
            $key =~ s/^\s+|\s+$//g;             # allow whitespace around argument
            # Quoted and bare keys retain the legacy literal-key contract.
            # A leading dot outside quotes denotes a jq path.
            if ($key =~ /\A\./) {
                my $steps = JQ::Lite::Util::_parse_v3_literal_iterator_path($key, 0, 1);
                die JQ::Lite::Error::Parse->new(
                    message => 'del() requires a literal field or index path'
                ) unless $steps && @$steps && !grep {
                    @$_ != 2 || ($_->[0] ne 'field' && $_->[0] ne 'index')
                } @$steps;
                my @segments = map {
                    +{ type => $_->[0] eq 'field' ? 'key' : 'index', value => $_->[1] }
                } @$steps;
                @$out_ref = map {
                    # Refuse invalid container types before deleting on a copy.
                    JQ::Lite::Util::_traverse_v3_field_iterator($_, $key, $steps);
                    my $copy = JQ::Lite::Util::_clone_for_assignment($_);
                    JQ::Lite::Util::_delete_update_assignment_path($copy, \@segments);
                    $copy
                } @results;
                return 1;
            }
            $key =~ s/^['"](.*?)['"]$/$1/;  # remove quotes

            @next_results = map {
                if (ref $_ eq 'HASH') {
                    my %copy = %$_;  # shallow copy
                    delete $copy{$key};
                    \%copy
                } else {
                    $_
                }
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for delpaths(paths_expr)
        if ($part =~ /^delpaths\((.*)\)$/) {
            my $filter = $1;
            $filter =~ s/^\s+|\s+$//g;

            @next_results = map { JQ::Lite::Util::_apply_delpaths($self, $_, $filter) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # Literal regex functions share argument decoding, not matching
        # semantics: each existing implementation owns its result and errors.
        if ($part =~ /^(test|match)\((.+)\)$/) {
            my ($function, $args) = ($1, $2);
            my ($pattern_expr, $flags_expr) = JQ::Lite::Util::_split_semicolon_arguments($args, 2);
            my $pattern = defined $pattern_expr ? JQ::Lite::Util::_parse_string_argument($pattern_expr) : '';
            my $flags   = defined $flags_expr   ? JQ::Lite::Util::_parse_string_argument($flags_expr)   : '';
            my $apply = $function eq 'test'
                ? \&JQ::Lite::Util::_apply_test
                : \&JQ::Lite::Util::_apply_match;

            @next_results = map { $apply->($_, $pattern, $flags) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # Share search argument decoding and stream dispatch. Each builtin
        # retains its existing first/last/all-match implementation.
        if ($part =~ /^(indices|r?index)\((.*)\)$/) {
            my ($name, $argument) = ($1, $2);
            my @args = JQ::Lite::Util::_parse_arguments($argument);
            my $needle = @args ? $args[0] : undef;
            my $last = $name eq 'rindex';

            @next_results = map {
                $name eq 'indices'
                    ? JQ::Lite::Util::_apply_indices($_, $needle)
                    : JQ::Lite::Util::_apply_index($_, $needle, $last)
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # These v2 path enumerators share their output-stream handling.
        # Keep each existing accepted spelling and collector unchanged.
        if ($part eq 'paths()' || $part eq 'paths'
            || $part =~ /^paths\(\s*scalars\s*\)$/)
        {
            my $collect = $part eq 'paths()' || $part eq 'paths'
                ? \&JQ::Lite::Util::_apply_paths
                : \&JQ::Lite::Util::_apply_scalar_paths;
            @next_results = ();
            for my $value (@results) {
                my $paths = $collect->($value);
                push @next_results, @$paths;
            }

            @$out_ref = @next_results;
            return 1;
        }

        # support for leaf_paths()
        if ($part eq 'leaf_paths()' || $part eq 'leaf_paths') {
            @next_results = map { JQ::Lite::Util::_apply_leaf_paths($_) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for getpath(path_expr)
        if ($part =~ /^getpath\((.*)\)$/) {
            my $path_expr = defined $1 ? $1 : '';

            @next_results = map { JQ::Lite::Util::_apply_getpath($self, $_, $path_expr) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for setpath(path_expr; value_expr)
        if ($part =~ /^setpath\((.*)\)$/) {
            my $args_raw = defined $1 ? $1 : '';
            my ($paths_expr, $value_expr) = JQ::Lite::Util::_split_semicolon_arguments($args_raw, 2);

            @next_results = map { JQ::Lite::Util::_apply_setpath($self, $_, $paths_expr, $value_expr) } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for path()
        if ($part eq 'path') {
            @next_results = map {
                if (ref $_ eq 'HASH') {
                    [ sort keys %$_ ]
                }
                elsif (ref $_ eq 'ARRAY') {
                    [ 0..$#$_ ]
                }
                else {
                    ''
                }
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for is_empty
        if ($part eq 'is_empty') {
            @next_results = map {
                (ref $_ eq 'ARRAY' && !@$_) || (ref $_ eq 'HASH' && !%$_)
                    ? JSON::PP::true
                    : JSON::PP::false
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for not (logical negation)
        if ($part eq 'not' || $part eq 'not()') {
            @next_results = map {
                JQ::Lite::Util::_is_truthy($_) ? JSON::PP::false : JSON::PP::true
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # support for jq's alternative operator: lhs // rhs
        # Reuse the quote-aware split above. A URL may itself contain //.
        if (defined($fallback_lhs) && defined($fallback_rhs)
            && $fallback_lhs =~ /\S/ && $fallback_rhs =~ /\S/)
        {
            @$out_ref = map {
                JQ::Lite::Util::_apply_coalesce($self, $_, $fallback_lhs, $fallback_rhs)
            } @results;
            return 1;
        }

        # support for default(value)
        if ($part =~ /^default\((.+)\)$/) {
            my $default_value = $1;
            $default_value =~ s/^['"](.*?)['"]$/$1/;

            @results = @results ? @results : (undef);

            @next_results = map {
                defined($_) ? $_ : $default_value
            } @results;
            @$out_ref = @next_results;
            return 1;
        }

        # Fallback: value expressions (including literals like null/0/"text")
        {
            my $all_ok = 1;
            @next_results = ();

            for my $item (@results) {
                my ($values, $ok) = JQ::Lite::Util::_evaluate_value_expression($self, $item, $part);
                if ($ok) {
                    if (@$values) {
                        push @next_results, @$values;
                    }
                    else {
                        push @next_results, undef;
                    }
                }
                else {
                    $all_ok = 0;
                    last;
                }
            }

            if ($all_ok) {
                @$out_ref = @next_results;
                return 1;
            }
        }

    return 0;
}

# Common legacy array-count argument validation. Keep each original
# function name and error label, and do not broaden accepted syntax.
sub _parse_nonnegative_count {
    my ($raw, $name, $label) = @_;
    $raw =~ s/^\s+|\s+$//g;
    die "$name(): $label must be a non-negative integer"
        unless $raw =~ /^\d+$/;
    return $raw + 0;
}

# Share the existing numeric projection with median_by. Preserve v2's
# per-value addition order; avg_by still divides by numeric output count.
sub _sum_or_avg_by {
    my ($array, $key_path, $use_entire_item, $average) = @_;
    my ($sum, $count) = (0, 0);

    for my $element (@$array) {
        for my $num (JQ::Lite::Util::_project_numeric_values(
            $element, $key_path, $use_entire_item
        )) {
            $sum += $num;
            ++$count;
        }
    }

    return $average && $count ? $sum / $count : $sum;
}

# Plain named fields and value expressions share the established shortcut.
# Optional, quoted, indexed and iterator paths need the query evaluator to
# preserve null/no-output distinctions and their existing path error policy.
sub _evaluate_comparison_operand {
    my ($self, $context, $expr) = @_;
    my $copy = JQ::Lite::Util::_strip_wrapping_parens($expr);
    $copy =~ s/^\s+|\s+$//g;

    # Grouped alternatives and pipelines are comparison operands, not
    # outer defaults or pipeline stages. Reuse the stream visitor to
    # preserve their outputs before evaluating the left operand.
    if (JQ::Lite::Util::_is_grouped_stream_operand($expr)) {
        my @values;
        JQ::Lite::Util::_emit_slice_bound_stream(
            $self, $context, $copy, sub { push @values, $_[0] }
        );
        return @values;
    }

    # Nonliteral bracket arrays are filter constructors, not index paths.
    # The value helper parses their leading '[' as a legacy bracket lookup
    # and can report a successful empty stream for a valid array filter.
    # JSON literal arrays remain on the existing value shortcut.
    if ($copy =~ /\A\[/) {
        my $is_json_literal = eval {
            JQ::Lite::Util::_decode_json($copy);
            1;
        };
        return $self->run_query(JQ::Lite::Util::_encode_json($context), $expr)
            unless $is_json_literal;
    }

    # Simple root/named-field slices share the null-aware value evaluator,
    # including fractional and computed bounds. It preserves actual null
    # results without fabricating outputs for `empty` bound streams.
    my $simple_slice =
        JQ::Lite::Util::_is_complete_simple_bracket_slice($copy)
        || JQ::Lite::Util::_is_complete_indexed_source_bracket_slice($copy);
    my ($slice_chain) =
        JQ::Lite::Util::_split_simple_bracket_slice_chain($copy);

    if ($copy !~ /\A\./
        || $copy =~ /\A\.(?:[A-Za-z_][A-Za-z_0-9]*(?:\.[A-Za-z_][A-Za-z_0-9]*)*)?\z/
        || $simple_slice || defined($slice_chain))
    {
        my ($values, $ok) = JQ::Lite::Util::_evaluate_value_expression($self, $context, $copy);
        return @$values if $ok;
    }

    return $self->run_query(JQ::Lite::Util::_encode_json($context), $expr);
}

# Preserve reduce/foreach's existing scalar evaluation: use the first
# value, or undef for no output. Fallback filters are fully evaluated so
# errors in later outputs still propagate; this is not a lazy visitor.
sub _evaluate_scalar_expression {
    my ($self, $context, $expr) = @_;
    my ($values, $ok) = JQ::Lite::Util::_evaluate_value_expression($self, $context, $expr);
    return @$values ? $values->[0] : undef if $ok;

    my @outputs = $self->run_query(JQ::Lite::Util::_encode_json($context), $expr);
    return @outputs ? $outputs[0] : undef;
}

1;
