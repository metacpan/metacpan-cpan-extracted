use strict;
use warnings;
use utf8;
use Test::More;

use Lingua::RU::WER qw(:all);

my $builder = Test::More->builder;
binmode $builder->output,         ':encoding(UTF-8)';
binmode $builder->failure_output, ':encoding(UTF-8)';
binmode $builder->todo_output,    ':encoding(UTF-8)';

sub near { abs($_[0] - $_[1]) < 1e-12 }

subtest 'identical texts give zero' => sub {
    my $r = score('Мама мыла раму.', 'мама мыла раму');
    is $r->{wer}, 0;
    is $r->{cer}, 0;
};

subtest 'one substitution out of three words' => sub {
    my $r = score('мама мыла раму', 'мама мыла рамы');
    is $r->{s}, 1;
    is $r->{n}, 3;
    ok near($r->{wer}, 1 / 3);
    ok near($r->{cer}, 1 / 14);
    is_deeply $r->{pairs}, [['раму → рамы', 1]];
};

subtest 'deletion, insertion, and the tie rule' => sub {
    my $d = score('я пришёл домой поздно', 'я пришёл поздно');
    is_deeply [@$d{qw(s d i)}], [0, 1, 0];
    is $d->{wer}, 0.25;
    my $i = score('я пришёл поздно', 'я пришёл очень поздно');
    is_deeply [@$i{qw(s d i)}], [0, 0, 1];
    # equal cost: «домой поздно» → «поздно вечером» is two substitutions
    my $t = score('я пришёл домой поздно', 'я пришёл поздно вечером');
    is_deeply [@$t{qw(s d i)}], [2, 0, 0];
};

subtest 'yo, timecodes and speakers' => sub {
    is_deeply [normalize('[00:00:03] Спикер 1: Всё ещё здесь!')], ['все', 'еще', 'здесь'];
    is_deeply [normalize('Всё', { yo => 0 })], ['всё'];
    is_deeply [normalize("Ольга: добрый день\nОльга: начнём")], ['добрый', 'день', 'начнем'];
    is_deeply [normalize('Ольга: добрый день')], ['ольга', 'добрый', 'день'];
};

subtest 'SRT subtitles' => sub {
    my $srt = "1\n00:00:01,000 --> 00:00:02,500\nПервая реплика.\n\n2\n00:00:03,000 --> 00:00:04,000\nВторая.";
    is_deeply [normalize($srt)], ['первая', 'реплика', 'вторая'];
};

subtest 'notes in brackets and hesitations' => sub {
    is_deeply [normalize('ну [неразборчиво] эм да')], ['ну', 'эм', 'да'];
    is_deeply [normalize('ну [неразборчиво] эм да', { hes => 1 })], ['ну', 'да'];
    is_deeply [normalize('кто-нибудь', { hyphen => 1 })], ['кто', 'нибудь'];
    is_deeply [normalize('кто-нибудь')], ['кто-нибудь'];
};

subtest 'numbers are not spelled out' => sub {
    my $r = score('двадцать пять рублей', '25 рублей');
    is_deeply [@$r{qw(s d i)}], [1, 1, 0];
};

subtest 'report in Russian' => sub {
    my $r = score('мама мыла раму', 'мама мыла рамы');
    is report($r), 'WER 33,3 % (1 из 3 слов эталона: замен 1, пропусков 0, лишних слов 0). CER 7,1 %.';
    is percent(0.125), '12,5 %';
    is percent(undef), '—';
    is $Lingua::RU::WER::DEFAULTS{hes}, 0;
    my $one = score(join(' ', ('слово') x 21), join(' ', ('слово') x 20));
    like report($one), qr/из 21 слова эталона/;
};

subtest 'empty reference and the alignment limit' => sub {
    my $r = score('', 'что-то');
    is $r->{wer}, undef;
    is report($r), '';
    local $Lingua::RU::WER::WORD_LIMIT = 10;
    my $l = score('раз два три четыре', 'раз два три четыре');
    ok $l->{too_long};
    is $l->{wer}, undef;
};

subtest 'approximate CER on long texts' => sub {
    local $Lingua::RU::WER::CHAR_LIMIT = 10;
    my $r = score('мама мыла раму', 'мама мыла рамы');
    is $r->{cer_approx}, 1;
    ok near($r->{cer}, 1 / 14);
};

subtest 'ops and char_distance' => sub {
    # same backtrace as the JavaScript version: the extra word is placed before the substitution
    is_deeply align(['а', 'б'], ['а', 'в', 'г']), [['=', 'а', 'а'], ['i', '', 'в'], ['s', 'б', 'г']];
    is char_distance('рама', 'рамы'), 1;
    is char_distance('', 'abc'), 3;
};

done_testing;
