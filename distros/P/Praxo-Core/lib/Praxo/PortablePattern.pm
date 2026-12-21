package Praxo::PortablePattern;

use strict;
use warnings;

our $MAX_REPEAT = 1000;
our $MAX_DEPTH = 32;
our $MAX_OVERLAP = 3;
our $CLASS_PUNCTUATION = '[]\\^-';
our $OUTSIDE_PUNCTUATION = '.[]{}()*+?^$|\\';
our $WORD_CHARS = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_';
our $SPACE_CHARS = " \t\n\f\r";

use Praxo::PortablePatternState qw(_cs_empty _cs_copy _cs_single _cs_predicate _cs_dot _cs_union _cs_overlaps _cs_add_range _cs_negate _atom_new _atom_copy_nullable _group_new _note_branch_first _end_branch _add_unquantified _add_variable _finish_group);

sub _make_node {
    my ($p, $kind) = @_;
    $p->{next_id}++;
    return { id => $p->{next_id}, kind => $kind };
}

sub _make_sequence {
    my ($p, $nodes) = @_;
    my @list = @$nodes;
    return _make_node($p, { type => 'Empty' }) if !@list;
    return $list[0] if @list == 1;
    return _make_node($p, { type => 'Concat', children => \@list });
}

sub _flush_atom {
    my ($p) = @_;
    return unless defined $p->{last};
    my ($node, $info) = @{ $p->{last} };
    my $top = $p->{stack}[-1];
    _add_unquantified($top->{gs}, $info);
    push @{ $top->{current} }, $node;
    $p->{last} = undef;
}

sub _single_escape {
    my ($code, $next) = @_;
    return {
        next => $next, charset => _cs_single($code),
        matcher => { negated => 0, dot => 0, ranges => [ [ $code, $code ] ] },
        single => $code, boundary => 0,
    };
}

sub _is_ascii_digit { my ($cp) = @_; return $cp >= 48 && $cp <= 57 }

sub _is_escape_alnum {
    my ($cp) = @_;
    return 0 unless defined $cp;
    if ($cp < 128) {
        return (_is_ascii_digit($cp) || ($cp >= 65 && $cp <= 90) || ($cp >= 97 && $cp <= 122)) ? 1 : 0;
    }
    return (($cp >= 0x00c0 && $cp <= 0x02ff) || ($cp >= 0x0370 && $cp <= 0x1fff) ||
        ($cp >= 0x2c00 && $cp <= 0x2fff) || ($cp >= 0x3040 && $cp <= 0x30ff) ||
        ($cp >= 0x3400 && $cp <= 0x9fff) || ($cp >= 0xac00 && $cp <= 0xd7af) ||
        ($cp >= 0xf900 && $cp <= 0xfaff) || ($cp >= 0x20000 && $cp <= 0x2fa1f)) ? 1 : 0;
}

sub _hex_value {
    my ($cp) = @_;
    return $cp - 48 if $cp >= 48 && $cp <= 57;
    return $cp - 87 if $cp >= 97 && $cp <= 102;
    return $cp - 55 if $cp >= 65 && $cp <= 70;
    return -1;
}

