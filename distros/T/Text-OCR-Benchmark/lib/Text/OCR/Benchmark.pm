package Text::OCR::Benchmark;

use 5.014;
use strict;
use warnings;
use utf8;
use Carp qw(croak);
use Text::OCR::Benchmark::Normalize;
use Text::OCR::Benchmark::Layout;

our $VERSION = '1.00';

sub new {
    my ($class, %opts) = @_;
    return bless {
        normalize_unicode => $opts{normalize_unicode} // 1,
        strip_arabic_diac => $opts{strip_arabic_diac} // 0,
        unify_arabic_alef => $opts{unify_arabic_alef} // 0,
        collapse_spaces   => $opts{collapse_spaces}   // 1,
        case_insensitive  => $opts{case_insensitive}  // 0,
    }, $class;
}

sub prepare_text {
    my ($self, $text) = @_;
    return '' unless defined $text;
    return Text::OCR::Benchmark::Normalize->normalize(
        $text,
        strip_arabic_diac => $self->{strip_arabic_diac},
        unify_arabic_alef => $self->{unify_arabic_alef},
        collapse_spaces   => $self->{collapse_spaces},
        case_insensitive  => $self->{case_insensitive},
    );
}

sub evaluate {
    my ($self, $reference, $hypothesis) = @_;
    croak "Reference text must be defined"  unless defined $reference;
    croak "Hypothesis text must be defined" unless defined $hypothesis;

    my $ref_norm = $self->prepare_text($reference);
    my $hyp_norm = $self->prepare_text($hypothesis);

    my @ref_chars = split //u, $ref_norm;
    my @hyp_chars = split //u, $hyp_norm;
    my $char_ops  = _wagner_fischer_ops(\@ref_chars, \@hyp_chars);

    my @ref_words = length($ref_norm) ? split(/\s+/u, $ref_norm) : ();
    my @hyp_words = length($hyp_norm) ? split(/\s+/u, $hyp_norm) : ();
    my $word_ops  = _wagner_fischer_ops(\@ref_words, \@hyp_words);

    my $ref_char_len = scalar(@ref_chars);
    my $ref_word_len = scalar(@ref_words);

    my $cer = $ref_char_len > 0
        ? ($char_ops->{distance} / $ref_char_len)
        : ($char_ops->{distance} > 0 ? 1.0 : 0.0);

    my $wer = $ref_word_len > 0
        ? ($word_ops->{distance} / $ref_word_len)
        : ($word_ops->{distance} > 0 ? 1.0 : 0.0);

    my $char_accuracy = 1.0 - ($cer > 1.0 ? 1.0 : $cer);
    my $word_accuracy = 1.0 - ($wer > 1.0 ? 1.0 : $wer);

    return {
        reference_chars   => $ref_char_len,
        hypothesis_chars  => scalar(@hyp_chars),
        reference_words   => $ref_word_len,
        hypothesis_words  => scalar(@hyp_words),
        char_edits        => $char_ops,
        word_edits        => $word_ops,
        cer               => 0 + sprintf('%.6f', $cer),
        wer               => 0 + sprintf('%.6f', $wer),
        char_accuracy_pct => 0 + sprintf('%.2f', $char_accuracy * 100.0),
        word_accuracy_pct => 0 + sprintf('%.2f', $word_accuracy * 100.0),
    };
}

sub evaluate_hocr {
    my ($self, $gt_hocr, $pred_hocr, %opts) = @_;
    return Text::OCR::Benchmark::Layout->evaluate_hocr_pair($gt_hocr, $pred_hocr, %opts);
}

