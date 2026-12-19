package JQ::Lite::Util;

use strict;
use warnings;

use JSON::PP ();
use Scalar::Util qw(looks_like_number);
use Encode qw(encode is_utf8);
use JQ::Lite::Expression ();
use JQ::Lite::Value ();

our $JSON_DECODER     = _build_json_decoder();
our $FROMJSON_DECODER = _build_json_decoder();
our $TOJSON_ENCODER   = JSON::PP->new->utf8->allow_nonref;

sub _build_json_decoder {
    my $decoder = JSON::PP->new->utf8->allow_nonref;

    if ($decoder->can('boolean_values')) {
        $decoder->boolean_values(JSON::PP::false, JSON::PP::true);
    }

    return $decoder;
}

sub _encode_json {
    my ($value) = @_;
    return $TOJSON_ENCODER->encode($value);
}

sub _decode_json {
    my ($text) = @_;

    if (defined $text && is_utf8($text, 1)) {
        $text = encode('UTF-8', $text);
    }

    return $JSON_DECODER->decode($text);
}

# JSON::PP 2.27300_01 accepts // comments even in strict mode. When
# probing a filter for a JSON literal, keep jq alternatives for the
# evaluator. Skip quoted JSON strings, including escaped quotes and URLs.
sub _decode_query_literal {
    my ($text) = @_;
    die "jq alternative is not a JSON literal\n"
        if index($text, '//') >= 0 && $text =~ m{"(?:[^"\\]++|\\.)*+"(*SKIP)(*FAIL)|//}s;
    return _decode_json($text);
}

# Fixed bracket pairs are shared by independent parser scans. Their quote,
# nesting, and early-return policies stay local to each parser.
my %BRACKET_PAIRS = (
    '(' => ')',
    '[' => ']',
    '{' => '}',
);
my %BRACKET_CLOSING = reverse %BRACKET_PAIRS;

sub _are_brackets_balanced {
    my ($text, $terminal_square_ref) = @_;

    return 1 unless defined $text && length $text;

    my @stack;
    my $square_open;
    my $string;
    my $escape = 0;

    # A global regex advances by one character without creating a split
    # list or repeatedly seeking UTF-8 character offsets with substr.
    pos($text) = 0;
    while ($text =~ /\G(.)/sg) {
        my $char = $1;
        if (defined $string) {
            if ($escape) {
                $escape = 0;
                next;
            }

            if ($char eq '\\') {
                $escape = 1;
                next;
            }

            if ($char eq $string) {
                undef $string;
            }

            next;
        }

        if ($char eq "'" || $char eq '"') {
            $string = $char;
            next;
        }

        if (exists $BRACKET_PAIRS{$char}) {
            $square_open = ($char eq '[' ? pos($text) - 1 : undef)
                if $terminal_square_ref && !@stack;
            push @stack, $char;
            next;
        }

        if (exists $BRACKET_CLOSING{$char}) {
            return 0 unless @stack;
            my $open = pop @stack;
            return 0 unless $BRACKET_PAIRS{$open} eq $char;
            if ($terminal_square_ref && !@stack && $char eq ']'
                && pos($text) == length($text))
            {
                $$terminal_square_ref = $square_open;
            }
            next;
        }
    }

    return !@stack && !defined $string;
}

sub _strip_wrapping_parens {
    my ($text) = @_;

    return '' unless defined $text;

    my $copy = $text;
    $copy =~ s/^\s+|\s+$//g;

    while ($copy =~ /^\((.*)\)$/s) {
        my $inner = $1;
        last unless _are_brackets_balanced($inner);
        $inner =~ s/^\s+|\s+$//g;
        $copy = $inner;
    }

    return $copy;
}

sub _split_top_level_delimiter {
    my ($text, $delimiter) = @_;

    return unless defined $text;

    my @stack;
    my $string;
    my $escape = 0;
    my @parts;
    my $start = 0;

    for (my $i = 0; $i < length $text; $i++) {
        my $char = substr($text, $i, 1);

        if (defined $string) {
            if ($escape) {
                $escape = 0;
                next;
            }

            if ($char eq '\\') {
                $escape = 1;
                next;
            }

            if ($char eq $string) {
                undef $string;
            }

            next;
        }

        if ($char eq "'" || $char eq '"') {
            $string = $char;
            next;
        }

        if (exists $BRACKET_PAIRS{$char}) {
            push @stack, $char;
            next;
        }

        if (exists $BRACKET_CLOSING{$char}) {
            return unless @stack;
            my $open = pop @stack;
            return unless $BRACKET_PAIRS{$open} eq $char;
            next;
        }

        next unless $char eq $delimiter;

        if (!@stack) {
            my $chunk = substr($text, $start, $i - $start);
            push @parts, $chunk;
            $start = $i + 1;
        }
    }

    push @parts, substr($text, $start) if $start <= length $text;

    return @parts;
}

# Preserve both existing parsing entry points and their list/empty semantics.
sub _split_top_level_semicolons {
    return _split_top_level_delimiter($_[0], ';');
}

sub _split_top_level_pipes {
    my ($text) = @_;

    return unless defined $text;

    my @stack;
    my $string;
    my $escape = 0;
    my @parts;
    my $start = 0;

    my $length = length $text;
    my $in_try = 0;
    for (my $i = 0; $i < $length; $i++) {
        my $char = substr($text, $i, 1);

        if (defined $string) {
            if ($escape) {
                $escape = 0;
                next;
            }

            if ($char eq '\\') {
                $escape = 1;
                next;
            }

            if ($char eq $string) {
                undef $string;
            }

            next;
        }

        if ($char eq "'" || $char eq '"') {
            $string = $char;
            next;
        }

        if (exists $BRACKET_PAIRS{$char}) {
            push @stack, $char;
            next;
        }

        if (!$in_try && !@stack && !defined $string) {
            if (substr($text, $i) =~ /^try\b/) {
                $in_try = 1;
                next;
            }
        }

        if ($in_try && !@stack && !defined $string) {
            if (substr($text, $i) =~ /^catch\b/) {
                $in_try = 0;
                next;
            }
        }

        if (exists $BRACKET_CLOSING{$char}) {
            return unless @stack;
            my $open = pop @stack;
            return unless $BRACKET_PAIRS{$open} eq $char;
            next;
        }

        next unless $char eq '|';
        # Update assignment is one operator, not a pipeline boundary.
        next if substr($text, $i, 2) eq '|=';
        next if $in_try;
        if (substr($text, $i, 2) eq '||') {
            $i++;
            next;
        }

        if (!@stack) {
            my $chunk = substr($text, $start, $i - $start);
            push @parts, $chunk;
            $start = $i + 1;
        }
    }

    push @parts, substr($text, $start) if $start <= $length;

    return @parts;
}

sub _split_top_level_commas {
    return _split_top_level_delimiter($_[0], ',');
}

