package Lingua::RU::WER;

use 5.010;
use strict;
use warnings;
use utf8;

use Carp qw(croak);
use Exporter 'import';
use POSIX ();

our $VERSION = '0.01';

our @EXPORT_OK = qw(score report normalize strip_markup align char_distance percent);
our %EXPORT_TAGS = (all => \@EXPORT_OK);

our %DEFAULTS = (lower => 1, punct => 1, yo => 1, markup => 1, notes => 1, hes => 0, hyphen => 0);

our $WORD_LIMIT = 25_000_000;
our $CHAR_LIMIT = 120_000_000;

my $LET = 'A-Za-zА-Яа-яЁё';
my $TCP = '(?:[0-9]{1,2}:)?[0-9]{1,2}:[0-9]{2}(?:[.,][0-9]{1,3})?';
my $TCR = $TCP . '(?:\s*(?:-->|[-–—])\s*' . $TCP . ')?';
my $NAME = '[' . $LET . '][0-9' . $LET . '.\-]*(?:[ \t]+[0-9' . $LET . '][0-9' . $LET . '.\-]*){0,2}';

my $TC_BR    = qr/\[$TCR\]|\($TCR\)/;
my $TC_LEAD  = qr/^[ \t]*$TCR(?=\s|$|:)[ \t]*:?/m;
my $TC_SRT   = qr/$TCP\s*-->\s*$TCP/;
my $LABEL    = qr/^[ \t]*($NAME)[ \t]*:(?=\s|$)/;
my $LABEL_TC = qr/^[ \t]*($NAME)[ \t]+$TCR[ \t]*:?[ \t]*$/;
my $GENERIC  = qr/^(?:спикер|говорящий|говорящая|диктор|собеседник|собеседница|участник|участница|интервьюер|респондент|ведущий|ведущая|гость|модератор|журналист|эксперт|speaker|spk)(?:[ _#№-]*(?:[0-9]{1,3}|[A-ZА-Я]))?$/i;
my $NOTES    = qr/\[[^\]\n]{1,80}\]|\([^)\n]{1,80}\)/;
my $HES      = qr/^(?:э+(?:-э+)*|э+м+(?:-м+)*|м{2,}|м+(?:-м+)+|х+м+|г+м+)$/;

