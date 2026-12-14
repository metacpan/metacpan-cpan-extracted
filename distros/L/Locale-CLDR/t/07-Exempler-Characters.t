#!/usr/bin/perl
# Do not normalise this test file. It has deliberately unnormalised characters in it.
use v5.10;
use strict;
use warnings;
use utf8;
use if $^V ge v5.12.0, feature => 'unicode_strings';

use Test::More tests => 14;
use Test::Exception;

use ok 'Locale::CLDR';

my $locale = Locale::CLDR->new('en');

if ($^V lt v5.18.0) {
	dies_ok {$locale->is_exemplar_character("A")} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {!$locale->is_exemplar_character('@')} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {$locale->is_exemplar_character('auxiliary', "\N{U+00EA}")} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {!$locale->is_exemplar_character('auxiliary','@')} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {$locale->is_exemplar_character('punctuation', "!")} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {!$locale->is_exemplar_character('punctuation', 'a')} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {$locale->is_exemplar_character('numbers', ' ')} "Can't call is_exemplar_character() with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters()} "Can't call exemplar_characters() with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters('auxiliary')} "Can't call exemplar_characters('auxiliary') with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters('punctuation')} "Can't call exemplar_characters('punctuation') with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters('numbers')} "Can't call exemplar_characters('numbers') with a Perl version less than 5.18";
    is_deeply $locale->exemplar_characters('index'), ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z'], "All exemplar_characters('index')";
}
else {
	ok($locale->is_exemplar_character("A"), 'Is Exemplar Character');
	ok(!$locale->is_exemplar_character('@'), 'Is not Exemplar Character');
	ok($locale->is_exemplar_character('auxiliary', "\N{U+00EA}"), 'Is Auxiliary Exemplar Character');
	ok(!$locale->is_exemplar_character('auxiliary','@'), 'Is not Auxiliary Exemplar Character');
	ok($locale->is_exemplar_character('punctuation', "!"), 'Is Punctuation Exemplar Character');
	ok(!$locale->is_exemplar_character('punctuation', 'a'), 'Is not Punctuation Exemplar Character');
	TODO: {
		local $TODO = 'Getting spaces left in character classes';
		ok(!$locale->is_exemplar_character('numbers', ' '));
	}
    
    is_deeply $locale->exemplar_characters(), ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n', 'o', 'p', 'q', 'r', 's', 't', 'u', 'v', 'w', 'x', 'y', 'z'], "All exemplar_characters()";
    is_deeply $locale->exemplar_characters('auxiliary'), ['à', 'á', 'â', 'ã', 'ä', 'å', 'æ', 'ç', 'è', 'é', 'ê', 'ë', 'ì', 'í', 'î', 'ï', 'ñ', 'ò', 'ó', 'ô', 'ö', 'ø', 'ù', 'ú', 'û', 'ü', 'ÿ', 'ā', 'ă', 'ē', 'ĕ', 'ī', 'ĭ', 'ō', 'ŏ', 'œ', 'ū', 'ŭ'], "All exemplar_characters('auxiliary')";
    is_deeply $locale->exemplar_characters('punctuation'), ['!', '"', '#', '&', '\'', '(', ')', '*', ',', '-', '.', '/', ':', ';', '?', '@', '[', ']', '§', '‐', '‑', '–', '—', '‘', '’', '“', '”', '†', '‡', '…', '′', '″'], "All exemplar_characters('punctuation')";
    is_deeply $locale->exemplar_characters('numbers'), ['%', '+', ',', '-', '.', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', '‑', '‰'], "Can't call exemplar_characters('numbers')";
    is_deeply $locale->exemplar_characters('index'), ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z'], "All exemplar_characters('index')";
}
is("@{$locale->index_characters()}", 'A B C D E F G H I J K L M N O P Q R S T U V W X Y Z', 'Index Characters');
