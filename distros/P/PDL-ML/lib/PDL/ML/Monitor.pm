package PDL::ML::Monitor;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use PDL::LiteF;
use Scalar::Util qw(blessed looks_like_number);

our $VERSION = '0.010';

our @EXPORT_OK = qw(
    js_divergence
    psi
    ks_statistic
    check_drift
    slice_metrics
);

my $INF = 9**9**9;

sub _is_finite {
    my ($x) = @_;
    return defined($x) && looks_like_number($x) && $x == $x && $x != $INF && $x != -$INF;
}

sub _to_numeric_list {
    my ($val, $name) = @_;
    croak "$name is required" unless defined $val;

    my @vals;
    if (blessed($val) && $val->isa('PDL')) {
        croak "$name must not be empty" if $val->nelem == 0;
        if ($val->badflag && $val->isbad->any) {
            croak "$name must not contain BAD values";
        }
        if ((!$val->isfinite)->any) {
            croak "$name must not contain NaN or Inf values";
        }
        @vals = $val->flat->list;
    }
    elsif (ref($val) eq 'ARRAY') {
        croak "$name must not be empty" unless @{$val};
        @vals = @{$val};
        for my $v (@vals) {
            croak "$name must contain only finite numbers" unless _is_finite($v);
        }
    }
    else {
        croak "$name must be a PDL ndarray or arrayref";
    }
    return \@vals;
}

sub _to_label_list {
    my ($val, $name) = @_;
    croak "$name is required" unless defined $val;

    if (blessed($val) && $val->isa('PDL')) {
        croak "$name must not be empty" if $val->nelem == 0;
        if ($val->badflag && $val->isbad->any) {
            croak "$name must not contain BAD values";
        }
        return [ $val->flat->list ];
    }
    if (ref($val) eq 'ARRAY') {
        croak "$name must not be empty" unless @{$val};
        for my $v (@{$val}) {
            croak "$name must not contain undefined values" unless defined $v;
        }
        return [ @{$val} ];
    }
    croak "$name must be a PDL ndarray or arrayref";
}

sub js_divergence {
    my ($p_in, $q_in, %opts) = @_;
    my $p = _to_numeric_list($p_in, 'p');
    my $q = _to_numeric_list($q_in, 'q');
    croak 'p and q must have the same length' unless @{$p} == @{$q};

    my $base = exists $opts{base} ? $opts{base} : 2;
    my $scale;
    if ($base eq 'e') {
        $scale = 1.0;
    }
    elsif (looks_like_number($base) && $base == 2) {
        $scale = log(2);
    }
    else {
        croak 'base must be 2 or \'e\'';
    }

    my ($sum_p, $sum_q) = (0.0, 0.0);
    for my $i (0 .. $#{$p}) {
        croak 'p must not contain negative values' if $p->[$i] < 0;
        croak 'q must not contain negative values' if $q->[$i] < 0;
        $sum_p += $p->[$i];
        $sum_q += $q->[$i];
    }
    croak 'p must have positive sum' unless $sum_p > 0;
    croak 'q must have positive sum' unless $sum_q > 0;

    my ($kl_pm, $kl_qm) = (0.0, 0.0);
    for my $i (0 .. $#{$p}) {
        my $pi = $p->[$i] / $sum_p;
        my $qi = $q->[$i] / $sum_q;
        my $mi = 0.5 * ($pi + $qi);
        if ($pi > 0) {
            $kl_pm += $pi * log($pi / $mi);
        }
        if ($qi > 0) {
            $kl_qm += $qi * log($qi / $mi);
        }
    }

    my $js = 0.5 * ($kl_pm + $kl_qm) / $scale;
    $js = 0.0 if $js < 0.0;
    return $js;
}

sub _bin_index {
    my ($v, $edges) = @_;
    my $n_bins = @{$edges} - 1;
    return 0 if $v <= $edges->[1];
    return $n_bins - 1 if $v >= $edges->[$n_bins - 1];
    my ($lo, $hi) = (0, $n_bins - 1);
    while ($lo < $hi) {
        my $mid = int(($lo + $hi) / 2);
        if ($v <= $edges->[$mid + 1]) {
            $hi = $mid;
        }
        else {
            $lo = $mid + 1;
        }
    }
    return $lo;
}