sub _translate_escape {
    my ($p, $start, $in_class) = @_;
    my $chars = $p->{chars};
    die "invalid pattern: trailing backslash\n" if $start + 1 >= @$chars;
    my $next = $chars->[$start + 1];
    return { next => $start + 2, charset => _cs_predicate('0123456789', 0),
        matcher => { negated => 0, dot => 0, ranges => [ [ 48, 57 ] ] }, single => undef, boundary => 0 }
        if $next == 100;
    die "invalid pattern: unsupported negated shorthand inside class\n" if $next == 68 && $in_class;
    return { next => $start + 2, charset => _cs_predicate('0123456789', 1),
        matcher => { negated => 1, dot => 0, ranges => [ [ 48, 57 ] ] }, single => undef, boundary => 0 }
        if $next == 68;
    return { next => $start + 2, charset => _cs_predicate($WORD_CHARS, 0),
        matcher => { negated => 0, dot => 0, ranges => [ [ 48, 57 ], [ 65, 90 ], [ 95, 95 ], [ 97, 122 ] ] },
        single => undef, boundary => 0 } if $next == 119;
    die "invalid pattern: unsupported negated shorthand inside class\n" if $next == 87 && $in_class;
    return { next => $start + 2, charset => _cs_predicate($WORD_CHARS, 1),
        matcher => { negated => 1, dot => 0, ranges => [ [ 48, 57 ], [ 65, 90 ], [ 95, 95 ], [ 97, 122 ] ] },
        single => undef, boundary => 0 } if $next == 87;
    return { next => $start + 2, charset => _cs_predicate($SPACE_CHARS, 0),
        matcher => { negated => 0, dot => 0, ranges => [ [ 32, 32 ], [ 9, 9 ], [ 10, 10 ], [ 12, 12 ], [ 13, 13 ] ] },
        single => undef, boundary => 0 } if $next == 115;
    die "invalid pattern: unsupported negated shorthand inside class\n" if $next == 83 && $in_class;
    return { next => $start + 2, charset => _cs_predicate($SPACE_CHARS, 1),
        matcher => { negated => 1, dot => 0, ranges => [ [ 32, 32 ], [ 9, 9 ], [ 10, 10 ], [ 12, 12 ], [ 13, 13 ] ] },
        single => undef, boundary => 0 } if $next == 83;
    if ($next == 98 || $next == 66) {
        die "invalid pattern: word boundary inside class unsupported\n" if $in_class;
        return { next => $start + 2, charset => _cs_empty(),
            matcher => { negated => 0, dot => 0, ranges => [] }, single => undef, boundary => 1 };
    }
    return _single_escape(10, $start + 2) if $next == 110;
    return _single_escape(13, $start + 2) if $next == 114;
    return _single_escape(9, $start + 2) if $next == 116;
    return _single_escape(12, $start + 2) if $next == 102;
    if ($next == 120) {
        die "invalid pattern: invalid hex escape\n" if $start + 4 > @$chars;
        my $high = _hex_value($chars->[$start + 2]);
        my $low = _hex_value($chars->[$start + 3]);
        die "invalid pattern: invalid hex escape\n" if $high < 0 || $low < 0;
        return _single_escape(($high << 4) | $low, $start + 4);
    }
    die "invalid pattern: unsupported regex escape\n" if _is_escape_alnum($next) || $next == 95;
    return _single_escape($next, $start + 2);
}

sub _translate_class {
    my ($p, $start) = @_;
    my $chars = $p->{chars};
    my $cursor = $start + 1;
    my $negated = $cursor < @$chars && $chars->[$cursor] == 94 ? 1 : 0;
    $cursor++ if $negated;
    my $content = 0;
    my $accumulated = _cs_empty();
    my $ranges = [];
    my $previous;
    while ($cursor < @$chars) {
        my $ch = $chars->[$cursor];
        if ($ch == 93) {
            die "invalid pattern: empty character class\n" unless $content;
            $accumulated = _cs_negate($accumulated) if $negated;
            return {
                next => $cursor + 1, charset => $accumulated,
                matcher => { negated => $negated, dot => 0, ranges => $ranges },
                single => undef, boundary => 0,
            };
        }
        if ($ch == 45 && defined $previous && $cursor + 1 < @$chars && $chars->[$cursor + 1] != 93) {
            my $next_ch = $chars->[$cursor + 1];
            my ($high, $new_cursor);
            if ($next_ch == 92) {
                my $escaped = _translate_escape($p, $cursor + 1, 1);
                die "invalid pattern: unsupported character class range\n" unless defined $escaped->{single};
                $high = $escaped->{single};
                $new_cursor = $escaped->{next};
            } else {
                $high = $next_ch;
                $new_cursor = $cursor + 2;
            }
            die "invalid pattern: unsupported character class range\n" unless defined $previous->{single};
            my $low = $previous->{single};
            die "invalid pattern: invalid character class range\n" if $high < $low;
            $accumulated = _cs_add_range($accumulated, $low, $high);
            push @$ranges, [ $low, $high ];
            $previous = undef;
            $content = 1;
            $cursor = $new_cursor;
            next;
        }
        my $atom;
        if ($ch == 92) {
            $atom = _translate_escape($p, $cursor, 1);
            $cursor = $atom->{next};
        } elsif ($ch == 91) {
            $cursor++;
            $atom = { next => $cursor, charset => _cs_single(91),
                matcher => { negated => 0, dot => 0, ranges => [ [ 91, 91 ] ] }, single => 91, boundary => 0 };
        } else {
            $cursor++;
            $atom = { next => $cursor, charset => _cs_single($ch),
                matcher => { negated => 0, dot => 0, ranges => [ [ $ch, $ch ] ] }, single => $ch, boundary => 0 };
        }
        $accumulated = _cs_union($accumulated, $atom->{charset});
        push @$ranges, @{ $atom->{matcher}{ranges} };
        $previous = $atom;
        $content = 1;
    }
    die "invalid pattern: unterminated character class\n";
}

