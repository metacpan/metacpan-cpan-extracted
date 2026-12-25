package Test2::Tools::FastCheck::Arbitrary::StringMatching;

use v5.36;

# Ported from src/arbitrary/stringMatching.ts and
# src/arbitrary/_internals/helpers/{ClampRegexAst,SanitizeRegexAst,TokenizeRegex,UnicodePropertyArbitraryHelper}.ts
#
# The parser is not the original one: it reads the syntax of Perl.

use Exporter 'import';
use re ();
use Test2::Tools::FastCheck::Arbitrary::Constant qw(constant constant_from);
use Test2::Tools::FastCheck::Arbitrary::Frequency qw(oneof);
use Test2::Tools::FastCheck::Arbitrary::Integer qw(integer);
use Test2::Tools::FastCheck::Arbitrary::String qw(ranges_to_arbitrary string);
use Test2::Tools::FastCheck::Arbitrary::Tuple qw(tuple);
use Test2::Tools::FastCheck::Util qw(assert_unmappable fail is_string max min parse_options);

our @EXPORT_OK = qw(string_matching parse_regex);

# Same order as the original: it has an impact on the generated values
my @WORD_CHARS  = ('a' .. 'z', 'A' .. 'Z', (map { "$_" } 0 .. 9), '_');
my @DIGIT_CHARS = map { "$_" } 0 .. 9;    # strings, not numbers
my @SPACE_CHARS = (' ', "\t", "\r", "\n", "\x0b", "\f");

my %CHARS_OF = (
    '\w' => \@WORD_CHARS,
    '\d' => \@DIGIT_CHARS,
    '\s' => \@SPACE_CHARS,
    '\h' => [ ' ', "\t" ],
    '\v' => [ "\n", "\x0b", "\f", "\r" ],
    '\R' => [ "\n", "\r\n", "\r" ],
);

sub _unsupported ($what) { fail("fc->string_matching does not support $what yet") }

# ---------------------------------------------------------------------------
# Parser. Types of the nodes:
#   char         symbol
#   meta         value: "\\w", ".", ...   dot_all
#   repetition   from, to (undef: unlimited), expression
#   sequence     expressions
#   class        expressions, negative
#   range        from, to (code points)
#   group        expression
#   disjunction  left, right (undef: nothing)
#   assertion    kind: "^" or "$"         multiline
#   property     ranges
# ---------------------------------------------------------------------------

sub parse_regex ($regex) {
    my ($pattern, $flags) = re::regexp_pattern($regex);
    my $parser = { text => $pattern };

    pos($parser->{text}) = 0;
    my $node = _parse_disjunction($parser, _apply_flags({}, $flags));
    fail("fc->string_matching received an invalid regex: $regex")
        if pos($parser->{text}) != length $pattern;

    return ($node, _apply_flags({}, $flags));
}

sub _apply_flags ($flags, $spec) {
    my %flags = %$flags;
    %flags = () if $spec =~ s/\A\^//;

    my ($on, $off) = split /-/, $spec, 2;
    ++$flags{$_} for split //, $on       // '';
    delete $flags{$_} for split //, $off // '';
    _unsupported("the flag $_") for grep { $flags{$_} } qw(i l);

    return \%flags;
}

sub _parse_disjunction ($p, $flags) {
    my @branches = _parse_sequence($p, \$flags);
    push @branches, _parse_sequence($p, \$flags) while $p->{text} =~ /\G\|/gc;

    my $node = shift @branches;
    return $node // { type => 'sequence', expressions => [] } unless @branches;

    $node = { type => 'disjunction', left => $node, right => $_ } for @branches;
    return $node;
}