sub psi {
    my ($exp_in, $act_in, %opts) = @_;
    my $exp = _to_numeric_list($exp_in, 'expected');
    my $act = _to_numeric_list($act_in, 'actual');

    my $bins = exists $opts{bins} ? $opts{bins} : 10;
    croak 'bins must be an integer >= 1'
        unless defined($bins) && looks_like_number($bins) && $bins == int($bins) && $bins >= 1;

    my $eps = exists $opts{eps} ? $opts{eps} : 1e-6;
    croak 'eps must be a finite number > 0'
        unless _is_finite($eps) && $eps > 0;

    my $strategy = exists $opts{strategy} ? $opts{strategy} : 'quantile';
    croak 'strategy must be \'quantile\' or \'uniform\''
        unless $strategy eq 'quantile' || $strategy eq 'uniform';

    my @sorted_e = sort { $a <=> $b } @{$exp};
    my $min_e = $sorted_e[0];
    my $max_e = $sorted_e[-1];
    my $n_e = scalar @{$exp};
    my $n_a = scalar @{$act};

    if ($min_e == $max_e) {
        my $n_eq = 0;
        for my $v (@{$act}) {
            $n_eq++ if $v == $min_e;
        }
        return 0.0 if $n_eq == $n_a;
        my $e0 = 1.0;
        my $e1 = $eps;
        my $a0 = $n_eq / $n_a;
        $a0 = $eps if $a0 < $eps;
        my $a1 = ($n_a - $n_eq) / $n_a;
        $a1 = $eps if $a1 < $eps;
        return ($a0 - $e0) * log($a0 / $e0) + ($a1 - $e1) * log($a1 / $e1);
    }

    my @edges;
    if ($strategy eq 'uniform') {
        my $step = ($max_e - $min_e) / $bins;
        for my $k (0 .. $bins) {
            push @edges, ($k == $bins ? $max_e : $min_e + $k * $step);
        }
    }
    else {
        my @raw;
        for my $k (0 .. $bins) {
            my $pos = ($k / $bins) * ($n_e - 1);
            my $lo  = int($pos);
            my $hi  = $lo < $n_e - 1 ? $lo + 1 : $lo;
            my $frac = $pos - $lo;
            push @raw, $sorted_e[$lo] + $frac * ($sorted_e[$hi] - $sorted_e[$lo]);
        }
        for my $e (@raw) {
            push @edges, $e if !@edges || $e > $edges[-1];
        }
        if (@edges < 3 && $bins >= 2) {
            my %seen;
            my @uniq = grep { !$seen{$_}++ } @sorted_e;
            if (@uniq >= 2) {
                @edges = ($uniq[0]);
                for my $i (0 .. $#uniq - 1) {
                    push @edges, 0.5 * ($uniq[$i] + $uniq[$i + 1]);
                }
                push @edges, $uniq[-1];
            }
        }
    }

    my $n_bins = scalar(@edges) - 1;
    my @cnt_e = (0) x $n_bins;
    my @cnt_a = (0) x $n_bins;
    for my $v (@{$exp}) {
        $cnt_e[ _bin_index($v, \@edges) ]++;
    }
    for my $v (@{$act}) {
        $cnt_a[ _bin_index($v, \@edges) ]++;
    }

    my $total = 0.0;
    for my $b (0 .. $n_bins - 1) {
        my $pe = $cnt_e[$b] / $n_e;
        my $pa = $cnt_a[$b] / $n_a;
        $pe = $eps if $pe < $eps;
        $pa = $eps if $pa < $eps;
        $total += ($pa - $pe) * log($pa / $pe);
    }
    return $total;
}

