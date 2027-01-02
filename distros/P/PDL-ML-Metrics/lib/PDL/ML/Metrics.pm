package PDL::ML::Metrics;

use 5.010;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use PDL::Core ();
use PDL::Lite ();
use PDL::Ufunc ();

our $VERSION   = '0.017';
our @EXPORT_OK = qw(
    accuracy
    precision_recall_f1
    confusion_matrix
    mse
    rmse
    mae
    r2_score
    cosine_similarity
    roc_auc
);

sub accuracy {
    my ($y_true, $y_pred) = @_;
    return ($y_true == $y_pred)->double->avg;
}

sub confusion_matrix {
    my ($y_true, $y_pred, $num_classes) = @_;
    my $n = $y_true->nelem;
    $num_classes //= int(($y_true->max > $y_pred->max ? $y_true->max : $y_pred->max)) + 1;
    my $cm = PDL->zeroes(PDL::long(), $num_classes, $num_classes);
    for my $i (0 .. $n - 1) {
        my $t = int($y_true->at($i));
        my $p = int($y_pred->at($i));
        $cm->set($p, $t, $cm->at($p, $t) + 1);
    }
    return $cm;
}

sub precision_recall_f1 {
    my ($y_true, $y_pred, $pos_label) = @_;
    $pos_label //= 1;
    my $tp = (($y_true == $pos_label) & ($y_pred == $pos_label))->double->sum;
    my $fp = (($y_true != $pos_label) & ($y_pred == $pos_label))->double->sum;
    my $fn = (($y_true == $pos_label) & ($y_pred != $pos_label))->double->sum;
    my $prec = ($tp + $fp) > 0 ? $tp / ($tp + $fp) : 0.0;
    my $rec  = ($tp + $fn) > 0 ? $tp / ($tp + $fn) : 0.0;
    my $f1   = ($prec + $rec) > 0 ? 2 * $prec * $rec / ($prec + $rec) : 0.0;
    return ($prec, $rec, $f1);
}

sub mse {
    my ($y_true, $y_pred) = @_;
    my $diff = $y_true->double - $y_pred->double;
    return ($diff * $diff)->avg;
}

sub rmse {
    my ($y_true, $y_pred) = @_;
    return sqrt(mse($y_true, $y_pred));
}

sub mae {
    my ($y_true, $y_pred) = @_;
    return abs($y_true->double - $y_pred->double)->avg;
}

sub r2_score {
    my ($y_true, $y_pred) = @_;
    my $yt = $y_true->double;
    my $yp = $y_pred->double;
    my $ss_res = (($yt - $yp) ** 2)->sum;
    my $ss_tot = (($yt - $yt->avg) ** 2)->sum;
    return $ss_tot == 0 ? 0.0 : 1.0 - ($ss_res / $ss_tot);
}

sub cosine_similarity {
    my ($a, $b) = @_;
    my $ad = $a->double;
    my $bd = $b->double;
    my $dot = ($ad * $bd)->sumover;
    my $na  = sqrt(($ad * $ad)->sumover);
    my $nb  = sqrt(($bd * $bd)->sumover);
    my $den = $na * $nb;
    $den->where($den == 0) .= 1.0;
    my $res = $dot / $den;
    return $res->nelem == 1 ? $res->sclr : $res;
}

sub roc_auc {
    my ($y_true, $y_score) = @_;
    my $n = $y_true->nelem;
    my @pairs = sort { $b->[0] <=> $a->[0] }
        map { [ $y_score->at($_), $y_true->at($_) ? 1 : 0 ] } (0 .. $n - 1);

    my $n_pos = grep { $_->[1] == 1 } @pairs;
    my $n_neg = $n - $n_pos;
    return 0.0 if $n_pos == 0 || $n_neg == 0;

    my ($tp, $fp, $prev_tp, $prev_fp, $auc) = (0, 0, 0, 0, 0.0);
    for my $p (@pairs) {
        if ($p->[1]) { $tp++ } else { $fp++ }
        $auc += ($fp - $prev_fp) * ($tp + $prev_tp) / 2.0;
        ($prev_tp, $prev_fp) = ($tp, $fp);
    }
    return $auc / ($n_pos * $n_neg);
}

1;

__END__

=head1 NAME

PDL::ML::Metrics - Classification, regression, and similarity metrics for PDL

