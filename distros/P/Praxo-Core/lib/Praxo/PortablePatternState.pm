package Praxo::PortablePatternState;

use strict;
use warnings;
use Exporter 'import';

our @EXPORT_OK = qw(_cs_empty _cs_copy _cs_single _cs_predicate _cs_dot _cs_union _cs_overlaps _cs_add_range _cs_negate _atom_new _atom_copy_nullable _group_new _note_branch_first _end_branch _add_unquantified _add_variable _finish_group);
our $MAX_OVERLAP = 3;

sub _cs_empty { return { bits => [ (0) x 256 ], non_ascii => 0 } }

sub _cs_copy {
    my ($set) = @_;
    return { bits => [ @{ $set->{bits} } ], non_ascii => $set->{non_ascii} };
}

sub _cs_single {
    my ($code) = @_;
    my $set = _cs_empty();
    if ($code < 256) { $set->{bits}[$code] = 1 } else { $set->{non_ascii} = 1 }
    return $set;
}

sub _cs_predicate {
    my ($chars, $negated) = @_;
    my $set = _cs_empty();
    for my $ch (split //, $chars) {
        my $code = ord($ch);
        $set->{bits}[$code] = 1 if $code < 256;
    }
    if ($negated) {
        for my $i (0 .. 255) { $set->{bits}[$i] = $set->{bits}[$i] ? 0 : 1 }
    }
    $set->{non_ascii} = $negated ? 1 : 0;
    return $set;
}

sub _cs_dot {
    my $set = _cs_empty();
    for my $i (0 .. 255) { $set->{bits}[$i] = $i == 10 ? 0 : 1 }
    $set->{non_ascii} = 1;
    return $set;
}

sub _cs_union {
    my ($left, $right) = @_;
    my @bits = map { $left->{bits}[$_] || $right->{bits}[$_] ? 1 : 0 } (0 .. 255);
    return { bits => \@bits, non_ascii => $left->{non_ascii} || $right->{non_ascii} ? 1 : 0 };
}

sub _cs_overlaps {
    my ($left, $right) = @_;
    return 1 if $left->{non_ascii} && $right->{non_ascii};
    for my $i (0 .. 255) {
        return 1 if $left->{bits}[$i] && $right->{bits}[$i];
    }
    return 0;
}

sub _cs_add_range {
    my ($set, $low, $high) = @_;
    die "invalid pattern: invalid character class range\n" if $high < $low;
    my $out = _cs_copy($set);
    if ($low < 256) {
        my $finish = $high < 255 ? $high : 255;
        for my $code ($low .. $finish) { $out->{bits}[$code] = 1 }
    }
    $out->{non_ascii} = 1 if $high >= 256;
    return $out;
}

sub _cs_negate {
    my ($set) = @_;
    my @bits = map { $set->{bits}[$_] ? 0 : 1 } (0 .. 255);
    return { bits => \@bits, non_ascii => 1 };
}

sub _atom_new {
    my ($charset) = @_;
    return {
        charset => $charset, first => $charset, nullable => 0,
        has_variable => 0, inner_overlap => 0, ambiguous => 0,
        active => undef, overlap_count => 0, group => 0,
    };
}

sub _atom_copy_nullable {
    my ($atom, $nullable) = @_;
    my %copy = %$atom;
    $copy{nullable} = $nullable ? 1 : 0;
    return \%copy;
}

sub _group_new {
    my $empty = _cs_empty();
    return {
        first => $empty, branch_first => _cs_empty(), all_chars => _cs_empty(),
        nullable => 1, any_nullable => 0, has_alternation => 0, ambiguous => 0,
        has_variable => 0, inner_overlap => 0, active => _cs_empty(), overlap_count => 0,
    };
}

sub _note_branch_first {
    my ($state, $chars) = @_;
    return unless $state->{nullable};
    $state->{ambiguous} = 1 if $state->{has_alternation} && _cs_overlaps($state->{first}, $chars);
    $state->{branch_first} = _cs_union($state->{branch_first}, $chars);
}

sub _end_branch {
    my ($state) = @_;
    $state->{any_nullable} = 1 if $state->{nullable};
    $state->{first} = _cs_union($state->{first}, $state->{branch_first});
}

sub _add_unquantified {
    my ($state, $atom) = @_;
    _note_branch_first($state, $atom->{first});
    $state->{all_chars} = _cs_union($state->{all_chars}, $atom->{charset});
    $state->{has_variable} = 1 if $atom->{has_variable};
    if (defined $atom->{active}) {
        if (!$atom->{nullable} && !_cs_overlaps($state->{active}, $atom->{first})) {
            $state->{active} = _cs_copy($atom->{active});
            $state->{overlap_count} = $atom->{overlap_count};
        } elsif (_cs_overlaps($state->{active}, $atom->{active})) {
            $state->{active} = _cs_union($state->{active}, $atom->{active});
            $state->{overlap_count} = $atom->{overlap_count}
                if $atom->{overlap_count} > $state->{overlap_count};
        } else {
            $state->{active} = _cs_copy($atom->{active});
            $state->{overlap_count} = $atom->{overlap_count};
        }
        die "invalid pattern: excessive overlapping variable quantifiers\n"
            if $state->{overlap_count} > $MAX_OVERLAP;
    }
    $state->{nullable} = $atom->{nullable};
}

sub _add_variable {
    my ($state, $atom) = @_;
    if ($atom->{group}) {
        die "invalid pattern: quantified group can match empty\n" if $atom->{nullable};
        if ($atom->{has_variable} && $atom->{inner_overlap}) {
            die "invalid pattern: nested overlapping variable quantifiers are unsupported\n";
        }
        die "invalid pattern: ambiguous quantified alternation is unsupported\n" if $atom->{ambiguous};
    }
    my $chars = $atom->{group} && $atom->{has_variable} ? $atom->{first} : $atom->{charset};
    _note_branch_first($state, $chars);
    $state->{all_chars} = _cs_union($state->{all_chars}, $atom->{charset});
    $state->{has_variable} = 1;
    $state->{inner_overlap} = 1 if $state->{inner_overlap} || _cs_overlaps($state->{branch_first}, $chars);
    if ($atom->{group} && $atom->{has_variable} && !_cs_overlaps($state->{active}, $chars)) {
        $state->{active} = _cs_empty();
        $state->{overlap_count} = 0;
    }
    if (_cs_overlaps($state->{active}, $chars)) {
        $state->{active} = _cs_union($state->{active}, $chars);
        $state->{overlap_count}++;
    } else {
        $state->{active} = _cs_copy($chars);
        $state->{overlap_count} = 1;
    }
    die "invalid pattern: excessive overlapping variable quantifiers\n"
        if $state->{overlap_count} > $MAX_OVERLAP;
    $state->{nullable} = 0;
}

sub _finish_group {
    my ($state) = @_;
    _end_branch($state);
    return {
        charset => $state->{all_chars}, first => $state->{first},
        nullable => $state->{any_nullable}, has_variable => $state->{has_variable},
        inner_overlap => $state->{inner_overlap}, ambiguous => $state->{ambiguous},
        active => _cs_copy($state->{active}), overlap_count => $state->{overlap_count},
        group => 1,
    };
}


1;