# Timecodes, SRT numbering and speaker labels. A plain name counts as a label only when it opens
# at least two lines; generic labels («Спикер 1», «Ведущий») count at once.
sub strip_markup {
    my ($text) = @_;
    my $t = defined $text ? "$text" : '';
    $t =~ s/$TC_BR/ /g;
    my $srt = index($t, '-->') >= 0;
    $t =~ s/$TC_SRT/ /g;
    my @lines = split /\n/, $t, -1;
    s/$TC_LEAD//g for @lines;
    if ($srt) {
        for (@lines) { $_ = '' if /^\s*[0-9]{1,5}\s*$/ }
    }
    my %count;
    for my $l (@lines) {
        if ($l =~ $LABEL_TC or $l =~ $LABEL) { $count{ lc $1 }++ }
    }
    my $is_label = sub {
        my $name = shift;
        (my $trimmed = $name) =~ s/^\s+|\s+$//g;
        return $trimmed =~ $GENERIC || ($count{ lc $name } // 0) >= 2;
    };
    my @out;
    for my $l (@lines) {
        if ($l =~ $LABEL_TC) {
            my $name = $1;
            push @out, $is_label->($name) ? '' : $l;
        }
        elsif ($l =~ $LABEL) {
            my ($name, $end) = ($1, $+[0]);
            push @out, $is_label->($name) ? substr($l, $end) : $l;
        }
        else {
            push @out, $l;
        }
    }
    return join "\n", @out;
}

sub _with_defaults {
    my ($o) = @_;
    $o //= {};
    croak 'options must be a hash reference' unless ref $o eq 'HASH';
    return { map { $_ => (defined $o->{$_} ? ($o->{$_} ? 1 : 0) : $DEFAULTS{$_}) } keys %DEFAULTS };
}

sub _normalize {
    my ($text, $o) = @_;
    my $t = defined $text ? "$text" : '';
    $t =~ s/\r\n?/\n/g;
    $t = strip_markup($t) if $o->{markup};
    $t =~ s/$NOTES/ /g if $o->{notes};
    $t =~ tr/ёЁ/еЕ/ if $o->{yo};
    $t = lc $t if $o->{lower};
    $t =~ s/[’ʼ`]/'/g;
    if ($o->{punct}) {
        $t =~ s/[^0-9$LET'\-\s]/ /g;
        $t =~ s/(^|[^0-9$LET])['\-]+/$1 /g;
        $t =~ s/['\-]+(?=[^0-9$LET]|$)/ /g;
    }
    $t =~ s/-/ /g if $o->{hyphen};
    my @words = grep { length } split /\s+/, $t;
    @words = grep { lc($_) !~ $HES } @words if $o->{hes};
    return @words;
}

sub normalize {
    my ($text, $options) = @_;
    return _normalize($text, _with_defaults($options));
}

# Word-level Levenshtein with a backtrace. Ties prefer a match or substitution, then a deletion.
sub align {
    my ($ref, $hyp) = @_;
    my ($n, $m) = (scalar @$ref, scalar @$hyp);
    my $w = $m + 1;
    return undef if ($n + 1) * $w > $WORD_LIMIT;
    my $bt = "\0" x (($n + 1) * $w);
    my $prev = [0 .. $m];
    my $cur  = [];
    vec($bt, $_, 8) = 2 for 0 .. $m;
    for my $i (1 .. $n) {
        $cur->[0] = $i;
        vec($bt, $i * $w, 8) = 1;
        my $ai = $ref->[$i - 1];
        for my $j (1 .. $m) {
            my $d = $prev->[$j - 1] + ($ai eq $hyp->[$j - 1] ? 0 : 1);
            my $u = $prev->[$j] + 1;
            my $l = $cur->[$j - 1] + 1;
            if ($d <= $u && $d <= $l) { $cur->[$j] = $d }
            elsif ($u <= $l)          { $cur->[$j] = $u; vec($bt, $i * $w + $j, 8) = 1 }
            else                      { $cur->[$j] = $l; vec($bt, $i * $w + $j, 8) = 2 }
        }
        ($prev, $cur) = ($cur, $prev);
    }
    my @ops;
    my ($i, $j) = ($n, $m);
    while ($i > 0 || $j > 0) {
        my $k = vec($bt, $i * $w + $j, 8);
        if ($i > 0 && $j > 0 && $k == 0) {
            push @ops, [$ref->[$i - 1] eq $hyp->[$j - 1] ? '=' : 's', $ref->[$i - 1], $hyp->[$j - 1]];
            $i--;
            $j--;
        }
        elsif ($i > 0 && ($k == 1 || $j == 0)) {
            push @ops, ['d', $ref->[$i - 1], ''];
            $i--;
        }
        else {
            push @ops, ['i', '', $hyp->[$j - 1]];
            $j--;
        }
    }
    return [reverse @ops];
}

sub char_distance {
    my ($x, $y) = @_;
    my ($n, $m) = (length $x, length $y);
    return $m unless $n;
    return $n unless $m;
    my @x = unpack 'W*', $x;
    my @y = unpack 'W*', $y;
    my $prev = [0 .. $m];
    my $cur  = [];
    for my $i (1 .. $n) {
        $cur->[0] = $i;
        my $c = $x[$i - 1];
        for my $j (1 .. $m) {
            my $d = $prev->[$j - 1] + ($c == $y[$j - 1] ? 0 : 1);
            my $u = $prev->[$j] + 1;
            my $l = $cur->[$j - 1] + 1;
            $cur->[$j] = $d < $u ? ($d < $l ? $d : $l) : ($u < $l ? $u : $l);
        }
        ($prev, $cur) = ($cur, $prev);
    }
    return $prev->[$m];
}

sub score {
    my ($reference, $hypothesis, $options) = @_;
    my $o = _with_defaults($options);
    my @ref = _normalize($reference, $o);
    my @hyp = _normalize($hypothesis, $o);
    my %r = (n => scalar @ref, m => scalar @hyp, s => 0, d => 0, i => 0, h => 0,
             ops => undef, wer => undef, cer => undef, cer_approx => 0, pairs => []);
    return \%r unless @ref;
    my $ops = align(\@ref, \@hyp);
    unless ($ops) {
        $r{too_long} = 1;
        return \%r;
    }
    $r{ops} = $ops;
    my %pairs;
    for my $op (@$ops) {
        my $k = $op->[0];
        if    ($k eq '=') { $r{h}++ }
        elsif ($k eq 's') { $r{s}++; $pairs{"$op->[1] → $op->[2]"}++ }
        elsif ($k eq 'd') { $r{d}++ }
        else              { $r{i}++ }
    }
    $r{wer} = ($r{s} + $r{d} + $r{i}) / $r{n};
    my $x = join ' ', @ref;
    my $y = join ' ', @hyp;
    if ((length($x) + 1) * (length($y) + 1) <= $CHAR_LIMIT) {
        $r{cer} = char_distance($x, $y) / length $x;
    }
    else {
        my $e = 0;
        for my $op (@$ops) {
            if    ($op->[0] eq 's') { $e += char_distance($op->[1], $op->[2]) }
            elsif ($op->[0] eq 'd') { $e += length($op->[1]) + 1 }
            elsif ($op->[0] eq 'i') { $e += length($op->[2]) + 1 }
        }
        $r{cer} = $e / length $x;
        $r{cer_approx} = 1;
    }
    my @pairs = sort { $b->[1] <=> $a->[1] || $a->[0] cmp $b->[0] } map { [$_, $pairs{$_}] } keys %pairs;
    splice @pairs, 10 if @pairs > 10;
    $r{pairs} = \@pairs;
    return \%r;
}

sub percent {
    my ($v) = @_;
    return '—' unless defined $v;
    my $x = POSIX::floor($v * 1000 + 0.5) / 10;
    (my $s = "$x") =~ tr/./,/;
    return "$s %";
}

# «из 1 слова», «из 2 слов», «из 21 слова»: after «из» the noun is genitive.
sub _words {
    my ($n) = @_;
    return $n % 10 == 1 && $n % 100 != 11 ? 'слова' : 'слов';
}

sub report {
    my ($r) = @_;
    return '' unless defined $r->{wer};
    my $err = $r->{s} + $r->{d} + $r->{i};
    return 'WER ' . percent($r->{wer}) . " ($err из $r->{n} " . _words($r->{n}) . ' эталона: замен ' . $r->{s}
        . ', пропусков ' . $r->{d} . ', лишних слов ' . $r->{i} . '). CER ' . ($r->{cer_approx} ? '≈' : '')
        . percent($r->{cer}) . '.';
}

1;

__END__

=encoding UTF-8

=head1 NAME

Lingua::RU::WER - word and character error rate (WER, CER) for Russian speech transcripts

=head1 SYNOPSIS

    use utf8;
    use Lingua::RU::WER qw(score report);
    binmode STDOUT, ':encoding(UTF-8)';

    my $r = score('Мама мыла раму.', 'мама мыла рамы');
    print report($r), "\n";
    # WER 33,3 % (1 из 3 слов эталона: замен 1, пропусков 0, лишних слов 0). CER 7,1 %.

    printf "%.4f %.4f\n", $r->{wer}, $r->{cer};    # 0.3333 0.0714
    print "$_->[1]x $_->[0]\n" for @{ $r->{pairs} }; # 1x раму → рамы

From the shell:

    wer-cer-ru etalon.txt raspoznano.txt
    wer-cer-ru etalon.txt raspoznano.txt --json --drop-hes

=head1 DESCRIPTION

Модуль нужен тем, кто проверяет качество распознавания русской речи. Берутся два текста:
эталон, который человек вычитал по записи, и то, что выдала система распознавания.
Lingua::RU::WER выравнивает их по словам (обычный Левенштейн с обратным ходом) и считает WER и
CER, а заодно показывает, какие слова заменены, какие пропущены и какие появились лишние.

Зависимостей вне стандартной поставки Perl нет. Логика перенесена из JavaScript-пакета
C<@petrov-andrey/wer-cer-ru> на npm без изменений, и на одних и тех же файлах обе версии
выдают одни и те же цифры. Я прогнал их на 129 парах текстов с субтитрами SRT, подписями
спикеров и разными настройками: слова после нормализации, выравнивание и отчёт совпали везде.

Функции ждут строки символов, а не байтов. Файл в UTF-8 читается так:
C<< open my $fh, '<:encoding(UTF-8)', $path >>. Утилита C<wer-cer-ru> раскодирует файлы сама и
выбрасывает BOM, если он есть.

=head1 NORMALIZATION

Если сравнивать тексты как есть, WER будет мерить оформление: точка, заглавная буква или «ё»
вместо «е» превратят верно распознанное слово в замену. Поэтому перед выравниванием оба текста
проходят одинаковую чистку. Каждую функцию можно позвать с хешем настроек; ключ, которого в
хеше нет, получает значение по умолчанию (оно указано в скобках).

=over 4

=item lower (1)

Регистр не важен: «Москва» и «москва» считаются одним словом.

=item punct (1)

Знаки препинания превращаются в пробелы. Апостроф и дефис между буквами остаются на месте, так
что «из-за» не разваливается на части.

=item yo (1)

«ё» и «е» считаются одной буквой, потому что расшифровщики ставят «ё» как придётся.

=item markup (1)

Из текста уходят таймкоды (C<[00:01:15]>, C<00:01:15,200 --E<gt> 00:01:17,000>), номера реплик
SRT и подписи говорящих вроде «Спикер 2:» или «Интервьюер:». С обычным именем модуль
осторожнее: «Ольга:» считается подписью только тогда, когда с неё начинаются хотя бы две строки.

=item notes (1)

Пометки расшифровщика в скобках, например C<[неразборчиво]> или C<(смех)>, вырезаются. Скобки
длиннее 80 знаков остаются: это уже не пометка, а часть текста.

=item hes (0)

Вырезает заминки «э», «эм», «ммм», «хм», «гм». По умолчанию выключено. Одни системы
распознавания такие звуки записывают, другие нет, и считать ли их ошибкой, решает тот, кто
сравнивает.

=item hyphen (0)

Делит слова по дефису, и «кто-нибудь» становится двумя словами.

=back

Числа к словам не приводятся. «Двадцать пять» в эталоне против «25» в расшифровке дадут одну
замену и один пропуск, и об этом стоит помнить, если в записи много цифр.

=head1 FUNCTIONS

Ничего не экспортируется по умолчанию. Нужные имена перечисляют в C<use> либо берут все
сразу через тег C<:all>.

=head2 score($reference, $hypothesis, \%options)

Сравнивает эталон с расшифровкой и возвращает ссылку на хеш:

=over 4

=item n, m

Число слов в эталоне и в расшифровке после нормализации.

=item s, d, i, h

Замены, пропуски, вставки и совпадения.

=item wer

Доля ошибок по словам: C<(s + d + i) / n>. Значение может быть больше 1, если в расшифровке
много лишних слов. Для пустого эталона C<wer> равен C<undef>.

=item cer

Доля ошибок по буквам. Её считают по строкам, где слова после нормализации соединены
пробелом.

=item cer_approx

Флаг приближённого CER. Для очень длинных текстов CER складывается из расхождений внутри
выровненных пар слов, и тогда флаг равен 1.

=item ops

Выравнивание: массив троек C<[$op, $ref_word, $hyp_word]>. Операция C<=> означает совпадение,
C<s> замену, C<d> пропуск, C<i> вставку.

=item pairs

До десяти самых частых замен вида C<[ 'раму → рамы', 1 ]>, по убыванию частоты.

=item too_long

Флаг, что тексты не поместились в лимит выравнивания (см. L</LIMITS>). Тогда C<wer> и C<cer>
не заполнены.

=back

=head2 report($result)

Строка-сводка по-русски, как в L</SYNOPSIS>. Для пустого эталона возвращает пустую строку.

=head2 normalize($text, \%options)

Список слов после нормализации. Полезна, чтобы увидеть, что именно попадёт в подсчёт.

=head2 strip_markup($text)

Убирает из текста таймкоды, номера SRT и подписи говорящих, остальное не трогает.

=head2 align(\@reference_words, \@hypothesis_words)

Выравнивание двух списков слов, формат как у C<ops>. Возвращает C<undef>, если списки длиннее
лимита.

=head2 char_distance($x, $y)

Расстояние Левенштейна между двумя строками в символах.

=head2 percent($fraction)

Доля в процентах с одним знаком после запятой: C<percent(0.125)> возвращает C<12,5 %>.

=head1 COMMAND LINE

    wer-cer-ru <etalon.txt> <raspoznano.txt> [--json] [--ops]
               [--keep-case] [--keep-punct] [--keep-yo] [--keep-markup] [--keep-notes]
               [--drop-hes] [--split-hyphen]

Файлы читаются в UTF-8. Ключ C<--json> печатает те же поля, что у C<score>, с именами из
JavaScript-версии: C<wer>, C<cer>, C<substitutions>, C<deletions>, C<insertions> и другие. Ключ
C<--ops> добавляет выравнивание по словам, где замена выглядит как C<[раму→рамы]>, пропуск как
C<[-слово]>, вставка как C<[+слово]>. Остальные ключи отключают шаги нормализации или включают
выключенные по умолчанию. Код выхода 1 означает, что в эталоне не осталось слов или тексты
слишком длинные.

=head1 LIMITS

Для обратного хода выравнивание держит в памяти таблицу на (n + 1) * (m + 1) байт. Предел
C<$Lingua::RU::WER::WORD_LIMIT> равен 25 миллионам ячеек, это примерно 5000 слов на 5000, и
запись длиннее придётся резать на куски. Точный CER считается, пока произведение длин строк не
превышает C<$Lingua::RU::WER::CHAR_LIMIT> (120 миллионов), а дальше модуль переходит на
приближённую оценку. Perl здесь заметно медленнее JavaScript: в моих замерах 9 миллионов ячеек
CER заняли 1,6 секунды, так что у верхней границы придётся подождать около полуминуты.

=head1 WHERE THE TEXTS COME FROM

Эталон делает человек: слушает кусок записи и печатает его слово в слово, со всеми повторами и
оговорками. Второй текст берут у системы распознавания. Например, AudioVText распознаёт речь на
99 языках, а русский для AudioVText основной. Для сравнения нужна именно дословная
расшифровка. Краткий L<пересказ видео|https://audiovtext.com/pereskaz-video/> передаёт смысл
ролика другими словами, поэтому почти все слова эталона ушли бы в пропуски и замены.

Две системы распознавания честно сравнивать только на одной и той же записи и с одинаковыми
настройками нормализации. Иначе разница в цифрах покажет разницу в правилах подсчёта, а не в
качестве.

=head1 SEE ALSO

L<Text::Levenshtein>, L<Text::WagnerFischer> - общие расстояния редактирования без
нормализации под русский текст.

JavaScript-версия: L<https://www.npmjs.com/package/@petrov-andrey/wer-cer-ru>. Исходный код,
включая порт на Clojure: L<https://codeberg.org/apetrov/wer-cer-ru>.

=head1 AUTHOR

Andrey Petrov (APETROV)

=head1 LICENSE

Copyright (c) 2026 Andrey Petrov.

This library is free software under the MIT License. The full text is in the F<LICENSE> file of
this distribution.

=cut