sub _parse_repeat {
    my ($chars, $start, $finish) = @_;
    my $value = 0;
    for my $cursor ($start .. $finish - 1) {
        $value = $value * 10 + ($chars->[$cursor] - 48);
        $value = $MAX_REPEAT + 1 if $value > $MAX_REPEAT;
    }
    return $value;
}

sub _parse_quantifier {
    my ($p, $start) = @_;
    my $chars = $p->{chars};
    my $cursor = $start + 1;
    my $start_min = $cursor;
    $cursor++ while $cursor < @$chars && _is_ascii_digit($chars->[$cursor]);
    die "invalid pattern: invalid '{' quantifier\n" if $cursor == $start_min;
    my $minimum = _parse_repeat($chars, $start_min, $cursor);
    my $maximum = $minimum;
    if ($cursor < @$chars && $chars->[$cursor] == 44) {
        $cursor++;
        my $start_max = $cursor;
        $cursor++ while $cursor < @$chars && _is_ascii_digit($chars->[$cursor]);
        $maximum = $cursor > $start_max ? _parse_repeat($chars, $start_max, $cursor) : undef;
    }
    die "invalid pattern: unterminated '{' quantifier\n"
        if $cursor >= @$chars || $chars->[$cursor] != 125;
    die "invalid pattern: repeat count exceeds 1000\n"
        if $minimum > $MAX_REPEAT || (defined $maximum && $maximum > $MAX_REPEAT);
    die "invalid pattern: invalid repeat range\n" if defined $maximum && $maximum < $minimum;
    return ($cursor + 1, $minimum, $maximum);
}

sub _consume_lazy {
    my ($p, $index) = @_;
    my $chars = $p->{chars};
    return $index + 1 if $index < @$chars && $chars->[$index] == 63;
    die "invalid pattern: possessive quantifiers are unsupported\n"
        if $index < @$chars && $chars->[$index] == 43;
    return $index;
}

