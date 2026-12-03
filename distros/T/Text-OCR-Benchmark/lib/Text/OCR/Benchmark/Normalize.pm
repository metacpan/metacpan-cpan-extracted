package Text::OCR::Benchmark::Normalize;

use 5.014;
use strict;
use warnings;
use utf8;

our $VERSION = '1.00';

sub normalize {
    my ($class, $text, %opts) = @_;
    return '' unless defined $text;

    my $out = $text;

    # Strip UTF-8 BOM & zero-width formatting marks common in OCR engines
    $out =~ s/\x{FEFF}//g;
    $out =~ s/[\x{200B}-\x{200F}\x{202A}-\x{202E}]//g;

    # Expand common typographic ligatures produced by PDF/OCR extractors
    $out =~ s/\x{FB00}/ff/g;
    $out =~ s/\x{FB01}/fi/g;
    $out =~ s/\x{FB02}/fl/g;
    $out =~ s/\x{FB03}/ffi/g;
    $out =~ s/\x{FB04}/ffl/g;

    # Strip Arabic Tatweel (Kashida U+0640)
    $out =~ s/\x{0640}//g;

    if ($opts{strip_arabic_diac}) {
        # Arabic tashkeel / harakat U+064B..U+065F and superscript alef U+0670
        $out =~ s/[\x{064B}-\x{065F}\x{0670}]//g;
    }

    if ($opts{unify_arabic_alef}) {
        # Normalize أ إ آ ٱ -> ا and ى -> ي and ة -> ه if requested
        $out =~ s/[\x{0622}\x{0623}\x{0625}\x{0671}]/\x{0627}/g;
        $out =~ s/\x{0649}/\x{064A}/g;
    }

    if ($opts{normalize_digits}) {
        # Eastern Arabic-Indic (U+0660..U+0669) & Extended (U+06F0..U+06F9) -> ASCII 0-9
        $out =~ tr/\x{0660}-\x{0669}/0-9/;
        $out =~ tr/\x{06F0}-\x{06F9}/0-9/;
    }

    if ($opts{case_insensitive}) {
        $out = lc($out);
    }

    if ($opts{collapse_spaces} // 1) {
        $out =~ s/\s+/ /gu;
        $out =~ s/^\s+|\s+$//gu;
    }

    return $out;
}

1;

__END__

=encoding utf8

=head1 NAME

Text::OCR::Benchmark::Normalize - Unicode, Latin ligature, and Arabic script canonicalizer for OCR evaluation

=head1 SYNOPSIS

    use Text::OCR::Benchmark::Normalize;

    my $clean = Text::OCR::Benchmark::Normalize->normalize(
        $raw_ocr_output,
        strip_arabic_diac => 1,
        unify_arabic_alef => 1,
        normalize_digits  => 1,
    );

=head1 DESCRIPTION

Normalizes non-semantic typographic variations (Unicode ligatures, zero-width control
characters, Arabic kashida/tatweel, optional diacritics, and Indic numerals) prior to
computing CER and WER metrics.

=cut
