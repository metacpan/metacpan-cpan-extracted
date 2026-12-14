#!/usr/bin/perl
# Do not normalise this test file. It has deliberately unnormalised characters in it.
use v5.10;
use strict;
use warnings;
use utf8;
use if $^V ge v5.12.0, feature => 'unicode_strings';

use Test::More tests => 13;
use Test::Exception;

use ok 'Locale::CLDR';

my $locale = Locale::CLDR->new('cs');

if ($^V lt v5.18.0) {
	dies_ok {$locale->is_exemplar_character("A")} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {!$locale->is_exemplar_character('@')} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {$locale->is_exemplar_character('auxiliary', "\N{U+00EA}")} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {!$locale->is_exemplar_character('auxiliary','@')} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {$locale->is_exemplar_character('punctuation', "!")} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {!$locale->is_exemplar_character('punctuation', 'a')} "Can't call is_exemplar_character() with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters()} "Can't call exemplar_characters() with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters('auxiliary')} "Can't call exemplar_characters('auxiliary') with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters('punctuation')} "Can't call exemplar_characters('punctuation') with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters('numbers')} "Can't call exemplar_characters('numbers') with a Perl version less than 5.18";
    is_deeply $locale->exemplar_characters('index'), ['A', 'B', 'C', 'Č', 'D', 'E', 'F', 'G', 'H', '{CH}', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P', 'Q', 'R', 'Ř', 'S', 'Š', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'Ž'], "All exemplar_characters('index')";
}
else {
	ok($locale->is_exemplar_character("A"), 'Is Exemplar Character');
	ok(!$locale->is_exemplar_character('@'), 'Is not Exemplar Character');
	ok($locale->is_exemplar_character('auxiliary', "\N{U+00EA}"), 'Is Auxiliary Exemplar Character');
	ok(!$locale->is_exemplar_character('auxiliary','@'), 'Is not Auxiliary Exemplar Character');
	ok($locale->is_exemplar_character('punctuation', "!"), 'Is Punctuation Exemplar Character');
	ok(!$locale->is_exemplar_character('punctuation', 'a'), 'Is not Punctuation Exemplar Character');
    is_deeply $locale->exemplar_characters(), ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n', 'o', 'p', 'q', 'r', 's', 't', 'u', 'v', 'w', 'x', 'y', 'z', '{', '}', 'á', 'é', 'í', 'ó', 'ú', 'ý', 'č', 'ď', 'ě', 'ň', 'ř', 'š', 'ť', 'ů', 'ž'], "All exemplar_characters()";
    is_deeply $locale->exemplar_characters('auxiliary'), ['à', 'â', 'ã', 'ä', 'å', 'æ', 'ç', 'è', 'ê', 'ë', 'ì', 'î', 'ï', 'ñ', 'ò', 'ô', 'ö', 'ø', 'ù', 'û', 'ü', 'ÿ', 'ā', 'ă', 'ē', 'ĕ', 'ī', 'ĭ', 'ľ', 'ł', 'ō', 'ŏ', 'œ', 'ŕ', 'ū', 'ŭ'], "All exemplar_characters('auxiliary')";
    is_deeply $locale->exemplar_characters('punctuation'), ['!', '&', '(', ')', '*', ',', '-', '.', '/', ':', ';', '?', '@', '[', ']', '§', '‐', '‑', '–', '‘', '‚', '“', '„', '…'], "All exemplar_characters('punctuation')";
    is_deeply $locale->exemplar_characters('numbers'), ['%', '+', ',', '-', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', ' ', '‑', '‰'], "All exemplar_characters('numbers')";
    is_deeply $locale->exemplar_characters('index'), ['A', 'B', 'C', 'Č', 'D', 'E', 'F', 'G', 'H', '{CH}', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P', 'Q', 'R', 'Ř', 'S', 'Š', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'Ž'], "All exemplar_characters('index')";
}
is("@{$locale->index_characters()}", 'A B C Č D E F G H {CH} I J K L M N O P Q R Ř S Š T U V W X Y Z Ž', 'Index Characters');