sub _wagner_fischer_ops {
    my ($ref, $hyp) = @_;
    my $n = scalar(@$ref);
    my $m = scalar(@$hyp);

    if ($n == 0) {
        return { distance => $m, substitutions => 0, insertions => $m, deletions => 0, matches => 0 };
    }
    if ($m == 0) {
        return { distance => $n, substitutions => 0, insertions => 0, deletions => $n, matches => 0 };
    }

    # Full DP matrix for exact edit operation counts (S, I, D, M)
    my @dp;
    for my $i (0 .. $n) {
        $dp[$i][0] = $i;
    }
    for my $j (0 .. $m) {
        $dp[0][$j] = $j;
    }

    for my $i (1 .. $n) {
        my $r_tok = $ref->[$i - 1];
        for my $j (1 .. $m) {
            my $cost = ($r_tok eq $hyp->[$j - 1]) ? 0 : 1;
            my $del  = $dp[$i - 1][$j] + 1;
            my $ins  = $dp[$i][$j - 1] + 1;
            my $sub  = $dp[$i - 1][$j - 1] + $cost;
            my $min  = $sub;
            $min = $del if $del < $min;
            $min = $ins if $ins < $min;
            $dp[$i][$j] = $min;
        }
    }

    my ($i, $j) = ($n, $m);
    my ($subs, $ins, $dels, $matches) = (0, 0, 0, 0);
    while ($i > 0 || $j > 0) {
        if ($i > 0 && $j > 0) {
            my $same = ($ref->[$i - 1] eq $hyp->[$j - 1]) ? 1 : 0;
            if ($dp[$i][$j] == $dp[$i - 1][$j - 1] + ($same ? 0 : 1)) {
                if ($same) { $matches++; } else { $subs++; }
                $i--;
                $j--;
                next;
            }
        }
        if ($i > 0 && $dp[$i][$j] == $dp[$i - 1][$j] + 1) {
            $dels++;
            $i--;
        }
        else {
            $ins++;
            $j--;
        }
    }

    return {
        distance      => $dp[$n][$m],
        substitutions => $subs,
        insertions    => $ins,
        deletions     => $dels,
        matches       => $matches,
    };
}

1;

__END__

=encoding utf8

=head1 NAME

Text::OCR::Benchmark - Pure-Perl Character Error Rate (CER), Word Error Rate (WER), multilingual/Arabic script normalizer, and hOCR spatial IoU evaluator

=head1 SYNOPSIS

    use utf8;
    use Text::OCR::Benchmark;

    my $bench = Text::OCR::Benchmark->new(
        strip_arabic_diac => 1,
        unify_arabic_alef => 1,
        collapse_spaces   => 1,
    );

    my $metrics = $bench->evaluate(
        "Invoice #2026-09: Total USD 1,450.00",
        "lnvoice #2026-O9: Total USD 1,450.00"
    );

    printf "CER: %.4f (%.2f%% accuracy) | WER: %.4f\n",
        $metrics->{cer}, $metrics->{char_accuracy_pct}, $metrics->{wer};

=head1 DESCRIPTION

C<Text::OCR::Benchmark> provides deterministic ground-truth evaluation metrics for
Optical Character Recognition (OCR), handwritten text recognition (HTR), and document
layout analysis pipelines without requiring external XS compilers or non-core CPAN modules.

Key capabilities include:

=over 4

=item * B<Exact Wagner-Fischer Levenshtein Alignment>

Computes Character Error Rate (C<CER = (S + D + I) / N>) and Word Error Rate
(C<WER = (S_w + D_w + I_w) / N_w>) with exact edit-operation decomposition
(substitutions, insertions, deletions, and exact matches).

=item * B<Multilingual & Arabic Script Canonicalization>

Via L<Text::OCR::Benchmark::Normalize>, handles UTF-8 ligatures, zero-width
joiners, Arabic kashida/tatweel (C<U+0640>), optional harakat diacritics
(C<U+064B..U+065F>), Alef/Hamza unification, and Eastern/Western digit mapping.

=item * B<hOCR Bounding-Box Spatial IoU & F1 Evaluation>

Via L<Text::OCR::Benchmark::Layout>, parses C<bbox x0 y0 x1 y1> attributes from
ISO/W3C hOCR markup and evaluates Intersection-over-Union (IoU) detection precision,
recall, and F1 score.

=back

=head1 SEE ALSO

=over 4

=item * L<Text::OCR::Benchmark::Normalize>

=item * L<Text::OCR::Benchmark::Layout>

=item * Interactive browser-based OCR evaluation & extraction suite: L<https://utilvo.com/ocr-tools>

=back

=head1 AUTHOR

Islam Ayoub (UTILVO) E<lt>info@utilvo.comE<gt>

=head1 LICENSE AND COPYRIGHT

Copyright (c) 2026 Islam Ayoub / Utilvo.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