sub ks_statistic {
    my ($a_in, $b_in) = @_;
    my $a = _to_numeric_list($a_in, 'a');
    my $b = _to_numeric_list($b_in, 'b');

    my @sa = sort { $a <=> $b } @{$a};
    my @sb = sort { $a <=> $b } @{$b};
    my ($na, $nb) = (scalar(@sa), scalar(@sb));
    my ($i, $j) = (0, 0);
    my $max_d = 0.0;

    while ($i < $na && $j < $nb) {
        my $v = $sa[$i] < $sb[$j] ? $sa[$i] : $sb[$j];
        $i++ while $i < $na && $sa[$i] <= $v;
        $j++ while $j < $nb && $sb[$j] <= $v;
        my $d = abs(($i / $na) - ($j / $nb));
        $max_d = $d if $d > $max_d;
    }
    return $max_d;
}

sub check_drift {
    my ($baseline, $current, %opts) = @_;
    if (exists $opts{threshold} && exists $opts{psi_threshold}) {
        croak 'Pass either threshold or psi_threshold, not both';
    }
    my $psi_threshold = exists $opts{threshold}
        ? $opts{threshold}
        : (exists $opts{psi_threshold} ? $opts{psi_threshold} : 0.2);
    my $ks_threshold = exists $opts{ks_threshold} ? $opts{ks_threshold} : 0.1;

    my %psi_opts;
    for my $k (qw(bins eps strategy)) {
        $psi_opts{$k} = $opts{$k} if exists $opts{$k};
    }

    my $psi_val = psi($baseline, $current, %psi_opts);
    my $ks_val  = ks_statistic($baseline, $current);
    my $drifted = ($psi_val >= $psi_threshold || $ks_val >= $ks_threshold) ? 1 : 0;

    return {
        drifted       => $drifted,
        psi           => $psi_val,
        ks            => $ks_val,
        psi_threshold => $psi_threshold,
        ks_threshold  => $ks_threshold,
    };
}

sub slice_metrics {
    my ($y_true_in, $y_pred_in, $groups_in, %opts) = @_;
    my $y_true = _to_label_list($y_true_in, 'y_true');
    my $y_pred = _to_label_list($y_pred_in, 'y_pred');
    my $groups = _to_label_list($groups_in, 'groups');

    my $n = scalar @{$y_true};
    croak 'y_true, y_pred, and groups must have the same length'
        unless @{$y_pred} == $n && @{$groups} == $n;

    my $pos = exists $opts{positive_label} ? $opts{positive_label} : 1;

    my %counts;
    for my $i (0 .. $n - 1) {
        my $g = $groups->[$i];
        my $c = ($counts{$g} ||= { tp => 0, fp => 0, tn => 0, fn => 0, n => 0 });
        $c->{n}++;
        my $yt_pos = ($y_true->[$i] eq $pos) ? 1 : 0;
        my $yp_pos = ($y_pred->[$i] eq $pos) ? 1 : 0;
        if ($yt_pos && $yp_pos) {
            $c->{tp}++;
        }
        elsif (!$yt_pos && $yp_pos) {
            $c->{fp}++;
        }
        elsif (!$yt_pos && !$yp_pos) {
            $c->{tn}++;
        }
        else {
            $c->{fn}++;
        }
    }

    my %per_group;
    my (@pos_rates, @tprs, @fprs);
    for my $g (sort keys %counts) {
        my $c = $counts{$g};
        my $ng = $c->{n};
        my $acc = $ng > 0 ? ($c->{tp} + $c->{tn}) / $ng : undef;
        my $pr  = $ng > 0 ? ($c->{tp} + $c->{fp}) / $ng : undef;
        my $pos_denom = $c->{tp} + $c->{fn};
        my $neg_denom = $c->{fp} + $c->{tn};
        my $tpr = $pos_denom > 0 ? $c->{tp} / $pos_denom : undef;
        my $fpr = $neg_denom > 0 ? $c->{fp} / $neg_denom : undef;

        push @pos_rates, $pr  if defined $pr;
        push @tprs,      $tpr if defined $tpr;
        push @fprs,      $fpr if defined $fpr;

        $per_group{$g} = {
            n             => $ng,
            accuracy      => $acc,
            positive_rate => $pr,
            tpr           => $tpr,
            fpr           => $fpr,
        };
    }

    my $range = sub {
        my ($arr) = @_;
        return undef if @{$arr} < 2;
        my ($min, $max) = ($arr->[0], $arr->[0]);
        for my $v (@{$arr}) {
            $min = $v if $v < $min;
            $max = $v if $v > $max;
        }
        return $max - $min;
    };

    my $dp_diff  = $range->(\@pos_rates);
    my $tpr_diff = $range->(\@tprs);
    my $fpr_diff = $range->(\@fprs);
    my $eo_diff;
    if (defined $tpr_diff && defined $fpr_diff) {
        $eo_diff = $tpr_diff >= $fpr_diff ? $tpr_diff : $fpr_diff;
    }
    elsif (defined $tpr_diff) {
        $eo_diff = $tpr_diff;
    }
    elsif (defined $fpr_diff) {
        $eo_diff = $fpr_diff;
    }

    return {
        groups                  => \%per_group,
        demographic_parity_diff => $dp_diff,
        equalized_odds_diff     => $eo_diff,
    };
}