sub _parse_pattern {
    my ($pattern) = @_;
    my @chars = map { ord($_) } split //, $pattern;
    my $p = {
        chars => \@chars, len => scalar(@chars), index => 0,
        stack => [ { gs => _group_new(), current => [], branches => [] } ],
        last => undef, next_id => 0,
    };
    while ($p->{index} < $p->{len}) {
        my $cp = $chars[$p->{index}];
        if ($cp == 92) {
            _flush_atom($p);
            my $escaped = _translate_escape($p, $p->{index}, 0);
            $p->{index} = $escaped->{next};
            my $kind = $escaped->{boundary}
                ? { type => 'Boundary', negate => 0 }
                : { type => 'Char', matcher => $escaped->{matcher} };
            my $info = _atom_new($escaped->{charset});
            $info->{nullable} = 1 if $escaped->{boundary};
            $p->{last} = [ _make_node($p, $kind), $info ];
        } elsif ($cp == 91) {
            _flush_atom($p);
            my $translated = _translate_class($p, $p->{index});
            $p->{index} = $translated->{next};
            my $node = _make_node($p, { type => 'Char', matcher => $translated->{matcher} });
            $p->{last} = [ $node, _atom_new($translated->{charset}) ];
        } elsif ($cp == 40) {
            _flush_atom($p);
            die "invalid pattern: group nesting exceeds 32\n" if @{ $p->{stack} } >= $MAX_DEPTH;
            if ($p->{index} + 2 < $p->{len} && $chars[$p->{index} + 1] == 63 && $chars[$p->{index} + 2] == 58) {
                $p->{index} += 3;
            } elsif ($p->{index} + 1 < $p->{len} && $chars[$p->{index} + 1] == 63) {
                die "invalid pattern: unsupported regex syntax\n";
            } else {
                $p->{index}++;
            }
            push @{ $p->{stack} }, { gs => _group_new(), current => [], branches => [] };
        } elsif ($cp == 41) {
            die "invalid pattern: unbalanced ')'\n" if @{ $p->{stack} } == 1;
            _flush_atom($p);
            my $frame = pop @{ $p->{stack} };
            my $current_node = _make_sequence($p, $frame->{current});
            my @branches = (@{ $frame->{branches} }, $current_node);
            my $node = @branches == 1 ? $branches[0]
                : _make_node($p, { type => 'Alternation', children => \@branches });
            my $info = _finish_group($frame->{gs});
            $p->{index}++;
            $p->{last} = [ $node, $info ];
        } elsif ($cp == 124) {
            _flush_atom($p);
            my $top = $p->{stack}[-1];
            _end_branch($top->{gs});
            $top->{gs}{has_alternation} = 1;
            $top->{gs}{ambiguous} = 1 if $top->{gs}{nullable};
            $top->{gs}{branch_first} = _cs_empty();
            $top->{gs}{nullable} = 1;
            $top->{gs}{active} = _cs_empty();
            $top->{gs}{overlap_count} = 0;
            push @{ $top->{branches} }, _make_sequence($p, $top->{current});
            $top->{current} = [];
            $p->{index}++;
        } elsif ($cp == 42 || $cp == 43 || $cp == 63) {
            die "invalid pattern: quantifier has no target\n" unless defined $p->{last};
            my ($node, $info) = @{ $p->{last} };
            my ($minimum, $maximum) = $cp == 42 ? (0, undef) : $cp == 43 ? (1, undef) : (0, 1);
            $p->{index}++;
            $p->{index} = _consume_lazy($p, $p->{index});
            $p->{last} = undef;
            my $repeated = _make_node($p, { type => 'Repeat', node => $node, min => $minimum, max => $maximum });
            my $top = $p->{stack}[-1];
            if ($cp == 63) {
                _add_unquantified($top->{gs}, _atom_copy_nullable($info, 1));
            } else {
                _add_variable($top->{gs}, $info);
            }
            push @{ $top->{current} }, $repeated;
        } elsif ($cp == 123) {
            die "invalid pattern: quantifier has no target\n" unless defined $p->{last};
            my ($node, $info) = @{ $p->{last} };
            my ($next, $minimum, $maximum) = _parse_quantifier($p, $p->{index});
            $p->{index} = _consume_lazy($p, $next);
            $p->{last} = undef;
            my $repeated = _make_node($p, { type => 'Repeat', node => $node, min => $minimum, max => $maximum });
            my $top = $p->{stack}[-1];
            if (defined $maximum && $maximum <= 1) {
                my $updated = $minimum == 0 ? _atom_copy_nullable($info, 1) : $info;
                _add_unquantified($top->{gs}, $updated);
            } else {
                _add_variable($top->{gs}, $info);
            }
            push @{ $top->{current} }, $repeated;
        } elsif ($cp == 94) {
            _flush_atom($p);
            push @{ $p->{stack}[-1]{current} }, _make_node($p, { type => 'StartAnchor' });
            $p->{index}++;
        } elsif ($cp == 36) {
            _flush_atom($p);
            push @{ $p->{stack}[-1]{current} }, _make_node($p, { type => 'EndAnchor' });
            $p->{index}++;
        } elsif ($cp == 46) {
            _flush_atom($p);
            my $node = _make_node($p, { type => 'Char', matcher => { negated => 0, dot => 1, ranges => [] } });
            $p->{last} = [ $node, _atom_new(_cs_dot()) ];
            $p->{index}++;
        } elsif ($cp == 93) {
            die "invalid pattern: unmatched ']'\n";
        } else {
            _flush_atom($p);
            my $node = _make_node($p, { type => 'Char',
                matcher => { negated => 0, dot => 0, ranges => [ [ $cp, $cp ] ] } });
            $p->{last} = [ $node, _atom_new(_cs_single($cp)) ];
            $p->{index}++;
        }
    }
    _flush_atom($p);
    die "invalid pattern: unbalanced '('\n" if @{ $p->{stack} } != 1;
    my $root = $p->{stack}[0];
    my $node = _make_sequence($p, $root->{current});
    my @branches = (@{ $root->{branches} }, $node);
    return @branches == 1 ? $branches[0]
        : _make_node($p, { type => 'Alternation', children => \@branches });
}

