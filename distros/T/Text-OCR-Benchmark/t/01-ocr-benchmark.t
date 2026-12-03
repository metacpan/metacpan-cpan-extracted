use 5.014;
use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use Text::OCR::Benchmark;
use Text::OCR::Benchmark::Normalize;
use Text::OCR::Benchmark::Layout;

# 1. Exact identity match
my $bench = Text::OCR::Benchmark->new();
my $m0 = $bench->evaluate("Optical Character Recognition", "Optical Character Recognition");
is($m0->{cer}, 0, 'Identical strings yield CER = 0');
is($m0->{wer}, 0, 'Identical strings yield WER = 0');
is($m0->{char_accuracy_pct}, 100, 'Identical strings yield 100% accuracy');

# 2. Known Levenshtein edit distance (1 substitution + 1 deletion on 10 chars => CER 0.2)
my $m1 = $bench->evaluate("0123456789", "O12345789");
is($m1->{char_edits}{distance}, 2, 'Detects 1 substitution + 1 deletion = distance 2');
is($m1->{char_edits}{substitutions}, 1, 'Counts 1 substitution');
is($m1->{char_edits}{deletions}, 1, 'Counts 1 deletion');
is($m1->{cer}, 0.2, 'Computes exact CER = 0.2');

# 3. Ligature expansion (ﬁ -> fi)
my $m_lig = $bench->evaluate("financial filing", "\x{FB01}nancial \x{FB01}ling");
is($m_lig->{cer}, 0, 'Expands Unicode typographic ligatures (U+FB01) to exact ASCII');

# 4. Multilingual / Arabic diacritics, Tatweel & Alef normalization
my $bench_ar = Text::OCR::Benchmark->new(
    strip_arabic_diac => 1,
    unify_arabic_alef => 1,
);
my $ar_gt  = "إدارة المستندات الرقمية";
my $ar_hyp = "اِدَارَة الْمُسْـتَنَدَات الرَّقْمِيَّة"; # contains harakat, tatweel & bare alef
my $m_ar = $bench_ar->evaluate($ar_gt, $ar_hyp);
is($m_ar->{cer}, 0, 'Arabic harakat, kashida tatweel, and Alef hamza normalize cleanly to 0 CER');
is($m_ar->{wer}, 0, 'Arabic normalized WER = 0');

# 5. Eastern Arabic-Indic numeral normalization
my $digits = Text::OCR::Benchmark::Normalize->normalize("٢٠٢٦/١٢/٠٢", normalize_digits => 1);
is($digits, '2026/12/02', 'Converts Eastern Arabic-Indic numerals to ASCII digits');

# 6. hOCR spatial bounding-box IoU & F1 evaluation
my $gt_hocr = q{
  <div class="ocr_page">
    <span class="ocrx_word" title="bbox 10 10 110 50; x_wconf 96">Invoice</span>
    <span class="ocrx_word" title="bbox 120 10 220 50; x_wconf 95">2026</span>
  </div>
};
my $pred_hocr = q{
  <div class="ocr_page">
    <span class="ocrx_word" title="bbox 10 10 110 50; x_wconf 91">Invoice</span>
    <span class="ocrx_word" title="bbox 300 300 360 340; x_wconf 40">Noise</span>
  </div>
};
my $h_res = $bench->evaluate_hocr($gt_hocr, $pred_hocr, iou_threshold => 0.5);
is($h_res->{true_positive}, 1, 'Matches exact overlapping hOCR word box');
is($h_res->{false_pos}, 1, 'Flags non-overlapping noise box as FP');
is($h_res->{false_neg}, 1, 'Flags missed ground-truth box as FN');
is($h_res->{f1}, 0.5, 'Computes exact F1 = 0.5000');
is($h_res->{mean_tp_iou}, 1, 'Computes exact IoU = 1.0 on identical box');

# 7. CLI smoke test
my $dir = tempdir(CLEANUP => 1);
my $f1 = File::Spec->catfile($dir, 'gt.txt');
my $f2 = File::Spec->catfile($dir, 'hyp.txt');
open my $fh1, '>:encoding(UTF-8)', $f1 or die $!; print {$fh1} "Hello OCR World"; close $fh1;
open my $fh2, '>:encoding(UTF-8)', $f2 or die $!; print {$fh2} "Hello 0CR World"; close $fh2;

my $cli = File::Spec->catfile('bin', 'ocr-benchmark');
my $cli_out = `"$^X" -Ilib "$cli" "$f1" "$f2"`;
like($cli_out, qr/Character Error Rate \(CER\):/, 'CLI outputs formatted CER/WER summary');

done_testing();