1;
__END__

=head1 NAME

PDL::ML::Monitor - Drift detection and fairness slice metrics for PDL::ML

=head1 SYNOPSIS

    use PDL::LiteF;
    use PDL::ML::Monitor qw(js_divergence psi ks_statistic check_drift slice_metrics);

    my $report = check_drift($baseline, $current, psi_threshold => 0.2, ks_threshold => 0.1);
    my $fair   = slice_metrics($y_true, $y_pred, $groups);

=head1 DESCRIPTION

C<PDL::ML::Monitor> provides pure-Perl statistical monitoring helpers for
detecting data drift (Jensen-Shannon divergence, Population Stability Index,
two-sample Kolmogorov-Smirnov statistic) and evaluating per-slice binary
classification fairness metrics.

=head1 FUNCTIONS

=head2 js_divergence

=for ref

Compute Jensen-Shannon divergence between two non-negative distributions.

=for usage

    my $js = js_divergence($p, $q);
    my $js = js_divergence($p, $q, base => 'e');

Auto-normalizes C<$p> and C<$q>, treats C<0 * log(0) = 0>, and uses base 2 by
default (bounded in C<[0, 1]>). Pass C<< base => 'e' >> for natural logarithm.
Croaks on empty, mismatched-length, BAD/NaN/Inf, negative, or zero-sum inputs.

=head2 psi

=for ref

Compute the Population Stability Index (PSI) between expected and actual samples.

=for usage

    my $val = psi($expected, $actual, bins => 10, eps => 1e-6, strategy => 'quantile');

Bins C<$expected> and C<$actual> using quantile (default) or uniform edges,
clamping out-of-range values to the edge bins. Handles constant expected
features and low-cardinality features cleanly. Croaks on empty, BAD/NaN/Inf,
C<< bins < 1 >>, or C<< eps <= 0 >> inputs.

=head2 ks_statistic

=for ref

Compute the two-sample Kolmogorov-Smirnov D statistic.

=for usage

    my $d = ks_statistic($a, $b);

Returns the maximum absolute difference between the empirical CDFs of C<$a>
and C<$b>. Croaks on empty or BAD/NaN/Inf inputs.

=head2 check_drift

=for ref

Run combined PSI and KS drift checks against configurable thresholds.

=for usage

    my $res = check_drift($baseline, $current,
        psi_threshold => 0.2, ks_threshold => 0.1);

Returns a hashref with C<drifted> (C<0> or C<1>), C<psi>, C<ks>,
C<psi_threshold>, and C<ks_threshold>. C<threshold> is accepted as an alias for
C<psi_threshold> (croaks if both are passed).

=head2 slice_metrics

=for ref

Compute per-group binary classification and fairness metrics.

=for usage

    my $res = slice_metrics($y_true, $y_pred, $groups, positive_label => 1);

Returns a hashref containing C<groups> (per-group C<n>, C<accuracy>,
C<positive_rate>, C<tpr>, and C<fpr>, with C<undef> on zero denominators),
C<demographic_parity_diff>, and C<equalized_odds_diff>.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