# Returns undef if there is nothing. Flags may change in the middle: "a(?s).b"
sub _parse_sequence ($p, $flags_ref) {
    my @nodes;

    while (1) {
        my $flags = $$flags_ref;

        if ($flags->{x}) {
            1 while $p->{text} =~ /\G(?:\s+|#[^\n]*(?:\n|\z))/gc;
        }

        next if $p->{text} =~ /\G\(\?#[^)]*\)/gc;
        last if $p->{text} =~ /\G(?=[|)]|\z)/gc;

        if ($p->{text} =~ /\G\(\?(\^?[a-z]*(?:-[a-z]+)?)\)/gc) {
            $$flags_ref = _apply_flags($flags, $1);
            next;
        }

        if (@nodes && (my ($from, $to) = _parse_quantifier($p))) {
            _unsupported('possessive quantifiers') if $p->{text} =~ /\G\+/gc;
            $p->{text} =~ /\G\?/gc;    # lazy or not, the matched strings are the same
            push @nodes,
                 { type => 'repetition', from => $from, to => $to, expression => pop @nodes };
            next;
        }

        push @nodes, _parse_atom($p, $flags);
    }

    return @nodes > 1 ? { type => 'sequence', expressions => \@nodes } : $nodes[0];
}

sub _parse_quantifier ($p) {
    return (0, undef) if $p->{text} =~ /\G\*/gc;
    return (1, undef) if $p->{text} =~ /\G\+/gc;
    return (0, 1) if $p->{text} =~ /\G\?/gc;
    return ($1 + 0, $1 + 0) if $p->{text} =~ /\G\{\s*([0-9]+)\s*\}/gc;
    return ($1 + 0, length $2 ? $2 + 0 : undef)
        if $p->{text} =~ /\G\{\s*([0-9]+)\s*,\s*([0-9]*)\s*\}/gc;
    return (0, $1 + 0) if $p->{text} =~ /\G\{\s*,\s*([0-9]+)\s*\}/gc;

    return;
}

sub _char ($symbol) { return { type => 'char', symbol => $symbol } }

sub _assertion ($kind, $multiline) {
    return { type => 'assertion', kind => $kind, multiline => !!$multiline };
}

sub _parse_atom ($p, $flags) {
    if ($p->{text} =~ /\G\(/gc) {
        _unsupported('verbs such as (*FAIL)') if $p->{text} =~ /\G\*/gc;
        my $inner_flags = $flags;

        if ($p->{text} =~ /\G\?/gc) {
            if ($p->{text} =~ /\G(?:P?<([A-Za-z_]\w*)>|'([A-Za-z_]\w*)')/gc) {
                # named group
            } elsif ($p->{text} =~ /\G\|/gc) {
                # branch reset
            } elsif ($p->{text} =~ /\G(\^?[a-z]*(?:-[a-z]+)?):/gc) {
                $inner_flags = _apply_flags($flags, $1);
            } elsif ($p->{text} =~ /\G<?[=!]/gc) {
                _unsupported('lookaheads and lookbehinds');
            } else {
                _unsupported(
                    'the group starting by "(?' . substr($p->{text}, pos $p->{text}, 1) . '"'
                );
            }
        }

        my $node = _parse_disjunction($p, $inner_flags);
        $p->{text} =~ /\G\)/gc or fail("fc->string_matching: missing closing ')'");

        return { type => 'group', expression => $node };
    }

    return _parse_class($p, $flags) if $p->{text} =~ /\G\[/gc;
    return { type => 'meta', value => '.', dot_all => !!$flags->{s} } if $p->{text} =~ /\G\./gc;
    return _assertion($1, $flags->{m}) if $p->{text} =~ /\G([\^\$])/gc;
    return _assertion('^', !!0) if $p->{text} =~ /\G\\A/gc;
    return _assertion('$', !!0) if $p->{text} =~ /\G\\[zZ]/gc;
    return _parse_escape($p, !!0) if $p->{text} =~ /\G\\/gc;

    $p->{text} =~ /\G(.)/gcs;
    return _char($1);
}

sub _parse_escape ($p, $in_class) {
    for ($p->{text}) {
        return { type => 'meta', value => "\\$1" } if /\G([wWdDsShHvV])/gc;
        return _char(_chr(hex $1)) if /\GN\{U\+([0-9A-Fa-f]+)\}/gc;
        return _char(_chr(hex($1 =~ s/[\s_]//gr))) if /\Gx\{([0-9A-Fa-f_\s]*)\}/gc;
        return _char(chr hex($1 || 0)) if /\Gx([0-9A-Fa-f]{0,2})/gc;
        return _char(_chr(oct($1 =~ s/[\s_]//gr))) if /\Go\{([0-7_\s]+)\}/gc;
        return _char(chr oct $1) if /\G(0[0-7]{0,2}|[1-7][0-7]{2})/gc;
        return _char(chr(ord(uc $1) ^ 64)) if /\Gc(.)/gcs;
        return _property($1 eq 'P', $2) if /\G([pP])\{([^}]*)\}/gc;
        return _property($1 eq 'P', $2) if /\G([pP])([A-Za-z])/gc;
        return _char({ n => "\n", r => "\r", t => "\t", f => "\f", e => "\e", a => "\a" }->{$1})
            if /\G([nrtfea])/gc;
        return _char("\b") if $in_class && /\Gb/gc;
        return { type => 'meta', value => "\\$1" } if !$in_class && /\G([NR])/gc;

        _unsupported('backreferences') if /\G(?:[1-9]|[gk])/gc;
        _unsupported("the escape sequence \\$1") if /\G([A-Za-z])/gc;
        return _char($1) if /\G(.)/gcs;
    }

    fail('fc->string_matching: unexpected end of the regex');
}

sub _chr ($code_point) {
    no warnings qw(surrogate nonchar non_unicode);
    return chr $code_point;
}

sub _parse_class ($p, $flags) {
    my $negative = $p->{text} =~ /\G\^/gc;
    my (@nodes, $previous_was_dash);

    for (my $first = !!1; ; $first = !!0) {
        if ($flags->{x} && $flags->{x} > 1) {
            $p->{text} =~ /\G[ \t]+/gc;
        }

        last if !$first && $p->{text} =~ /\G\]/gc;
        fail("fc->string_matching: missing closing ']'") if $p->{text} =~ /\G\z/gc;

        if ($p->{text} =~ /\G\[:(\^?)([a-z]+):\]/gc) {
            push @nodes, _posix_class($1, $2);
            $previous_was_dash = !!0;
            next;
        }

        if ($p->{text} =~ /\G-/gc) {
            push @nodes, _char('-');
            $previous_was_dash = !!1;
            next;
        }

        my $node =
            $p->{text} =~ /\G\\/gc ? _parse_escape($p, !!1)
            : $p->{text} =~ /\G(.)/gcs ? _char($1)
            : undef;

        if ($previous_was_dash
            && @nodes >= 2
            && $nodes[-2]{type} eq 'char'
            && $node->{type} eq 'char') {
            my ($from) = splice @nodes, -2;
            $node = { type => 'range', from => ord $from->{symbol}, to => ord $node->{symbol} };
        }

        push @nodes, $node;
        $previous_was_dash = !!0;
    }

    return { type => 'class', expressions => \@nodes, negative => !!$negative };
}

# Limited to ASCII
sub _posix_class ($negative, $name) {
    my $regex = eval {
        no warnings;
        qr/[[:$negative$name:]]/a;
    };

    fail("fc->string_matching: unknown POSIX class [:$name:]") unless $regex;

    return { type => 'property', ranges => _ranges(grep { chr($_) =~ $regex } 0 .. 127) };
}

sub _ranges (@code_points) {
    my @ranges;

    for my $code_point (@code_points) {
        if (@ranges && $ranges[-1][1] == $code_point - 1) {
            $ranges[-1][1] = $code_point;
        } else {
            push @ranges, [ $code_point, $code_point ];
        }
    }

    return \@ranges;
}

sub _property ($negative, $spec) {
    state %cache;
    $negative = !$negative if $spec =~ s/\A\s*\^//;

    my $ranges = $cache{ ($negative ? 'P' : 'p') . ":$spec" } //= do {
        require Unicode::UCD;
        my @inversions = Unicode::UCD::prop_invlist($spec);
        fail("fc->string_matching: invalid Unicode property '$spec'")
            unless @inversions || defined Unicode::UCD::prop_aliases($spec) || $spec =~ /[=:]/;

        if ($negative) {
            @inversions && $inversions[0] == 0 ? shift @inversions : unshift @inversions, 0;
        }

        push @inversions, 0x110000 if @inversions % 2;
        my @found;

        while (my ($from, $end) = splice @inversions, 0, 2) {
            # Without the surrogates
            for my $allowed ([ 0, 0xd7ff ], [ 0xe000, 0x10ffff ]) {
                my $range = [ max($from, $allowed->[0]), min($end - 1, $allowed->[1]) ];
                push @found, $range if $range->[0] <= $range->[1];
            }
        }

        \@found;
    };

    fail("fc->string_matching: no character matches the Unicode property '$spec'") unless @$ranges;

    return { type => 'property', ranges => $ranges };
}

# ---------------------------------------------------------------------------
# Regexes can match anywhere: "a" is the same as "^.*a.*$"
# ---------------------------------------------------------------------------

sub _add_missing_dot_star ($node, $flags, $is_first = !!1, $is_last = !!1) {
    return $node if !$is_first && !$is_last;

    my %has;
    my $revamped      = _traverse_for_dot_star($node, $flags, $is_first, $is_last, \%has);
    my $missing_start = $is_first && !$has{start};
    my $missing_end   = $is_last && !$has{end};
    return $revamped if !$missing_start && !$missing_end;

    my $dot_star = {
        type       => 'repetition',
        from       => 0,
        to         => undef,
        expression => { type => 'meta', value => '.', dot_all => !!$flags->{s} },
    };

    my @expressions = (
        $missing_start ? (_assertion('^', $flags->{m}), $dot_star) : (),
        $revamped,
        $missing_end ? ($dot_star, _assertion('$', $flags->{m})) : (),
    );

    return { type => 'group', expression => { type => 'sequence', expressions => \@expressions } };
}

sub _traverse_for_dot_star ($node, $flags, $is_first, $is_last, $has) {
    my $type = $node->{type};

    if ($type eq 'sequence') {
        @$has{ qw(start end) } = (1, 1);
        my $expressions = $node->{expressions};

        return {
            %$node,
            expressions => [
                map {
                    _add_missing_dot_star(
                        $expressions->[$_],
                        $flags,
                        $is_first && $_ == 0,
                        $is_last && $_ == $#$expressions
                    )
                } 0 .. $#$expressions
            ],
        };
    }

    if ($type eq 'disjunction') {
        @$has{ qw(start end) } = (1, 1);
        my ($left, $right) =
            map { defined $_ ? _add_missing_dot_star($_, $flags, $is_first, $is_last) : undef }
            @$node{ qw(left right) };

        return { %$node, left => $left, right => $right };
    }

    if ($type eq 'group') {
        return {
            %$node,
            expression =>
                _traverse_for_dot_star($node->{expression}, $flags, $is_first, $is_last, $has)
        };
    }

    $has->{ $node->{kind} eq '^' ? 'start' : 'end' } = 1 if $type eq 'assertion';
    return $node;
}

# ---------------------------------------------------------------------------
# Reduces the quantifiers according to the maximal length
# ---------------------------------------------------------------------------

# Returns the new node and the minimal length of the strings it matches
sub _clamp ($node, $max_length) {
    my $type = $node->{type};

    if ($type eq 'repetition') {
        my ($from, $to) = @$node{ qw(from to) };
        my $scaled_max_length = $from > 1 ? int($max_length / $from) : $max_length;
        my ($expression, $minimal) = _clamp($node->{expression}, $scaled_max_length);

        if ($from == 0 && defined $to && $to == 1) {
            $to = 0 if $max_length < $minimal;
        } elsif ($from == 0 && !defined $to) {
            $to = $max_length;
        } else {
            my $scaled = max($minimal, 1);
            $to = int($max_length / $scaled) if !defined $to || $to * $scaled > $max_length;
        }

        return ({ %$node, to => $to, expression => $expression }, $from * $minimal);
    }

    if ($type eq 'sequence') {
        my $total = 0;
        my @clamped;

        for my $expression (@{ $node->{expressions} }) {
            my $allowance = $max_length - $total;
            my ($clamped, $minimal) = _clamp($expression, $allowance);
            $total += $minimal;
            push @clamped, [ $clamped, $minimal, $allowance ];
        }

        my @expressions = map {
            my ($clamped, $minimal, $past_allowance) = @$_;
            my $allowance = $max_length - $total + $minimal;
            $allowance != $past_allowance ? (_clamp($clamped, $allowance))[0] : $clamped;
        } @clamped;

        return ({ %$node, expressions => \@expressions }, $total);
    }

    if ($type eq 'group') {
        my ($expression, $minimal) = _clamp($node->{expression}, $max_length);
        return ({ %$node, expression => $expression }, $minimal);
    }

    if ($type eq 'disjunction') {
        my ($left, $right) =
            map { [ defined $_ ? _clamp($_, $max_length) : (undef, 0) ] } @$node{ qw(left right) };

        if (!defined $node->{left} || !defined $node->{right}) {
            $_->[1] > $max_length and $_->[0] = undef for $left, $right;
            return ({ %$node, left => $left->[0], right => $right->[0] }, 0);
        }

        return @$right if $left->[1] > $max_length;
        return @$left if $right->[1] > $max_length;

        return ({ %$node, left => $left->[0], right => $right->[0] }, min($left->[1], $right->[1]));
    }

    return ($node, $type eq 'assertion' ? 0 : 1);
}

# ---------------------------------------------------------------------------
# From the nodes to an arbitrary
# ---------------------------------------------------------------------------

sub _default_char () { string(unit => 'grapheme-ascii', min_length => 1, max_length => 1) }

# Would loop forever if none of the printable characters were accepted
sub _filtered_default_char ($accept) {
    _unsupported('classes excluding all the printable ASCII characters')
        unless grep { $accept->($_) } map { chr } 0x20 .. 0x7e;
    return _default_char()->filter($accept);
}

sub _meta_to_arbitrary ($node) {
    my $value = $node->{value};
    return constant_from(@{ $CHARS_OF{$value} }) if $CHARS_OF{$value};
    return _filtered_default_char(sub ($c) { $c ne "\n" })
        if $value eq '\N' || $value eq '.' && !$node->{dot_all};

    return _default_char() if $value eq '.';

    my %forbidden = map { $_ => 1 } @{ $CHARS_OF{ lc $value } };
    return _filtered_default_char(sub ($c) { !$forbidden{$c} });
}

sub _to_arbitrary ($node, $constraints) {
    my $type = $node->{type};
    return constant($node->{symbol}) if $type eq 'char';
    return _meta_to_arbitrary($node) if $type eq 'meta';
    return ranges_to_arbitrary($node->{ranges}) if $type eq 'property';
    return _to_arbitrary($node->{expression}, $constraints) if $type eq 'group';

    if ($type eq 'repetition') {
        my ($from, $to) = @$node{ qw(from to) };
        my $unit = _to_arbitrary($node->{expression}, $constraints);

        return string(
            size       => $constraints->{size},
            unit       => $unit,
            min_length => $from,
            max_length => $to
        );
    }

    if ($type eq 'sequence') {
        my @children;
        my $pending = '';

        for my $child (@{ $node->{expressions} }) {
            if ($child->{type} eq 'char') {
                $pending .= $child->{symbol};
                next;
            }

            next if $child->{type} eq 'assertion' && !$child->{multiline};

            push @children, constant($pending) if length $pending;
            $pending = '';
            push @children, _to_arbitrary($child, $constraints);
        }

        push @children, constant($pending) if length $pending;
        return constant('') unless @children;
        return $children[0] if @children == 1;

        return tuple(@children)->map(sub ($vs) { join '', @$vs });
    }

    if ($type eq 'class') {
        my @children = map { _to_arbitrary($_, $constraints) } @{ $node->{expressions} };
        return oneof(@children) unless $node->{negative};
        return _filtered_default_char(sub ($c) {
            !grep { $_->can_shrink_without_context($c) } @children;
        });
    }

    if ($type eq 'range') {
        return integer(min => $node->{from}, max => $node->{to})->map(
            sub ($n) { _chr($n) },
            sub ($c) {
                assert_unmappable(is_string($c) && length $c == 1);
                ord $c;
            },
        );
    }

    if ($type eq 'disjunction') {
        my @queue = @$node{ qw(left right) };
        my @branches;

        while (@queue) {
            my $branch = shift @queue;

            if (!defined $branch) {
                push @branches, constant('');
            } elsif ($branch->{type} eq 'disjunction') {
                push @queue, @$branch{ qw(left right) };
            } else {
                push @branches, _to_arbitrary($branch, $constraints);
            }
        }

        return oneof(@branches);
    }

    # Assertion. Only "\n" separates lines in Perl
    return constant('') unless $node->{multiline};

    return oneof(
        constant(''),
        string(unit => _default_char())->map(
            $node->{kind} eq '^' ? sub ($s) { "$s\n" } : sub ($s) { "\n$s" },
            sub ($value) {
                assert_unmappable(is_string($value)
                    && $value =~ ($node->{kind} eq '^' ? qr/\A(.*)\n\z/s : qr/\A\n(.*)\z/s));
                return $1;
            },
        )
    );
}

sub string_matching ($regex, @args) {
    fail('fc->string_matching expects a regex built by qr//') unless re::is_regexp($regex);

    my $c = parse_options('fc->string_matching', [ qw(max_length size) ], \@args);
    my ($node, $flags) = parse_regex($regex);

    $node = _add_missing_dot_star($node, $flags);
    my $max_length = $c->{max_length};
    ($node) = _clamp($node, $max_length) if defined $max_length;

    my $arb = _to_arbitrary($node, $c);

    return defined $max_length
        ? $arb->filter(sub ($s) { length $s <= $max_length })
        : $arb;
}

1;