sub _matcher_matches {
    my ($matcher, $cp) = @_;
    return $cp != 10 ? 1 : 0 if $matcher->{dot};
    my $inside = 0;
    for my $range (@{ $matcher->{ranges} }) {
        if ($cp >= $range->[0] && $cp <= $range->[1]) { $inside = 1; last }
    }
    return $matcher->{negated} ? ($inside ? 0 : 1) : ($inside ? 1 : 0);
}

sub _normalize {
    my (@values) = @_;
    my %seen;
    return [ sort { $a <=> $b } grep { !$seen{$_}++ } @values ];
}

sub _is_ascii_word {
    my ($cp) = @_;
    return ($cp >= 48 && $cp <= 57) || ($cp >= 65 && $cp <= 90) ||
        ($cp >= 97 && $cp <= 122) || $cp == 95 ? 1 : 0;
}

sub _match_node {
    my ($memo, $chars, $len, $node, $position) = @_;
    my $key = $node->{id} . ':' . $position;
    return $memo->{$key} if exists $memo->{$key};
    my $kind = $node->{kind};
    my $type = $kind->{type};
    my $result;
    if ($type eq 'Empty') {
        $result = [ $position ];
    } elsif ($type eq 'Char') {
        $result = ($position < $len && _matcher_matches($kind->{matcher}, $chars->[$position]))
            ? [ $position + 1 ] : [];
    } elsif ($type eq 'StartAnchor') {
        $result = $position == 0 ? [ $position ] : [];
    } elsif ($type eq 'EndAnchor') {
        $result = $position == $len ? [ $position ] : [];
    } elsif ($type eq 'Boundary') {
        my $before = $position > 0 && _is_ascii_word($chars->[$position - 1]);
        my $after = $position < $len && _is_ascii_word($chars->[$position]);
        my $is_boundary = $before != $after ? 1 : 0;
        $result = $is_boundary != $kind->{negate} ? [ $position ] : [];
    } elsif ($type eq 'Concat') {
        my $positions = [ $position ];
        for my $child (@{ $kind->{children} }) {
            last unless @$positions;
            my @next;
            for my $p (@$positions) {
                push @next, @{ _match_node($memo, $chars, $len, $child, $p) };
            }
            $positions = _normalize(@next);
        }
        $result = $positions;
    } elsif ($type eq 'Alternation') {
        my @all;
        for my $child (@{ $kind->{children} }) {
            push @all, @{ _match_node($memo, $chars, $len, $child, $position) };
        }
        $result = _normalize(@all);
    } elsif ($type eq 'Repeat') {
        my $minimum = $kind->{min};
        my $maximum = $kind->{max};
        my @results = $minimum == 0 ? ($position) : ();
        my $current = [ $position ];
        my $count = 0;
        my $done = 0;
        while (!$done) {
            if (defined $maximum && $count >= $maximum) { $done = 1; last }
            my @next;
            for my $p (@$current) {
                push @next, @{ _match_node($memo, $chars, $len, $kind->{node}, $p) };
            }
            my $next = _normalize(@next);
            if (!@$next) { $done = 1; last }
            $count++;
            if ($count >= $minimum) {
                @results = @{ _normalize(@results, @$next) };
            }
            if (defined $maximum && $count >= $maximum) {
                $done = 1;
            } elsif ("@$next" eq "@$current") {
                @results = @{ _normalize(@results, @$next) } if $count < $minimum;
                $done = 1;
            } else {
                $current = $next;
            }
        }
        $result = _normalize(@results);
    } else {
        die "invalid pattern: unknown node\n";
    }
    $memo->{$key} = $result;
    return $result;
}

sub matches {
    my ($pattern, $text) = @_;
    my $root = _parse_pattern($pattern);
    $text = '' unless defined $text;
    my @chars = map { ord($_) } split //, $text;
    my $len = scalar(@chars);
    my $memo = {};
    for my $start (0 .. $len) {
        my $ends = _match_node($memo, \@chars, $len, $root, $start);
        return 1 if @$ends;
    }
    return 0;
}

1;
