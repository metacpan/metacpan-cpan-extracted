package Text::OCR::Benchmark::Layout;

use 5.014;
use strict;
use warnings;

our $VERSION = '1.00';

sub extract_hocr_boxes {
    my ($class, $html, %opts) = @_;
    return [] unless defined $html;
    my $target_class = $opts{hocr_class} // 'ocrx_word';

    my @boxes;
    while ($html =~ /<span[^>]*class=["'][^"']*\b\Q$target_class\E\b[^"']*["'][^>]*title=["']([^"']*)["'][^>]*>(.*?)<\/span>/gis) {
        my ($title, $inner) = ($1, $2);
        if ($title =~ /\bbbox\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)/) {
            my ($x0, $y0, $x1, $y1) = (int($1), int($2), int($3), int($4));
            $inner =~ s/<[^>]+>//g;
            $inner =~ s/^\s+|\s+$//g;
            push @boxes, {
                x0   => $x0,
                y0   => $y0,
                x1   => $x1,
                y1   => $y1,
                text => $inner,
            };
        }
    }
    return \@boxes;
}

sub compute_iou {
    my ($class, $a, $b) = @_;
    my $ix0 = $a->{x0} > $b->{x0} ? $a->{x0} : $b->{x0};
    my $iy0 = $a->{y0} > $b->{y0} ? $a->{y0} : $b->{y0};
    my $ix1 = $a->{x1} < $b->{x1} ? $a->{x1} : $b->{x1};
    my $iy1 = $a->{y1} < $b->{y1} ? $a->{y1} : $b->{y1};

    my $iw = $ix1 - $ix0;
    my $ih = $iy1 - $iy0;
    return 0.0 if $iw <= 0 || $ih <= 0;

    my $inter = $iw * $ih;
    my $area_a = ($a->{x1} - $a->{x0}) * ($a->{y1} - $a->{y0});
    my $area_b = ($b->{x1} - $b->{x0}) * ($b->{y1} - $b->{y0});
    my $union  = $area_a + $area_b - $inter;
    return 0.0 if $union <= 0;

    return $inter / $union;
}

sub evaluate_hocr_pair {
    my ($class, $gt_html, $pred_html, %opts) = @_;
    my $threshold = $opts{iou_threshold} // 0.5;

    my $gt_boxes   = $class->extract_hocr_boxes($gt_html, %opts);
    my $pred_boxes = $class->extract_hocr_boxes($pred_html, %opts);

    my %matched_gt;
    my $tp = 0;
    my $iou_sum = 0.0;

    for my $p (@$pred_boxes) {
        my ($best_idx, $best_iou) = (-1, 0.0);
        for my $gi (0 .. $#$gt_boxes) {
            next if $matched_gt{$gi};
            my $iou = $class->compute_iou($p, $gt_boxes->[$gi]);
            if ($iou > $best_iou) {
                $best_iou = $iou;
                $best_idx = $gi;
            }
        }
        if ($best_idx >= 0 && $best_iou >= $threshold) {
            $matched_gt{$best_idx} = 1;
            $tp++;
            $iou_sum += $best_iou;
        }
    }

    my $fp = scalar(@$pred_boxes) - $tp;
    my $fn = scalar(@$gt_boxes) - $tp;

    my $precision = @$pred_boxes ? ($tp / scalar(@$pred_boxes)) : (@$gt_boxes ? 0.0 : 1.0);
    my $recall    = @$gt_boxes   ? ($tp / scalar(@$gt_boxes))   : (@$pred_boxes ? 0.0 : 1.0);
    my $f1        = ($precision + $recall) > 0
        ? (2.0 * $precision * $recall / ($precision + $recall))
        : 0.0;

    return {
        gt_count      => scalar(@$gt_boxes),
        pred_count    => scalar(@$pred_boxes),
        true_positive => $tp,
        false_pos     => $fp,
        false_neg     => $fn,
        precision     => 0 + sprintf('%.4f', $precision),
        recall        => 0 + sprintf('%.4f', $recall),
        f1            => 0 + sprintf('%.4f', $f1),
        mean_tp_iou   => $tp > 0 ? (0 + sprintf('%.4f', $iou_sum / $tp)) : 0.0,
    };
}

1;

__END__

=encoding utf8

=head1 NAME

Text::OCR::Benchmark::Layout - hOCR word/line bounding-box Intersection-over-Union (IoU) and F1 evaluator

=head1 SYNOPSIS

    use Text::OCR::Benchmark::Layout;

    my $res = Text::OCR::Benchmark::Layout->evaluate_hocr_pair(
        $ground_truth_hocr,
        $predicted_hocr,
        iou_threshold => 0.5,
    );
    printf "F1: %.4f (Precision: %.4f, Recall: %.4f)\n",
        $res->{f1}, $res->{precision}, $res->{recall};

=head1 DESCRIPTION

Extracts C<bbox x0 y0 x1 y1> regions from standard hOCR HTML spans (C<ocrx_word>,
C<ocr_line>, C<ocr_par>) and computes greedy bipartite spatial IoU matching metrics.

=cut