sub _split_top_level_operator {
    my ($text, $operator, $rightmost_additive) = @_;

    return unless defined $text && defined $operator && length($operator);

    my @split;
    my @stack;
    my $string;
    my $escape = 0;

    for (my $i = 0; $i < length $text; $i++) {
        my $char = substr($text, $i, 1);

        if (defined $string) {
            if ($escape) {
                $escape = 0;
                next;
            }

            if ($char eq '\\') {
                $escape = 1;
                next;
            }

            if ($char eq $string) {
                undef $string;
            }

            next;
        }

        if ($char eq "'" || $char eq '"') {
            $string = $char;
            next;
        }

        if (exists $BRACKET_PAIRS{$char}) {
            push @stack, $char;
            next;
        }

        if (exists $BRACKET_CLOSING{$char}) {
            return if !@stack;
            my $open = pop @stack;
            return if $BRACKET_PAIRS{$open} ne $char;
            next;
        }

        # Only the stream arithmetic caller requests the rightmost
        # binary operator at the shared additive precedence level.
        if ($rightmost_additive) {
            next if @stack || ($char ne '+' && $char ne '-');
            my $prefix = substr($text, 0, $i);
            my $suffix = substr($text, $i + 1);
            next unless $prefix =~ /\S/ && $suffix =~ /\S/;
            next if $suffix =~ /\A=/;
            next if $prefix =~ /[+\-*\/%<>=!,|:]\s*\z/;
            next if $prefix =~ /(?:\A|\s)(?:try|catch|then|elif|else)\s+\z/;
            next if $prefix =~ /(?:\A|[\s+*\/%(-])\d+(?:\.\d+)?[eE]\z/
                && $suffix =~ /\A\d/;
            @split = ($prefix, $suffix, $char);
            next;
        }

        next if substr($text, $i, length($operator)) ne $operator;

        if (!@stack) {
            if ($operator eq '+' || $operator eq '-') {
                my $prev = $i > 0 ? substr($text, $i - 1, 1) : '';
                my $next = $i + 1 < length $text ? substr($text, $i + 1, 1) : '';
                if ($prev =~ /[eE]/ && $next =~ /[0-9]/) {
                    next;
                }
                if ($next eq '=') {
                    next;
                }
            }

            my $lhs = substr($text, 0, $i);
            my $rhs = substr($text, $i + length($operator));
            return ($lhs, $rhs);
        }
    }

    return @split if $rightmost_additive;
    return;
}

sub _split_top_level_comparison {
    my ($text, $allow_try) = @_;
    return unless defined $text && $text =~ /(?:==|!=|[<>])/;

    my (@stack, $quote, $escape, @comparison);
    my $top_level_control_flow = 0;

    for (my $i = 0; $i < length($text); $i++) {
        my $char = substr($text, $i, 1);
        if (defined $quote) {
            if ($escape) { $escape = 0; next; }
            if ($char eq '\\') { $escape = 1; next; }
            undef $quote if $char eq $quote;
            next;
        }
        if ($char eq q{"} || $char eq q{'}) { $quote = $char; next; }
        if (exists $BRACKET_PAIRS{$char}) { push @stack, $char; next; }
        if (exists $BRACKET_CLOSING{$char}) { pop @stack if @stack; next; }
        next if @stack;

        my $tail = substr($text, $i);
        my $previous = $i > 0 ? substr($text, $i - 1, 1) : '';
        # Control flow inside a slice bound is nested syntax, not a
        # top-level conditional. Keep the old guard for actual top-level
        # if/try expressions without rejecting valid computed bounds.
        if (!@comparison
            && ($i == 0 || $previous !~ /[\w.]/)
            && $tail =~ /^(?:if|then|elif|else|end|try|catch)\b/
            && (!$allow_try || $tail !~ /^(?:try|catch)\b/))
        {
            $top_level_control_flow = 1;
        }
        if (($i == 0 || $previous =~ /\s/)
            && $tail =~ /^(?:and|or)(?=\s|$)/)
        {
            # Compound boolean expressions are handled by the condition
            # evaluator, which applies jq's logical precedence.  Splitting
            # only their first comparison would make the rest an operand.
            return;
        }
        if (!@comparison && $tail =~ /^(==|!=|>=|<=|>|<)/) {
            my $operator = $1;
            @comparison = (substr($text, 0, $i), $operator, substr($text, $i + length($operator)));
        }
    }
    # Only complete operands can use the comparison evaluator. Exclude
    # actual top-level control flow, not keywords nested in slice bounds.
    return if @comparison && ($comparison[0] !~ /\S/ || $comparison[2] !~ /\S/
        || $top_level_control_flow);
    return @comparison;
}

sub _split_top_level_keyword {
    my ($text, $keyword) = @_;
    return ($text) unless defined $text && defined $keyword && length $keyword;

    my (@stack, $quote, $escape, @parts);
    my $start = 0;

    for (my $i = 0; $i < length($text); $i++) {
        my $char = substr($text, $i, 1);
        if (defined $quote) {
            if ($escape) { $escape = 0; next; }
            if ($char eq '\\') { $escape = 1; next; }
            undef $quote if $char eq $quote;
            next;
        }
        if ($char eq q{"} || $char eq q{'}) { $quote = $char; next; }
        if (exists $BRACKET_PAIRS{$char}) { push @stack, $char; next; }
        if (exists $BRACKET_CLOSING{$char}) { pop @stack if @stack; next; }
        next if @stack;

        my $before = $i > 0 ? substr($text, $i - 1, 1) : '';
        my $after_pos = $i + length($keyword);
        my $after = $after_pos < length($text) ? substr($text, $after_pos, 1) : '';
        next unless substr($text, $i, length($keyword)) eq $keyword;
        next unless ($i == 0 || $before =~ /\s/);
        next unless ($after_pos == length($text) || $after =~ /\s/);

        push @parts, substr($text, $start, $i - $start);
        $start = $after_pos;
        $i = $after_pos - 1;
    }

    push @parts, substr($text, $start);
    return @parts;
}

# Colon splitting is the same first top-level operator scan. Reuse its
# quote, bracket, and mismatch handling without changing the public helper.
sub _split_top_level_colon {
    return _split_top_level_operator($_[0], ':');
}

sub _interpret_object_key {
    my ($raw) = @_;

    return unless defined $raw;

    my $text = $raw;
    $text =~ s/^\s+|\s+$//g;
    return if $text eq '';

    my $decoded = eval { $FROMJSON_DECODER->decode($text) };
    if (!$@ && !ref $decoded) {
        return $decoded;
    }

    if ($text =~ /^'(.*)'$/s) {
        my $inner = $1;
        $inner =~ s/\\'/'/g;
        return $inner;
    }

    return $text;
}

sub _split_top_level_semicolon {
    my ($text) = @_;

    my @parts = _split_top_level_semicolons($text);
    return unless @parts == 2;

    return @parts;
}

sub _matches_keyword {
    my ($text, $pos, $keyword) = @_;

    return 0 unless defined $text;
    return 0 if $pos < 0;

    my $kw_len = length $keyword;
    return 0 if $pos + $kw_len > length $text;
    return 0 if substr($text, $pos, $kw_len) ne $keyword;

    my $before = $pos == 0 ? '' : substr($text, $pos - 1, 1);
    my $after  = ($pos + $kw_len) < length $text ? substr($text, $pos + $kw_len, 1) : '';

    return 0 if $before =~ /[A-Za-z0-9_]/;
    return 0 if $after  =~ /[A-Za-z0-9_]/;

    return 1;
}

sub _parse_if_expression {
    my ($expr) = @_;

    return undef unless defined $expr;

    my $copy = _strip_wrapping_parens($expr);
    $copy =~ s/^\s+|\s+$//g;
    return undef unless $copy =~ /^if\b/;

    my $len = length $copy;
    my $pos = 0;

    return undef unless _matches_keyword($copy, $pos, 'if');
    $pos += 2;

    my $depth      = 1;
    my $state      = 'condition';
    my $current    = '';
    my $condition;
    my @branches;
    my $else_expr;

    my $in_single = 0;
    my $in_double = 0;
    my $escape    = 0;

    while ($pos < $len) {
        my $char = substr($copy, $pos, 1);

        if ($escape) {
            $current .= $char;
            $escape = 0;
            $pos++;
            next;
        }

        if ($in_single) {
            if ($char eq '\\') {
                $escape = 1;
            }
            elsif ($char eq "'") {
                $in_single = 0;
            }
            $current .= $char;
            $pos++;
            next;
        }

        if ($in_double) {
            if ($char eq '\\') {
                $escape = 1;
            }
            elsif ($char eq '"') {
                $in_double = 0;
            }
            $current .= $char;
            $pos++;
            next;
        }

        if ($char eq "'") {
            $in_single = 1;
            $current  .= $char;
            $pos++;
            next;
        }

        if ($char eq '"') {
            $in_double = 1;
            $current  .= $char;
            $pos++;
            next;
        }

        if (_matches_keyword($copy, $pos, 'if')) {
            $depth++;
            $current .= 'if';
            $pos += 2;
            next;
        }

        if (_matches_keyword($copy, $pos, 'then') && $depth == 1 && $state eq 'condition') {
            $condition = $current;
            $condition =~ s/^\s+|\s+$//g;
            return undef unless defined $condition && length $condition;

            $current = '';
            $state   = 'then';
            $pos    += 4;
            next;
        }

        if (_matches_keyword($copy, $pos, 'elif') && $depth == 1 && $state eq 'then') {
            my $then_expr = $current;
            $then_expr =~ s/^\s+|\s+$//g;
            $then_expr = '.' if !length $then_expr;

            return undef unless defined $condition;
            push @branches, { condition => $condition, then => $then_expr };

            $condition = undef;
            $current   = '';
            $state     = 'condition';
            $pos      += 4;
            next;
        }

        if (_matches_keyword($copy, $pos, 'else') && $depth == 1 && $state eq 'then') {
            my $then_expr = $current;
            $then_expr =~ s/^\s+|\s+$//g;
            $then_expr = '.' if !length $then_expr;

            return undef unless defined $condition;
            push @branches, { condition => $condition, then => $then_expr };

            $condition = undef;
            $current   = '';
            $state     = 'else';
            $pos      += 4;
            next;
        }

        if (_matches_keyword($copy, $pos, 'end')) {
            if ($depth == 1) {
                if ($state eq 'then') {
                    my $then_expr = $current;
                    $then_expr =~ s/^\s+|\s+$//g;
                    $then_expr = '.' if !length $then_expr;

                    return undef unless defined $condition;
                    push @branches, { condition => $condition, then => $then_expr };
                }
                elsif ($state eq 'else') {
                    my $else = $current;
                    $else =~ s/^\s+|\s+$//g;
                    $else_expr = length $else ? $else : undef;
                }
                elsif ($state eq 'condition') {
                    return undef;
                }

                $depth = 0;
                $pos  += 3;
                $current = '';
                $state   = 'done';
                last;
            }
            else {
                $depth--;
                $current .= 'end';
                $pos     += 3;
                next;
            }
        }

        if (_matches_keyword($copy, $pos, 'then') && $depth > 1) {
            $current .= 'then';
            $pos     += 4;
            next;
        }

        if (_matches_keyword($copy, $pos, 'elif') && $depth > 1) {
            $current .= 'elif';
            $pos     += 4;
            next;
        }

        if (_matches_keyword($copy, $pos, 'else') && $depth > 1) {
            $current .= 'else';
            $pos     += 4;
            next;
        }

        $current .= $char;
        $pos++;
    }

    return undef unless @branches;

    if ($pos < $len) {
        my $remaining = substr($copy, $pos);
        $remaining =~ s/^\s+//;
        return undef if $remaining =~ /\S/;
    }

    return {
        branches => \@branches,
        else     => $else_expr,
    };
}

sub _parse_reduce_expression {
    my ($expr) = @_;

    return undef unless defined $expr;

    my $copy = _strip_wrapping_parens($expr);
    return undef unless $copy =~ /^reduce\s+(.+?)\s+as\s+\$(\w+)\s*\((.*)\)$/s;

    my ($generator, $var_name, $body) = ($1, $2, $3);
    my @parts = _split_top_level_semicolons($body);
    return undef unless @parts == 2;
    my ($init_expr, $update_expr) = @parts;

    $generator   =~ s/^\s+|\s+$//g;
    $init_expr   =~ s/^\s+|\s+$//g;
    $update_expr =~ s/^\s+|\s+$//g;

    return {
        generator   => $generator,
        var_name    => $var_name,
        init_expr   => $init_expr,
        update_expr => $update_expr,
    };
}

sub _parse_foreach_expression {
    my ($expr) = @_;

    return undef unless defined $expr;

    my $copy = _strip_wrapping_parens($expr);
    return undef unless $copy =~ /^foreach\s+(.+?)\s+as\s+\$(\w+)\s*\((.*)\)$/s;

    my ($generator, $var_name, $body) = ($1, $2, $3);
    my @parts = _split_top_level_semicolons($body);
    return undef unless @parts >= 2 && @parts <= 3;

    my ($init_expr, $update_expr, $extract_expr) = @parts;

    for ($generator, $init_expr, $update_expr) {
        next unless defined $_;
        s/^\s+|\s+$//g;
    }

    if (defined $extract_expr) {
        $extract_expr =~ s/^\s+|\s+$//g;
    }

    return {
        generator    => $generator,
        var_name     => $var_name,
        init_expr    => $init_expr,
        update_expr  => $update_expr,
        extract_expr => $extract_expr,
    };
}

sub _resolve_variable_reference {
    my ($self, $name) = @_;

    return (undef, 0) unless defined $self && ref($self) eq 'JQ::Lite';
    return (undef, 0) unless defined $name && length $name;

    my $vars = $self->{_vars} || {};
    return (undef, 0) unless exists $vars->{$name};

    return ($vars->{$name}, 1);
}

sub _evaluate_variable_reference {
    my ($self, $name, $suffix) = @_;

    my ($value, $exists) = _resolve_variable_reference($self, $name);
    return () unless $exists;

    return ($value) if !defined $suffix || $suffix !~ /\S/;

    my $expr = $suffix;
    $expr =~ s/^\s+//;
    # Variable bracket suffixes are paths, not compound JSON literals.
    $expr = ".$expr" if $expr =~ /\A\[/;

    my ($values, $ok) = _evaluate_value_expression($self, $value, $expr);
    return $ok ? @$values : ();
}

# Shared by the value evaluator and filter dispatchers: a complete root,
# named-field, or quoted-field slice with no nested bracket-bound selectors.
# Computed bounds are evaluated as streams by the value evaluator, rather
# than being mistaken for arithmetic or dropped by legacy dot splitting.
sub _is_complete_simple_bracket_slice {
    my ($expr) = @_;
    return 0 unless defined $expr;
    my ($body) = $expr =~
        /\A\.(?:[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*|"(?:\\.|[^"\\])*"|\["(?:\\.|[^"\\])*"\])?\[([^\[\]]*:[^\[\]]*)\]\??\z/;
    return 0 unless defined $body;
    my ($start, $end) = _split_top_level_colon($body);
    return defined $end ? 1 : 0;
}

# Recognize an extended terminal slice using the same literal path visitor
# as its evaluator. A preceding slice (or slice plus literal suffix) is
# itself a source; recursion always consumes a shorter expression.
# Leave ordinary simple slices to their established v2-compatible route.
sub _split_extended_bracket_slice {
    my ($expr) = @_;
    return unless defined $expr
        && !_is_complete_simple_bracket_slice($expr);
    # Find the final outer square bracket using the balanced scanner;
    # nested filters and quotes inside a key are not structural suffixes.
    return unless $expr =~ /\A\..*\]\??\z/s;
    my $optional = $expr =~ s/\?\z// ? '?' : undef;
    my $open;
    return unless _are_brackets_balanced($expr, \$open) && defined $open;
    my $source = substr($expr, 0, $open);
    my $body = substr($expr, $open + 1, length($expr) - $open - 2);
    $source =~ s/\s+$//;
    my ($start, $end) = _split_top_level_colon($body);
    return unless defined $end;

    # Let the path visitor handle iterators too. An empty iterator yields
    # no sources, while each missing field contributes one null.
    return ($source, $body, $optional)
        if $source eq '.' || _strict_v3_literal_path_steps($source);
    return ($source, $body, $optional)
        if _is_complete_simple_bracket_slice($source)
            || _is_complete_indexed_source_bracket_slice($source);
    my ($slice) = _split_simple_bracket_slice_chain($source);
    return ($source, $body, $optional) if defined $slice;
    return;
}

# Shared dispatch eligibility; retain the existing internal entry point.
sub _is_complete_indexed_source_bracket_slice {
    my ($expr) = @_;
    my ($source) = _split_extended_bracket_slice($expr);
    return defined $source ? 1 : 0;
}

# Split a supported slice from its field, index or iterator suffix. Another
# terminal slice is handled above, so its bounds still see the ORIGINAL
# input rather than the preceding slice's result.
sub _split_simple_bracket_slice_chain {
    my ($expr) = @_;
    return unless defined $expr;
    my $quoted_field = qr/"(?:\\.|[^"\\])*"/;
    my $bracket_step = qr/\[\s*(?:(?:$quoted_field|-?\d+)\s*)?\]\??/;
    my $suffix_step = qr/(?:\.[A-Za-z_]\w*\??|\.$quoted_field\??|(?:\.\s*)?$bracket_step)/;
    if ($expr =~ /\A(\..*?\]\??)((?:\s*$suffix_step)+)\z/s) {
        my ($slice, $suffix) = ($1, $2);
        # Normalize dotted bracket steps for the literal path visitor.
        # Work on whole tokens so quoted keys retain their spelling.
        $suffix = join '', map { s/^\.\s*(?=\[)//; $_ }
            $suffix =~ /($suffix_step)/g;
        return ($slice, $suffix)
            if _is_complete_simple_bracket_slice($slice)
                || _is_complete_indexed_source_bracket_slice($slice)
                || do { my ($prefix) = _split_simple_bracket_slice_chain($slice); defined $prefix };
    }

    # Existing computed field selectors and grouped JSON literals are
    # evaluated on the original input, not on the sliced array. Keep
    # arbitrary computed expressions outside this scoped correction.
    # As for extended slice bounds, a quoted bracket is key data.
    my $atom = qr/(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[^\[\]"'])/;
    if ($expr =~ /\A(\..*?\]\??)\s*(?:\.\s*)?(\[((?:$atom|\[(?:$atom)*\])*)\](\?)?)\z/s) {
        my ($slice, $suffix, $raw, $optional) = ($1, $2, $3, $4);
        $raw =~ s/^\s+|\s+$//g;
        my $selector = _strip_wrapping_parens($raw);
        my $literal;
        my $is_literal = $selector ne $raw && eval {
            $literal = _decode_json($selector);
            1;
        };
        if ($selector eq 'empty' || $is_literal
            || _parse_v3_computed_selector_fields($selector)) {
            return ($slice, $suffix, $selector, $optional)
                if _is_complete_simple_bracket_slice($slice)
                    || _is_complete_indexed_source_bracket_slice($slice)
                    || do { my ($prefix) = _split_simple_bracket_slice_chain($slice); defined $prefix };
        }
    }
    return;
}

# The audited v3 iterator parser returns undef for a bare named-field
# path because that syntax has no strict iterator/index feature to route.
# A slice's source or suffix still needs those field steps to preserve
# null and to raise errors on incompatible intermediate types.
sub _strict_v3_literal_path_steps {
    my ($path) = @_;
    my $steps = _parse_v3_literal_iterator_path($path, 1);
    return $steps if $steps;
    return undef unless defined($path)
        && $path =~ /\A\.([A-Za-z_]\w*(?:\s*\.[A-Za-z_]\w*)*)\z/;
    return [ map { ['field', $_] } split /\s*\./, $1 ];
}

# Logical chains with stream-valued operands need the existing stream-aware
# boolean evaluator. Ordinary v2 predicates retain their scalar path.
sub _is_grouped_stream_operand {
    my ($raw) = @_;
    $raw =~ s/^\s+|\s+$//g;
    my $copy = _strip_wrapping_parens($raw);
    return 0 if $copy eq $raw;
    return 1 if _is_scoped_try_stream_operand($copy);
    return 1 if _parse_if_expression($copy);
    # Grouped getpath is a supported filter; scalar predicate fallback
    # would compare its source text instead of the returned value.
    return 1 if $copy =~ /\Agetpath\(.*\)\z/;
    my @alternatives = _split_top_level_commas($copy);
    return 1 if @alternatives > 1 && !grep { !/\S/ } @alternatives;
    my ($lhs, $rhs) =
        _split_top_level_operator($copy, '//');
    return 1 if defined($lhs) && defined($rhs)
        && $lhs =~ /\S/ && $rhs =~ /\S/;
    my @stages = _split_top_level_pipes($copy);
    return 1 if @stages > 1 && !grep { !/\S/ } @stages;

    # Grouped arithmetic is a filter operand too, not a literal string.
    # Reuse the quote/bracket-aware splitters rather than interpreting
    # signs in numeric literals or operators inside quoted field names.
    for my $operator ('+', '-', '*', '/', '%') {
        my ($left, $right) =
            _split_top_level_operator($copy, $operator);
        return 1 if defined($left) && defined($right)
            && $left =~ /\S/ && $right =~ /\S/;
    }
    return 0;
}

sub _has_streaming_predicate {
    my ($expr, $logical_operand) = @_;
    return 0 unless defined $expr;
    my $copy = _strip_wrapping_parens($expr);
    $copy =~ s/^\s+|\s+$//g;

    for my $operator ('or', 'and') {
        my @parts = _split_top_level_keyword(
            $copy, $operator
        );
        if (@parts > 1) {
            for my $part (@parts) {
                return 1 if _has_streaming_predicate($part, 1);
            }
            return 0;
        }
    }

    my ($lhs, $op, $rhs) =
        _split_top_level_comparison($copy);
    if (!defined $op) {
        # A bare iterator is also a stream inside a logical chain. Keep
        # its empty, optional and multiple results distinct from false.
        return 0 unless $logical_operand;
        if ($copy !~ /\A\./) {
            my (undef, $iterator) = _nonpath_iterator_suffix($copy);
            return defined $iterator;
        }
        my $steps = _parse_v3_literal_iterator_path($copy);
        return $steps && grep { $_->[0] eq 'iterator' } @$steps;
    }
    for my $raw_operand ($lhs, $rhs) {
        my $operand = _strip_wrapping_parens($raw_operand);
        $operand =~ s/^\s+|\s+$//g;
        # Bound variables (including a bound null) must be evaluated
        # as filters instead of compared to their source spelling.
        return 1 if $operand eq 'empty' || $operand =~ /\A\$[A-Za-z_]\w*/;
        return 1 if _is_grouped_stream_operand($raw_operand);
        # Computed and iterator paths may emit zero or multiple values.
        # The legacy predicate collapses them or treats their text as a literal.
        my $steps = $operand =~ /\A\./
            ? _parse_v3_literal_iterator_path($operand) : undef;
        return 1 if $steps && grep {
            $_->[0] =~ /\A(?:computed_root|computed_context|iterator)\z/
        } @$steps;
        return 1 if _is_complete_simple_bracket_slice(
            $operand
        );
        return 1 if _is_complete_indexed_source_bracket_slice(
            $operand
        );
        my ($chain_slice) =
            _split_simple_bracket_slice_chain($operand);
        return 1 if defined $chain_slice;
    }
    return 0;
}

sub _is_streaming_logical_predicate {
    my ($expr) = @_;
    return 0 unless $expr =~ /\b(?:or|and)\b/;
    return (_split_top_level_keyword($expr, 'or') > 1
        || _split_top_level_keyword($expr, 'and') > 1)
        && _has_streaming_predicate($expr);
}

sub _evaluate_value_expression {
    my ($self, $context, $expr) = @_;

    return ([], 0) unless defined $expr;

    my $copy = _strip_wrapping_parens($expr);
    $copy =~ s/^\s+|\s+$//g;
    return ([], 0) if $copy eq '';

    # Only a *complete* select(...) call belongs to the filter dispatcher.
    # A larger expression such as select(true) + select(true) must continue
    # through value-expression arithmetic instead of turning into null.
    my ($select_body) = $copy =~ /^select\((.*)\)$/s;
    return ([], 0) if defined($select_body)
        && _are_brackets_balanced($select_body);

    # A slice followed by a field or numeric index retains the slice's
    # value stream before traversing the suffix. In particular, a missing
    # slice source is one null, not an empty constructor member. Empty
    # computed slice-bound streams still produce no chained values.
    my ($chain_slice, $chain_tail, $chain_selector, $chain_optional) =
        _split_simple_bracket_slice_chain($copy);
    if (defined($chain_slice)
        && defined($self) && $self->can('run_query'))
    {
        my ($slice, $tail) = ($chain_slice, $chain_tail);
        if (defined $chain_selector) {
            # Resolve the outer selector first. Empty selectors skip even
            # an invalid preceding slice, as in the existing path visitor.
            my @keys;
            if (_parse_v3_computed_selector_fields($chain_selector)) {
                my $no_output = 0;
                my $key = _resolve_v3_computed_key_selector(
                    $context, $chain_selector, \$no_output
                );
                push @keys, $key unless $no_output;
            }
            else {
                _emit_slice_bound_stream($self, $context, $chain_selector,
                    sub { push @keys, $_[0] });
            }
            return ([], 1) unless @keys;
            my ($slices, $ok) =
                _evaluate_value_expression($self, $context, $slice);
            if ($ok) {
                my @values;
                for my $key (@keys) {
                    for my $value (@$slices) {
                        push @values, _traverse_v3_field_iterator(
                            $value, $tail,
                            [['resolved_index', $key, $chain_optional]]
                        );
                    }
                }
                return (\@values, 1);
            }
        }
        $tail = ".$tail" if $tail =~ /\A\[/;
        my $steps = _strict_v3_literal_path_steps($tail);
        my ($slices, $slice_ok) =
            _evaluate_value_expression($self, $context, $slice);
        if ($slice_ok && $steps) {
            my @values;
            for my $slice_value (@$slices) {
                # Ordinary unquoted field projection on arrays is a
                # retained v2 feature, including inside constructors.
                # Keep quoted/optional paths and numeric indices strict.
                if (ref($slice_value) eq 'ARRAY'
                    && $tail =~ /\A\.([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)\z/) {
                    push @values, _traverse($slice_value, $1,
                        { missing_object_null => 1 });
                }
                else {
                    push @values,
                        _traverse_v3_field_iterator($slice_value, $tail, $steps);
                }
            }
            return (\@values, 1);
        }
    }

    # Extended terminal slices share one recognizer with dispatch.
    # Evaluate the outer bounds on the original input before traversing
    # the source, which can itself be a supported slice or literal chain.
    my ($extended_source, $extended_body, $extended_optional) =
        _split_extended_bracket_slice($copy);
    if (defined($extended_source)
        && defined($self) && $self->can('run_query'))
    {
        my ($source, $body, $optional) =
            ($extended_source, $extended_body, $extended_optional);
        {
            my ($start_expr, $end_expr) =
                _split_top_level_colon($body);
            if (defined $end_expr) {
                my $number = qr/-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/;
                my $literal = qr/\A\s*(?:$number|null)?\s*\z/;
                my @values;
                my @sources;
                my $sources_loaded = 0;
                my $emit_pair = sub {
                    my ($start, $end) = @_;
                    if (!$sources_loaded) {
                        my $steps = _strict_v3_literal_path_steps($source);
                        if ($source eq '.') {
                            @sources = ($context);
                        }
                        elsif ($steps) {
                            @sources = _traverse_v3_field_iterator(
                                $context, $source, $steps
                            );
                        }
                        else {
                            my ($values, $ok) = _evaluate_value_expression(
                                $self, $context, $source
                            );
                            @sources = @$values if $ok;
                        }
                        $sources_loaded = 1;
                    }
                    for my $item (@sources) {
                        my $type = JQ::Lite::Value::type_of($item);
                        unless ($type eq 'null'
                            || $type eq 'array' || $type eq 'string')
                        {
                            # Strict slices reject unsupported source
                            # values; '?' suppresses only the application.
                            next if $optional;
                            die JQ::Lite::Error::Evaluation->new(
                                message => 'Cannot slice ' . $type
                            );
                        }
                        my $value;
                        my $ok = eval {
                            if ($type ne 'null') {
                                # Match the established start/end error
                                # categories for indexed slice sources.
                                _validate_stream_slice_bounds($start, $end);
                            }
                            $value = _apply_value_bracket_slice(
                                $item, $start, $end
                            );
                            1;
                        };
                        if ($optional) {
                            push @values, $value if $ok;
                        }
                        else {
                            die $@ unless $ok;
                            push @values, $value;
                        }
                    }
                };
                my $emit_start = sub {
                    my ($start) = @_;
                    if ($end_expr =~ $literal) {
                        $emit_pair->($start, _parse_slice_argument($end_expr));
                    }
                    else {
                        _emit_slice_bound_stream(
                            $self, $context, $end_expr, sub {
                                $emit_pair->($start, $_[0]);
                            }
                        );
                    }
                };
                if ($start_expr =~ $literal) {
                    $emit_start->(_parse_slice_argument($start_expr));
                }
                else {
                    _emit_slice_bound_stream(
                        $self, $context, $start_expr, $emit_start
                    );
                }
                return (\@values, 1);
            }
        }
    }

    # Complete named/index paths preserve missing intermediate fields.
    # Keep iterators and legacy field-only array projection on their
    # existing routes. Only audited field/index steps enter this visitor.
    if ($copy =~ /\A\.[A-Za-z_]\w*(?:\s*\.[A-Za-z_]\w*)+\s*\[/) {
        my $steps = _parse_v3_literal_iterator_path($copy);
        if ($steps && !grep { $_->[0] ne 'field' && $_->[0] ne 'index' } @$steps) {
            my @values = _traverse_v3_field_iterator($context, $copy, $steps);
            return (\@values, 1);
        }
    }

    # Scoped optional/quoted paths and bracket-to-field chains keep null
    # results in constructors. Do not route standalone legacy iterators
    # such as .[] through this visitor: reduce's existing empty-accumulator
    # behavior relies on their v2 value-expression fallback.
    if ($copy =~ /^\./
        && (index($copy, '?') >= 0 || index($copy, '"') >= 0
            || $copy =~ /\]\s*\./ || $copy =~ /\[\s*\./)
        && defined($self) && $self->can('run_query')
        && _parse_v3_literal_iterator_path($copy))
    {
        my @values = $self->run_query(_encode_json($context), $copy);
        return (\@values, 1);
    }

    # Decode compound JSON literals before inspecting expression operators
    # or treating brackets as paths. Nonliteral constructors retain fallback.
    if ($copy =~ /\A[\[\{]/) {
        my $decoded = eval { _decode_query_literal($copy) };
        return ([ $decoded ], 1) unless $@;
    }

    # Both jq spellings of a quoted key share the same slice evaluator.
    # Resolve the selector lazily: an empty computed bound emits no values,
    # and must not visit (or fail to visit) the source. Evaluate each bound
    # pair as a filter stream on the original input before applying the
    # value-context slice helper. This preserves nulls, strings, and '?'.
    if (_is_complete_simple_bracket_slice($copy)
        && $copy =~
        /\A(\.(?:"(?:\\.|[^"\\])*"|\["(?:\\.|[^"\\])*"\]))(\[([^\[\]]*)\]\??)\z/s
        && defined($self) && $self->can('run_query'))
    {
        my ($selector, $tail, $body) = ($1, $2, $3);
        my ($raw_start, $raw_end) = _split_top_level_colon($body);
        my $optional = $tail =~ /\?\z/ ? 1 : 0;
        my $number = qr/-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/;
        my $literal = qr/\A\s*(?:$number|null)?\s*\z/;
        my @values;
        my @sources;
        my $sources_loaded = 0;

        my $emit_pair = sub {
            my ($start, $end) = @_;
            if (!$sources_loaded) {
                @sources = $self->run_query(
                    _encode_json($context), $selector
                );
                $sources_loaded = 1;
            }
            for my $source (@sources) {
                if ($optional) {
                    my $type = JQ::Lite::Value::type_of($source);
                    next unless $type eq 'null'
                        || $type eq 'array' || $type eq 'string';
                    my $value;
                    my $ok = eval {
                        # Like unquoted optional slices, reject boolean or
                        # other nonnumeric bounds for arrays/strings. JSON::PP
                        # booleans overload numeric conversion in legacy
                        # slicing, but jq's '?' skips that slice application.
                        # A null source remains one null even for invalid
                        # bound types, after evaluating the bound filters.
                        if ($type ne 'null') {
                            for my $bound ($start, $end) {
                                next unless defined $bound;
                                die 'slice(): bound must be numeric'
                                    unless JQ::Lite::Value::type_of($bound)
                                        eq 'number';
                            }
                        }
                        $value = _apply_value_bracket_slice(
                            $source, $start, $end
                        );
                        1;
                    };
                    push @values, $value if $ok;
                }
                else {
                    push @values, _apply_value_bracket_slice(
                        $source, $start, $end
                    );
                }
            }
        };

        my $emit_start = sub {
            my ($start) = @_;
            if ($raw_end =~ $literal) {
                $emit_pair->($start, _parse_slice_argument($raw_end));
            }
            else {
                _emit_slice_bound_stream(
                    $self, $context, $raw_end, sub {
                        $emit_pair->($start, $_[0]);
                    }
                );
            }
        };
        if ($raw_start =~ $literal) {
            $emit_start->(_parse_slice_argument($raw_start));
        }
        else {
            _emit_slice_bound_stream(
                $self, $context, $raw_start, $emit_start
            );
        }
        return (\@values, 1);
    }

    # Optional complete slices preserve null-valued constructor members,
    # but only suppress errors from applying a slice to an emitted bound
    # pair. Evaluating the bound filters themselves remains outside eval:
    # arithmetic failures still propagate, and a later invalid slice does
    # not erase successfully emitted earlier values.
    if ($copy =~ /\A(.+)\?\z/s
        && _is_complete_simple_bracket_slice($1))
    {
        my $bare_slice = $1;
        my ($source_path, $body) =
            $bare_slice =~
                /\A\.((?:[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)?)\[([^\[\]]*)\]\z/;
        my ($raw_start, $raw_end) = _split_top_level_colon($body);

        my @values;
        my @sources;
        my $sources_loaded = 0;
        my $source_failed = 0;
        my $emit_pair = sub {
            my ($start, $end) = @_;

            # Do not traverse the source when a bound emits no values.
            if (!$sources_loaded) {
                $sources_loaded = 1;
                my $ok = eval {
                    @sources = length($source_path)
                        ? _traverse($context, $source_path,
                            { missing_object_null => 1 })
                        : ($context);
                    1;
                };
                $source_failed = 1 unless $ok;
            }
            return if $source_failed;

            for my $source (@sources) {
                my $type = JQ::Lite::Value::type_of($source);
                # Legacy slicing silently passes invalid scalar sources
                # through; jq's '?' drops these slice applications.
                next unless $type eq 'null'
                    || $type eq 'array' || $type eq 'string';
                my $value;
                my $ok = eval {
                    # The legacy array slice numeric guards accept JSON
                    # booleans via Perl overloading. jq rejects them as
                    # nonnumeric bounds; '?' skips only this application.
                    # jq preserves a null source even for invalid slice
                    # index types. Still evaluate bound filters normally, but
                    # validate their types only for arrays and strings.
                    if ($type ne 'null') {
                        for my $bound ($start, $end) {
                            next unless defined $bound;
                            die 'slice(): bound must be numeric'
                                unless JQ::Lite::Value::type_of($bound)
                                    eq 'number';
                        }
                    }
                    $value = _apply_value_bracket_slice($source, $start, $end);
                    1;
                };
                push @values, $value if $ok;
            }
        };

        my $number = qr/-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/;
        my $literal = qr/\A\s*(?:$number|null)?\s*\z/;
        my $emit_start = sub {
            my ($start) = @_;
            if ($raw_end =~ $literal) {
                $emit_pair->($start, _parse_slice_argument($raw_end));
            }
            else {
                _emit_slice_bound_stream(
                    $self, $context, $raw_end, sub {
                        $emit_pair->($start, $_[0]);
                    }
                );
            }
        };
        if ($raw_start =~ $literal) {
            $emit_start->(_parse_slice_argument($raw_start));
        }
        else {
            _emit_slice_bound_stream(
                $self, $context, $raw_start, $emit_start
            );
        }
        return (\@values, 1);
    }

    # jq's fallback (//) binds more loosely than comparison. The generic
    # comparison dispatcher sees the first == too early and would evaluate
    # ".a == null // false" as ".a == (null // false)". For comparison-
    # bearing fallback expressions, use the existing ordered bound-stream
    # evaluator, which already applies // after comparison and honors
    # null/false-only fallback without treating an empty stream as null.
    my ($default_lhs, $default_rhs) =
        _split_top_level_operator($copy, '//');
    if (defined($default_lhs) && defined($default_rhs)
        && $default_lhs =~ /\S/ && $default_rhs =~ /\S/
        && defined($self) && $self->can('run_query'))
    {
        my (undef, $lhs_comparison) =
            _split_top_level_comparison($default_lhs);
        my (undef, $rhs_comparison) =
            _split_top_level_comparison($default_rhs);
        if (defined($lhs_comparison) || defined($rhs_comparison)) {
            my @values;
            _emit_slice_bound_stream($self, $context, $copy, sub {
                push @values, $_[0];
            });
            return (\@values, 1);
        }
    }

    # Comparisons and stream-valued logical predicates need full filter
    # dispatch, including in conditional branches and constructors. The
    # scalar fallback loses zero/many results or compares filter source text.
    my (undef, $comparison_operator) = _split_top_level_comparison($copy);
    if (defined($self) && $self->can('run_query')
        && (defined($comparison_operator) || _is_streaming_logical_predicate($copy)))
    {
        my @values = $self->run_query(_encode_json($context), $copy);
        return (\@values, 1);
    }

    # A complete simple bracket-slice is a path filter, even when a bound
    # contains '-' or '+' (scientific notation, negative literals, or a
    # parenthesized expression). Do not misclassify it as scalar arithmetic.
    my $simple_bracket_slice = _is_complete_simple_bracket_slice($copy);
    if (_looks_like_expression($copy) && !$simple_bracket_slice) {
        my %builtins = (
            floor => sub {
                my ($value) = @_;
                my $numeric = _coerce_number_strict($value, 'floor() argument');
                return _floor($numeric);
            },
            ceil => sub {
                my ($value) = @_;
                my $numeric = _coerce_number_strict($value, 'ceil() argument');
                return _ceil($numeric);
            },
            round => sub {
                my ($value) = @_;
                my $numeric = _coerce_number_strict($value, 'round() argument');
                return _round($numeric);
            },
            tonumber => sub {
                my ($value) = @_;
                return _tonumber($value);
            },
        );

        my ($ok, $value) = JQ::Lite::Expression::evaluate(
            expr          => $copy,
            context       => $context,
            resolve_filter => sub {
                my ($name, $input) = @_;
                require JQ::Lite::Builtin;
                my ($handled, $values) = JQ::Lite::Builtin->dispatch($self, $name, [$input]);
                die "Expected one value from $name" unless $handled && @$values == 1;
                return $values->[0];
            },
            resolve_path  => sub {
                my ($ctx, $path) = @_;
                return $ctx if !defined $path || $path eq '';
                my $numeric_path = $path =~ /\[\d+\]/ ? 1 : 0;
                my @values = _traverse(
                    $ctx, $path,
                    {
                        numeric_object_index_error => $numeric_path,
                        numeric_null_index => $numeric_path,
                    }
                );
                return @values ? $values[0] : undef;
            },
            coerce_number => \&_coerce_number_strict,
            builtins      => \%builtins,
        );

        if ($ok) {
            return ([ $value ], 1);
        }
    }

    my @pipeline_parts = _split_top_level_pipes($copy);
    if (@pipeline_parts > 1) {
        if (defined $self && $self->can('run_query')) {
            my $json = _encode_json($context);
            my @outputs = $self->run_query($json, $copy);
            return ([ @outputs ], 1);
        }
    }

    if ($copy =~ /^\$(\w+)(.*)$/s) {
        my ($var, $suffix) = ($1, $2 // '');
        my @values = _evaluate_variable_reference($self, $var, $suffix);
        return (\@values, 1);
    }

    if ($copy =~ /^\[(.*)$/s) {
        $copy = ".$copy";
    }

    if ($copy eq '.') {
        return ([ $context ], 1);
    }

    if ($copy =~ /^\.(.*)$/s) {
        my $path = $1;
        $path =~ s/^\s+|\s+$//g;

        my $is_bracket_slice = $path =~ /\[[^\]]*:[^\]]*\]/;
        # Accept all JSON number spellings: -1, 0.5, 0e0, 2E+0.
        # Only literals emit an unconditional value; empty-bound filters
        # may emit no values and must not get this null fallback.
        my $json_number = qr/-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/;
        my $literal_slice_tail =
            qr/\[\s*(?:$json_number|null)?\s*:\s*(?:$json_number|null)?\s*\]\z/;
        my ($slice_prefix) = $is_bracket_slice
            ? ($path =~ /\A([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)$literal_slice_tail/)
            : ();
        my $root_literal_slice = $is_bracket_slice
            && $path =~ /\A$literal_slice_tail/;

        # Evaluate computed bounds as filters on the original input rather
        # than classifying a legacy missing-field lookup as no output.
        # Parenthesized (null)/(0) emit one value; (empty) emits none.
        # Restrict this to complete simple root/named slices, leaving all
        # other path expressions on their existing dispatch.
        my ($computed_prefix, $body) =
            $path =~ /\A((?:[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)?)\[([^\[\]]*:[^\[\]]*)\]\z/;
        my ($bound_start, $bound_end) = defined($body)
            ? _split_top_level_colon($body) : ();
        my $literal_bound = qr/\A\s*(?:$json_number|null)?\s*\z/;
        if (defined($bound_end)
            && ($bound_start !~ $literal_bound || $bound_end !~ $literal_bound)
            && defined($self) && $self->can('run_query'))
        {
            # Emit-and-apply each bound pair immediately: jq reports the
            # first invalid slice before evaluating later bound alternatives.
            # Keep sources lazy so empty bound streams skip traversal too.
            my @values;
            my @sources;
            my $sources_loaded = 0;
            my $emit_pair = sub {
                my ($start, $end) = @_;
                if (!$sources_loaded) {
                    @sources = length($computed_prefix)
                        ? _traverse($context, $computed_prefix,
                            { missing_object_null => 1 })
                        : ($context);
                    $sources_loaded = 1;
                }
                # Bounds are filter results, not Perl numeric scalars.
                # JSON::PP booleans overload numeric conversion; jq
                # rejects them on arrays/strings even when a strict
                # index/field suffix follows this slice. Null sources
                # still yield null after both bound filters emit.
                for my $source (@sources) {
                    my $type = JQ::Lite::Value::type_of($source);
                    if ($type eq 'array' || $type eq 'string') {
                        # Keep the legacy slice() start/end error
                        # categories for existing v2 callers while
                        # rejecting JSON booleans and numeric-looking
                        # strings before their Perl overload can coerce.
                        _validate_stream_slice_bounds($start, $end);
                    }
                    push @values,
                        _apply_value_bracket_slice($source, $start, $end);
                }
            };
            my $emit_start = sub {
                my ($start) = @_;
                my $emit_end = sub {
                    $emit_pair->($start, $_[0]);
                };
                if ($bound_end =~ $literal_bound) {
                    $emit_end->(_parse_slice_argument($bound_end));
                }
                else {
                    _emit_slice_bound_stream(
                        $self, $context, $bound_end, $emit_end
                    );
                }
            };
            if ($bound_start =~ $literal_bound) {
                $emit_start->(_parse_slice_argument($bound_start));
            }
            else {
                _emit_slice_bound_stream(
                    $self, $context, $bound_start, $emit_start
                );
            }
            return (\@values, 1);
        }

        # Numeric literals may contain arithmetic-shaped +/- signs.
        if (($path !~ /\s/ || $is_bracket_slice)
            && ($path !~ /[+\-*\/]/ || defined($slice_prefix) || $root_literal_slice)) {
            return ([], 1) if $path eq '';
            my $numeric_path = $path =~ /\[\d+\]/ ? 1 : 0;
            # A missing named object field is one JSON null, not an empty
            # stream. Keep iterator/projection paths' existing empty behavior.
            my $named_path = $path =~ /\A[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*\z/ ? 1 : 0;


            return (($numeric_path || $named_path || defined($slice_prefix)
                     || $root_literal_slice)
                ? [undef] : [], 1) unless defined $context;

            # Legacy traversal splits on every '.', including decimal points
            # inside slice bounds. Fractional JSON numbers also need jq's
            # floor(start)/ceil(end) convention, not slice()'s int/int.
            # Keep this correction restricted to single literal-bound slices
            # so the legacy slice() API and other traversal stay unchanged.
            if ($root_literal_slice || defined($slice_prefix)) {
                my ($raw_start, $raw_end) =
                    $path =~ /\[([^\[\]]*):([^\[\]]*)\]\z/;
                my @args = _parse_bracket_slice_arguments($raw_start, $raw_end);
                my $has_decimal_dot =
                    $path =~ /\[[^\[\]]*\d\.\d+[^\[\]]*\]\z/;
                my $has_fraction = grep {
                    defined($_) && $_ != int($_)
                } @args;
                if ($has_decimal_dot || $has_fraction) {
                    my @sources = defined($slice_prefix)
                        ? _traverse($context, $slice_prefix,
                            { missing_object_null => 1 })
                        : ($context);
                    my @values = map {
                        _apply_value_bracket_slice($_, @args)
                    } @sources;
                    return (\@values, 1);
                }
            }

            my @values = _traverse(
                $context, $path,
                {
                    numeric_object_index_error => $numeric_path,
                    numeric_null_index => $numeric_path,
                    missing_object_null => $named_path,
                }
            );
            if (!@values && defined $slice_prefix) {
                my @targets = _traverse($context, $slice_prefix,
                    { missing_object_null => 1 });
                return ([undef], 1) if @targets == 1 && !defined $targets[0];
            }
            return (\@values, 1);
        }
    }

    my ($lhs_expr, $rhs_expr) = _split_top_level_operator($copy, '+');
    if (defined $lhs_expr && defined $rhs_expr) {
        $lhs_expr =~ s/^\s+|\s+$//g;
        $rhs_expr =~ s/^\s+|\s+$//g;

        if (length $lhs_expr && length $rhs_expr) {
            my ($lhs_values, $lhs_ok) = _evaluate_value_expression($self, $context, $lhs_expr);
            my $lhs;
            if ($lhs_ok) {
                $lhs = @$lhs_values ? $lhs_values->[0] : undef;
            }
            else {
                my @outputs = $self->run_query(_encode_json($context), $lhs_expr);
                $lhs = @outputs ? $outputs[0] : undef;
            }

            my ($rhs_values, $rhs_ok) = _evaluate_value_expression($self, $context, $rhs_expr);
            my $rhs;
            if ($rhs_ok) {
                $rhs = @$rhs_values ? $rhs_values->[0] : undef;
            }
            else {
                my @outputs = $self->run_query(_encode_json($context), $rhs_expr);
                $rhs = @outputs ? $outputs[0] : undef;
            }

            my $combined = _apply_addition($lhs, $rhs);
            return ([ $combined ], 1);
        }
    }

    my $decoded = eval { _decode_query_literal($copy) };
    if (!$@) {
        return ([ $decoded ], 1);
    }

    if ($copy =~ /^'(.*)'$/s) {
        my $text = $1;
        $text =~ s/\\'/'/g;
        return ([ $text ], 1);
    }

    if ($copy !~ /\bthen\b/i
        && $copy !~ /\belse\b/i
        && $copy !~ /\bend\b/i
        && $copy =~ /(?:==|!=|>=|<=|>|<|\band\b|\bor\b|\bcontains\b|\bhas\b|\bmatch\b)/)
    {
        my $bool = _evaluate_condition($context, $copy);
        my $json_bool = $bool ? JSON::PP::true : JSON::PP::false;
        return ([ $json_bool ], 1);
    }

    return ([], 0);
}

# Bracket-bound expressions are filters, not scalar values. Evaluate each
# emitted alternative and distribute addition rather than using the scalar
# expression helper's first-value/empty-as-null fallback. Keep this small
# stream evaluator scoped to bracket bounds; ordinary expression dispatch and
# the legacy slice() builtin retain their existing behavior.
sub _evaluate_slice_bound_stream {
    my ($self, $context, $expr) = @_;
    my @values;

    # The caller still receives a list, but the dedicated bound evaluator
    # emits each value immediately. This avoids evaluating a later upstream
    # input before an earlier value has traversed every downstream pipe.
    _emit_slice_bound_stream($self, $context, $expr, sub {
        push @values, $_[0];
    });
    return @values;
}

sub _emit_slice_bound_pipeline {
    my ($self, $context, $stages, $index, $emit) = @_;

    if ($index >= @$stages) {
        $emit->($context);
        return;
    }

    _emit_slice_bound_stream($self, $context, $stages->[$index], sub {
        _emit_slice_bound_pipeline(
            $self, $_[0], $stages, $index + 1, $emit
        );
    });
}

# An 'if' bound has to emit the chosen branch one value at a time.
# The ordinary run_query fallback collects the whole branch first, letting
# a later expression error preempt an earlier invalid slice index.
# This helper stays scoped to computed bracket bounds.
sub _emit_slice_bound_if {
    my ($self, $context, $if_expr, $index, $emit) = @_;

    my $branches = $if_expr->{branches};
    if ($index >= @$branches) {
        _emit_slice_bound_stream($self, $context, $if_expr->{else}, $emit)
            if defined $if_expr->{else};
        return;
    }

    my $branch = $branches->[$index];
    _emit_slice_bound_stream($self, $context, $branch->{condition}, sub {
        if (_is_truthy($_[0])) {
            _emit_slice_bound_stream(
                $self, $context, $branch->{then}, $emit
            );
        }
        else {
            _emit_slice_bound_if(
                $self, $context, $if_expr, $index + 1, $emit
            );
        }
    });
}

# Some fallback operands contain a full unparenthesized conditional followed
# by a comparison: "if ... then ... else ... end == null". A regular
# comparison scan sees operators inside the if body and rejects top-level
# control flow, while the complete-if parser correctly rejects the trailing
# comparison. Find the first complete conditional prefix, then compare its
# output stream rather than silently dropping the expression.
sub _split_conditional_comparison_for_bound {
    my ($copy) = @_;
    return unless defined $copy && $copy =~ /(?:==|!=|[<>])/;

    if ($copy =~ /\Aif\b/) {
        while ($copy =~ /\bend\b/g) {
            my $offset = pos($copy);
            my $left = substr($copy, 0, $offset);
            next unless _parse_if_expression($left);
            my $right_tail = substr($copy, $offset);
            if ($right_tail =~ /^\s*(==|!=|>=|<=|>|<)\s*(.+)\z/s) {
                my ($operator, $rhs) = ($1, $2);
                # Let outer commas, pipes, and boolean chains be dispatched
                # by their own precedence handlers instead of absorbing
                # them as part of the comparison's right operand.
                next if _split_top_level_commas($rhs) > 1
                    || _split_top_level_pipes($rhs) > 1
                    || _split_top_level_keyword($rhs, 'or') > 1
                    || _split_top_level_keyword($rhs, 'and') > 1;
                return ($left, $operator, $rhs);
            }
        }
    }

    my ($lhs, $operator, $rhs) = _split_top_level_comparison($copy);
    if (defined($operator)
        && $rhs =~ /^\s*if\b/
        && _parse_if_expression($rhs))
    {
        return ($lhs, $operator, $rhs);
    }
    return;
}

# A conditional comparison's right operand may itself be a complete if
# expression containing // operators. The generic operator splitter tracks
# brackets but not if/end nesting; never split a complete conditional body.
# If a full conditional is followed by an outer "// ...", split only there.
sub _split_conditional_rhs_fallback {
    my ($rhs) = @_;
    return unless defined $rhs;
    return if _parse_if_expression($rhs);

    if ($rhs =~ /^\s*if\b/) {
        while ($rhs =~ /\bend\b/g) {
            my $offset = pos($rhs);
            my $prefix = substr($rhs, 0, $offset);
            next unless _parse_if_expression($prefix);
            my $suffix = substr($rhs, $offset);
            if ($suffix =~ /^\s*\/\/\s*(\S.*)\z/s) {
                return ($prefix, $1);
            }
        }
        # An incomplete conditional or one followed by a different
        # operator is not safe for a bracket-only // splitter.
        return;
    }

    return _split_top_level_operator($rhs, '//');
}

# Keep suffix eligibility identical for standalone filters and comma branches.
# Dotted paths own their iterators; comparisons, logical chains and
# alternatives may have [] on their right operand rather than as a suffix.
sub _nonpath_iterator_suffix {
    my ($part) = @_;
    return if $part =~ /^\s*\./s;
    my (undef, $comparison_operator)
        = _split_top_level_comparison($part);
    return if defined $comparison_operator;
    return unless $part =~ /^(.*?)\s*\[\s*\](\?)?\s*$/s;
    my ($filter, $optional) = ($1, $2);
    for my $keyword (qw(or and)) {
        return if _split_top_level_keyword($part, $keyword) > 1;
    }
    # The []/? suffix belongs to the *right operand* of a top-level
    # fallback, not to the fallback's complete result. Reuse the existing
    # quote/bracket-aware operator scanner rather than checking only a
    # trailing // token in the extracted prefix.
    my ($fallback_left) =
        _split_top_level_operator($part, '//');
    return if defined $fallback_left;
    $filter =~ s/\s+$//;
    return if $filter !~ /\S/ || $filter =~ /\Atry\b/
        || $filter =~ m{(?:[=!<>]|//)\z};
    return ($filter, defined $optional ? '.[]?' : '.[]');
}

# Boolean operators bind outside comparisons and arithmetic.
# Keep their short-circuit behavior and emitted booleans in this scoped
# stream evaluator rather than routing compound predicates to the scalar
# addition fallback in the legacy query dispatcher.
sub _emit_slice_bound_boolean_chain {
    my ($self, $context, $parts, $index, $is_or, $emit) = @_;

    _emit_slice_bound_stream($self, $context, $parts->[$index], sub {
        # jq boolean streams treat only false and null as false.
        # Leave the legacy scalar truthiness helper unchanged.
        my $value = $_[0];
        my $truthy = defined($value)
            && !(JSON::PP::is_bool($value) && !$value);
        if ($index == $#$parts || ($is_or ? $truthy : !$truthy)) {
            $emit->($truthy ? JSON::PP::true : JSON::PP::false);
            return;
        }
        _emit_slice_bound_boolean_chain(
            $self, $context, $parts, $index + 1, $is_or, $emit
        );
    });
}

# Only extend grouped-try dispatch to operators handled by the existing
# stream visitor. Leave other arithmetic and ungrouped conditionals on
# their previous routes rather than introducing another expression parser.
sub _is_scoped_try_stream_operand {
    my ($copy) = @_;
    return 0 unless $copy =~ /\Atry\s+\S/;
    for my $operator ('-', '*', '/', '%') {
        next if index($copy, $operator) < 0;
        my ($lhs) = _split_top_level_operator($copy, $operator);
        return 0 if defined $lhs;
    }
    my @conditional = _split_top_level_keyword($copy, 'if');
    return @conditional == 1;
}

sub _emit_slice_bound_stream {
    my ($self, $context, $expr, $emit) = @_;
    my $copy = _strip_wrapping_parens($expr);
    $copy =~ s/^\s+|\s+$//g;

    my $literal = eval { _decode_query_literal($copy) };
    if (!$@) {
        $emit->($literal);
        return;
    }
    # A grouped optional bound is a filter, not just a JSON literal.
    # Suppress errors in the operand only; errors from the downstream
    # continuation (e.g. an invalid slice index) must still propagate.
    if ($copy =~ /\A(.+?)\s*\?\z/s) {
        my $raw_operand = $1;
        $raw_operand =~ s/\s+$//;
        my $operand = _strip_wrapping_parens($raw_operand);
        if ($operand ne $raw_operand) {
            my $in_emit = 0;
            local $@;
            my $ok = eval {
                _emit_slice_bound_stream($self, $context, $operand, sub {
                    $in_emit = 1;
                    $emit->($_[0]);
                    $in_emit = 0;
                });
                1;
            };
            die $@ if !$ok && $in_emit;
            return;
        }
        # Only atomic JSON literals/empty are handled here without
        # grouping; leave optional path steps and operator precedence
        # to their existing evaluators.
        return if $operand eq 'empty';
        my $optional_literal = eval { _decode_query_literal($operand) };
        if (!$@) {
            $emit->($optional_literal);
            return;
        }
    }
    return if $copy eq 'empty';

    # A complete conditional can contain comma-producing branch filters.
    # Dispatch its chosen branches incrementally before generic fallback.
    my $if_expr = _parse_if_expression($copy);
    if ($if_expr) {
        _emit_slice_bound_if($self, $context, $if_expr, 0, $emit);
        return;
    }

    # A complete conditional operand may contain a body-local // or
    # grouped comma/pipe expression. Handle "if ... end" before generic
    # operator splitters mistake those nested operators for a surrounding
    # fallback or comparison.
    my ($if_lhs, $if_operator, $if_rhs) =
        _split_conditional_comparison_for_bound($copy);
    if (defined $if_operator) {
        # After a complete leading conditional, a top-level // in the
        # comparison's right tail belongs OUTSIDE the comparison. Its
        # precedence is weaker than ==, unlike a parenthesized RHS
        # fallback. Do not split the // inside a conditional RHS.
        my ($compare_rhs, $outer_fallback);
        if (_parse_if_expression($if_lhs)) {
            ($compare_rhs, $outer_fallback) =
                _split_conditional_rhs_fallback($if_rhs);
        }
        my $rhs_expr = defined($outer_fallback) ? $compare_rhs : $if_rhs;
        my $have_comparison_value = 0;
        _emit_slice_bound_stream($self, $context, $rhs_expr, sub {
            my $right = $_[0];
            _emit_slice_bound_stream($self, $context, $if_lhs, sub {
                my $left = $_[0];
                my $value = _compare_values($left, $if_operator, $right)
                    ? JSON::PP::true : JSON::PP::false;
                # jq's // keeps truthy comparison results; a false/null
                # comparison must fall back rather than be emitted.
                if (defined($outer_fallback)) {
                    return unless _is_truthy($value);
                    $have_comparison_value = 1;
                }
                $emit->($value);
            });
        });
        if (defined($outer_fallback) && !$have_comparison_value) {
            _emit_slice_bound_stream(
                $self, $context, $outer_fallback, $emit
            );
        }
        return;
    }

    # A pipeline consumes the whole comma stream to its left. Depth-first
    # emission also preserves jq's error precedence across pipe stages.
    my @pipeline = _split_top_level_pipes($copy);
    if (@pipeline > 1) {
        my $first = shift @pipeline;
        _emit_slice_bound_stream($self, $context, $first, sub {
            _emit_slice_bound_pipeline(
                $self, $_[0], \@pipeline, 0, $emit
            );
        });
        return;
    }

    my @alternatives = _split_top_level_commas($copy);
    if (@alternatives > 1) {
        for my $alternative (@alternatives) {
            _emit_slice_bound_stream(
                $self, $context, $alternative, $emit
            );
        }
        return;
    }

    # jq '//' binds more loosely than boolean or/and. Evaluate its left
    # stream completely; keep every non-null/non-false value (including 0,
    # empty strings and empty containers), or evaluate the right once when
    # none was emitted. Emit immediately so slice errors win over later errors.
    my ($fallback_lhs, $fallback_rhs) =
        _split_top_level_operator($copy, '//');
    if (defined($fallback_lhs) && defined($fallback_rhs)
        && $fallback_lhs =~ /\S/ && $fallback_rhs =~ /\S/) {
        my $have_value = 0;
        _emit_slice_bound_stream($self, $context, $fallback_lhs, sub {
            my $value = $_[0];
            return unless defined($value)
                && !(JSON::PP::is_bool($value) && !$value);
            $have_value = 1;
            $emit->($value);
        });
        _emit_slice_bound_stream($self, $context, $fallback_rhs, $emit)
            unless $have_value;
        return;
    }

    # jq precedence is // < or < and < comparison < arithmetic.
    # Handle and/or as lazy boolean streams before distributing addition;
    # otherwise the legacy scalar fallback may add two boolean results.
    my @ors = _split_top_level_keyword($copy, 'or');
    if (@ors > 1) {
        _emit_slice_bound_boolean_chain(
            $self, $context, \@ors, 0, 1, $emit
        );
        return;
    }
    my @ands = _split_top_level_keyword($copy, 'and');
    if (@ands > 1) {
        _emit_slice_bound_boolean_chain(
            $self, $context, \@ands, 0, 0, $emit
        );
        return;
    }

    # Comparison consumes complete arithmetic operands. Do not split '+'
    # inside (1+1 == 2) and attempt 1 + (1 == 2).
    my $scoped_try = _is_scoped_try_stream_operand($copy);
    my ($compare_lhs, $comparison, $compare_rhs) =
        _split_top_level_comparison($copy, $scoped_try);
    if (defined $comparison) {
        # A leading try is a term here, not the owner of an outer
        # comparison. Reuse the visitor for both operands so the
        # actual try/catch is reached only after outer operators.
        if ($scoped_try) {
            _emit_slice_bound_stream($self, $context, $compare_rhs, sub {
                my $right = $_[0];
                _emit_slice_bound_stream($self, $context, $compare_lhs, sub {
                    $emit->(_compare_values($_[0], $comparison, $right)
                        ? JSON::PP::true : JSON::PP::false);
                });
            });
            return;
        }
        my ($values, $ok) = _evaluate_value_expression($self, $context, $copy);
        if ($ok) {
            $emit->($_) for @$values;
        }
        else {
            $emit->($_) for $self->run_query(_encode_json($context), $copy);
        }
        return;
    }

    # Preserve reached legacy infix predicates, including indexed and
    # quoted paths. Split only top-level operators, not text in quoted
    # selectors or bracket expressions. The existing scalar predicate
    # owns the legacy path, regex validation and error contract.
    my @infix = _split_top_level_operator($copy, '=~');
    if (!@infix) {
        for my $keyword (qw(match contains has)) {
            my @parts = _split_top_level_keyword($copy, $keyword);
            if (@parts == 2) {
                @infix = @parts;
                last;
            }
        }
    }
    if (@infix == 2 && $infix[0] =~ /\A\./
        && $infix[1] =~ /\A\s*"(?:\\.|[^"\\])*"i?\s*\z/s) {
        $emit->(_evaluate_condition($context, $copy)
            ? JSON::PP::true : JSON::PP::false);
        return;
    }

    my ($lhs, $rhs, $additive) =
        _split_top_level_operator($copy, '+', 1);
    if (defined $additive) {
        # Split at the last binary + or - to preserve left associativity
        # while visiting each operand stream in jq's right-major order.
        _emit_slice_bound_stream($self, $context, $rhs, sub {
            my $right = $_[0];
            _emit_slice_bound_stream($self, $context, $lhs, sub {
                if ($additive eq '+') {
                    $emit->(_apply_addition($_[0], $right));
                }
                else {
                    my $left_num = _coerce_number_strict($_[0], 'left operand');
                    my $right_num = _coerce_number_strict($right, 'right operand');
                    $emit->($left_num - $right_num);
                }
            });
        });
        return;
    }

    # Only now delegate the remaining try/catch term. Parenthesized
    # handler expressions remain opaque to the outer operator splitters.
    if ($scoped_try) {
        $emit->($_) for $self->run_query(_encode_json($context), $copy);
        return;
    }

    # Complete audited paths in streams use the existing strict visitor.
    # This preserves index/iterator errors and stage-local optionality
    # without changing the legacy value traversal of plain named fields.
    if ($copy =~ /\A\./) {
        my $steps = _parse_v3_literal_iterator_path($copy);
        if ($steps) {
            $emit->($_) for _traverse_v3_field_iterator($context, $copy, $steps);
            return;
        }
    }

    # A complete non-path iterator operand (such as [1,2][]) belongs
    # to this leaf. Use the parser's suffix rules before scalar fallback.
    if ($self && $self->can('run_query') && $copy =~ /\[\s*\]\??\z/) {
        my (undef, $iterator) = _nonpath_iterator_suffix($copy);
        if (defined $iterator) {
            $emit->($_) for $self->run_query(_encode_json($context), $copy);
            return;
        }
    }

    # Nonliteral array constructors are complete filters, not legacy
    # bracket lookups. Literal JSON arrays were decoded above; delegate
    # the remaining balanced constructors to the established filter path.
    # This also keeps an empty constructed array as one truthy value.
    if ($copy =~ /\A\[(.*)\]\z/s && _are_brackets_balanced($1)) {
        $emit->($_) for $self->run_query(_encode_json($context), $copy);
        return;
    }

    my ($values, $ok) = _evaluate_value_expression($self, $context, $copy);
    if ($ok) {
        $emit->($_) for @$values;
        return;
    }
    $emit->($_) for $self->run_query(_encode_json($context), $copy);
}

# Preserve the start/end error categories without coercing JSON values.
sub _validate_stream_slice_bounds {
    for my $index (0 .. $#_) {
        next unless defined $_[$index];
        next if JQ::Lite::Value::type_of($_[$index]) eq 'number';
        die JQ::Lite::Error::Evaluation->new(
            message => $index
                ? 'slice(): length must be numeric'
                : 'slice(): start must be numeric'
        );
    }
}

# Value-context bracket slices use jq's floor(start)/ceil(end) rounding
# for fractional array bounds. The legacy slice() builtin deliberately keeps
# its existing int/int contract; only this scoped helper uses jq rounding.
sub _apply_value_bracket_slice {
    my ($value, $raw_start, $raw_end) = @_;

    # Complete jq bracket slices accept strings as well as arrays. The
    # legacy slice(start,length) compatibility function does not slice
    # strings; keep it unchanged and handle only the scoped value path.
    if (JQ::Lite::Value::type_of($value) eq 'string') {
        for my $arg ($raw_start, $raw_end) {
            next unless defined $arg;
            die 'slice(): bound must be numeric'
                unless JQ::Lite::Value::type_of($arg) eq 'number';
        }
        my $length = length($value);
        my $start = defined($raw_start) ? 0 + $raw_start : 0;
        my $end = defined($raw_end) ? 0 + $raw_end : $length;
        $start += $length if $start < 0;
        $end += $length if $end < 0;

        # jq floors fractional starts and ceils fractional ends.
        my $from = int($start);
        $from-- if $start < $from;
        my $to = int($end);
        $to++ if $end > $to;
        $from = 0 if $from < 0;
        $to = 0 if $to < 0;
        $from = $length if $from > $length;
        $to = $length if $to > $length;

        return substr($value, $from, $to > $from ? $to - $from : 0);
    }

    my $fractional = (defined($raw_start) && looks_like_number($raw_start)
            && $raw_start != int($raw_start))
        || (defined($raw_end) && looks_like_number($raw_end)
            && $raw_end != int($raw_end));
    return _apply_bracket_slice($value, $raw_start, $raw_end)
        unless $fractional && ref $value eq 'ARRAY';

    # Fractional rounding must not bypass the existing v2-compatible
    # numeric/type guards. In particular, JSON strings such as "0.5"
    # are invalid slice indices even if looks_like_number accepts them.
    # _slice_numeric_bound validates and discards its truncated result;
    # rounding below still uses the original fractional values.
    _slice_numeric_bound($raw_start, 'start') if defined $raw_start;
    _slice_numeric_bound($raw_end, 'length') if defined $raw_end;

    my $size = scalar @$value;
    my $start = defined $raw_start ? $raw_start : 0;
    my $end = defined $raw_end ? $raw_end : $size;
    $start += $size if $start < 0;
    $end += $size if $end < 0;

    my $from = int($start);
    $from-- if $start < $from;
    my $to = int($end);
    $to++ if $end > $to;
    $from = 0 if $from < 0;
    $to = 0 if $to < 0;
    $from = $size if $from > $size;
    $to = $size if $to > $size;

    return $from < $to ? [ @$value[$from .. $to - 1] ] : [];
}

sub _apply_addition {
    return JQ::Lite::Expression::_apply_addition(@_);
}

sub _coerce_number_strict {
    my ($value, $label) = @_;

    $label ||= 'value';
    my $type = JQ::Lite::Value::type_of($value);
    die "$label must be a number, got $type" unless $type eq 'number';

    return 0 + $value;
}

sub _tonumber {
    my ($value) = @_;

    return undef unless defined $value;

    if (ref($value) eq 'JSON::PP::Boolean') {
        return $value ? 1 : 0;
    }

    if (ref $value) {
        die 'tonumber(): argument must be a string or number';
    }

    my $text = "$value";
    $text =~ s/^\s+|\s+$//g;

    die 'tonumber(): not a numeric string' unless length $text && looks_like_number($text);

    return 0 + $text;
}

sub _looks_like_expression {
    my ($expr) = @_;

    return 0 unless defined $expr;

    return 1 if $expr =~ /\b(?:floor|ceil|round|tonumber)\b/;
    return 0 if $expr =~ /^\s*[\{\[]/;
    return 0 if $expr =~ /^[A-Za-z_]\w*\s*\(/;
    return 1 if $expr =~ /[\-*\/%]/;
    return 1 if $expr =~ /\+/ && $expr !~ /\|/;
    return 1 if $expr =~ /(?:==|!=|>=|<=|>|<|\band\b|\bor\b)/i;

    return 0;
}

sub _looks_like_assignment {
    my ($expr) = @_;

    return 0 unless defined $expr;
    return 0 if $expr =~ /[()]/;
    return 0 if $expr =~ /(?:==|!=|>=|<=|=>|=<)/;
    my ($lhs) = _split_top_level_operator($expr, '=');
    return defined $lhs;
}

sub _parse_assignment_expression {
    my ($expr) = @_;

    $expr //= '';

    my ($lhs, $op, $rhs) = ($expr =~ /^(.*?)\s*(\|=|[+\-*\/]?=)\s*(.*)$/s);

    $lhs //= '';
    $rhs //= '';
    $op  //= '=';

    $lhs =~ s/^\s+|\s+$//g;
    $rhs =~ s/^\s+|\s+$//g;

    $lhs =~ s/^\.//;

    my $value_spec = _parse_assignment_value($rhs);

    return ($lhs, $value_spec, $op, $rhs);
}

sub _parse_assignment_value {
    my ($raw) = @_;

    $raw //= '';
    $raw =~ s/^\s+|\s+$//g;

    if ($raw =~ /^\.(.+)$/) {
        return { type => 'path', value => $1 };
    }

    my $decoded = eval { _decode_json($raw) };
    if (!$@) {
        return { type => 'literal', value => $decoded };
    }

    if ($raw =~ /^'(.*)'$/) {
        my $text = $1;
        $text =~ s/\\'/'/g;
        return { type => 'literal', value => $text };
    }

    return { type => 'expression', value => $raw };
}

1;
