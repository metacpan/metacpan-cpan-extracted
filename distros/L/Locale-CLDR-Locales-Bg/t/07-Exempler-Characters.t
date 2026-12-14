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

my $locale = Locale::CLDR->new('bg');

if ($^V lt v5.18.0) {
	dies_ok {$locale->is_exemplar_character("а")} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {!$locale->is_exemplar_character('@')} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {$locale->is_exemplar_character('auxiliary', "ѐ")} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {!$locale->is_exemplar_character('auxiliary','@')} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {$locale->is_exemplar_character('punctuation', "!")} "Can't call is_exemplar_character() with a Perl version less than 5.18";
	dies_ok {!$locale->is_exemplar_character('punctuation', 'a')} "Can't call is_exemplar_character() with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters()} "Can't call exemplar_characters() with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters('auxiliary')} "Can't call exemplar_characters('auxiliary') with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters('punctuation')} "Can't call exemplar_characters('punctuation') with a Perl version less than 5.18";
    dies_ok {$locale->exemplar_characters('numbers')} "Can't call exemplar_characters('numbers') with a Perl version less than 5.18";
    is_deeply $locale->exemplar_characters('index'), ['А', 'Б', 'В', 'Г', 'Д', 'Е', 'Ж', 'З', 'И', 'Й', 'К', 'Л', 'М', 'Н', 'О', 'П', 'Р', 'С', 'Т', 'У', 'Ф', 'Х', 'Ц', 'Ч', 'Ш', 'Щ', 'Ю', 'Я'], "All exemplar_characters('index')";
}
else {
	ok($locale->is_exemplar_character("а"), 'Is Exemplar Character');
	ok(!$locale->is_exemplar_character('@'), 'Is not Exemplar Character');
	ok($locale->is_exemplar_character('auxiliary', "ѐ"), 'Is Auxiliary Exemplar Character');
	ok(!$locale->is_exemplar_character('auxiliary','@'), 'Is not Auxiliary Exemplar Character');
	ok($locale->is_exemplar_character('punctuation', "!"), 'Is Punctuation Exemplar Character');
	ok(!$locale->is_exemplar_character('punctuation', 'a'), 'Is not Punctuation Exemplar Character');
    is_deeply $locale->exemplar_characters(), ['а', 'б', 'в', 'г', 'д', 'е', 'ж', 'з', 'и', 'й', 'к', 'л', 'м', 'н', 'о', 'п', 'р', 'с', 'т', 'у', 'ф', 'х', 'ц', 'ч', 'ш', 'щ', 'ъ', 'ь', 'ю', 'я'], "All exemplar_characters()";
    is_deeply $locale->exemplar_characters('auxiliary'), ['{', '}', '̀', 'а', 'о', 'у', 'ъ', 'ы', 'э', 'ю', 'я', 'ѐ', 'ё', 'ѝ', 'ѣ', 'ѫ'], "All exemplar_characters('auxiliary')";
    is_deeply $locale->exemplar_characters('punctuation'), ['!', '"', '\'', '(', ')', '*', ',', '-', '.', '/', ':', ';', '?', '@', '[', ']', '§', '‐', '‑', '–', '—', '‘', '‚', '“', '„', '…', '″', '№'], "All exemplar_characters('punctuation')";
    is_deeply $locale->exemplar_characters('numbers'), ['%', '+', ',', '-', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', ' ', '‑', '‰'], "Can't call exemplar_characters('numbers')";
    is_deeply $locale->exemplar_characters('index'), ['А', 'Б', 'В', 'Г', 'Д', 'Е', 'Ж', 'З', 'И', 'Й', 'К', 'Л', 'М', 'Н', 'О', 'П', 'Р', 'С', 'Т', 'У', 'Ф', 'Х', 'Ц', 'Ч', 'Ш', 'Щ', 'Ю', 'Я'], "All exemplar_characters('index')";
}
is("@{$locale->index_characters()}", 'А Б В Г Д Е Ж З И Й К Л М Н О П Р С Т У Ф Х Ц Ч Ш Щ Ю Я', 'Index Characters');