=head1 SYNOPSIS

    use PDL;
    use PDL::ML::Metrics qw(accuracy precision_recall_f1 confusion_matrix mse rmse mae r2_score cosine_similarity roc_auc);

    my $acc = accuracy(long([1, 0, 1]), long([1, 0, 0]));
    my ($p, $r, $f1) = precision_recall_f1(long([1, 0, 1]), long([1, 1, 1]));
    my $auc = roc_auc(long([0, 0, 1, 1]), double([0.1, 0.4, 0.35, 0.8]));

=head1 DESCRIPTION

C<PDL::ML::Metrics> provides standard classification, regression, ranking, and
vector-similarity evaluation metrics operating on L<PDL> ndarrays.

=head1 TUTORIAL

This tutorial walks through a model-evaluation workflow in
Perl/PDL, covering binary classification metrics, confusion matrices, ROC-AUC,
regression error metrics, and vector cosine similarity.

    use strict;
    use warnings;
    use PDL;
    use PDL::ML::Metrics qw(
        accuracy
        precision_recall_f1
        confusion_matrix
        roc_auc
        mse
        rmse
        mae
        r2_score
        cosine_similarity
    );

    # 1. Classification evaluation
    my $y_true  = long([1, 0, 1, 1, 0, 1, 0, 0]);
    my $y_pred  = long([1, 0, 0, 1, 1, 1, 0, 0]);
    my $y_score = double([0.92, 0.15, 0.42, 0.88, 0.61, 0.79, 0.10, 0.25]);

    my $acc = accuracy($y_true, $y_pred);
    my ($prec, $rec, $f1) = precision_recall_f1($y_true, $y_pred, 1);
    my $cm  = confusion_matrix($y_true, $y_pred, 2);
    my $auc = roc_auc($y_true, $y_score);

    printf "Accuracy: %.3f | P=%.3f R=%.3f F1=%.3f | ROC-AUC=%.3f\n",
        $acc, $prec, $rec, $f1, $auc;
    print "Confusion matrix (pred x true):\n$cm\n";

    # 2. Regression evaluation
    my $target = double([3.0, -0.5, 2.0, 7.0]);
    my $pred   = double([2.5,  0.0, 2.0, 8.0]);

    printf "MSE=%.4f RMSE=%.4f MAE=%.4f R2=%.4f\n",
        mse($target, $pred),
        rmse($target, $pred),
        mae($target, $pred),
        r2_score($target, $pred);

    # 3. Embedding / vector similarity
    my $sim = cosine_similarity(double([1, 2, 3]), double([2, 4, 6]));
    printf "Cosine similarity: %.4f\n", $sim;

See C<examples/quickstart.pl> in the distribution for a runnable version of this
tutorial.

=head1 TYPES

Operates on real numeric PDL ndarrays (C<float>, C<double>, and integer class
labels such as C<long>). Complex ndarrays are not supported because standard
classification and regression loss/score metrics are defined over real values.

=head1 FUNCTIONS

=head2 accuracy

=for ref

C<accuracy> in L<PDL::ML::Metrics> (Classification, regression, and similarity metrics for PDL).

=head2 confusion_matrix

=for ref

C<confusion_matrix> in L<PDL::ML::Metrics> (Classification, regression, and similarity metrics for PDL).

=head2 precision_recall_f1

=for ref

C<precision_recall_f1> in L<PDL::ML::Metrics> (Classification, regression, and similarity metrics for PDL).

=head2 mse

=for ref

C<mse> in L<PDL::ML::Metrics> (Classification, regression, and similarity metrics for PDL).

=head2 rmse

=for ref

C<rmse> in L<PDL::ML::Metrics> (Classification, regression, and similarity metrics for PDL).

=head2 mae

=for ref

C<mae> in L<PDL::ML::Metrics> (Classification, regression, and similarity metrics for PDL).

=head2 r2_score

=for ref

C<r2_score> in L<PDL::ML::Metrics> (Classification, regression, and similarity metrics for PDL).

=head2 cosine_similarity

=for ref

C<cosine_similarity> in L<PDL::ML::Metrics> (Classification, regression, and similarity metrics for PDL).

=head2 roc_auc

=for ref

C<roc_auc> in L<PDL::ML::Metrics> (Classification, regression, and similarity metrics for PDL).

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Google LLC

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
