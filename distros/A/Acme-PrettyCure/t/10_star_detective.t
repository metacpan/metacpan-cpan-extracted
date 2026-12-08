use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($anna, $mikuru, $kurea, $ruruka) = Acme::PrettyCure->girls('StarDetective');

isa_ok $anna,   'Acme::PrettyCure::Girl::CureAnswer';
isa_ok $mikuru, 'Acme::PrettyCure::Girl::CureMystic';
isa_ok $kurea,  'Acme::PrettyCure::Girl::CureEclair';
isa_ok $ruruka, 'Acme::PrettyCure::Girl::CureArcana';

is_output sub { $anna->transform($mikuru, $kurea, $ruruka); }, <<EOS, '変身時の台詞';
オープン! ジュエルキュアウォッチ!
プリキュア! ウェイクアップタイム!
どんな謎でもはなまる解決! 名探偵キュアアンサー
オープン! ジュエルキュアウォッチ!
プリキュア! ウェイクアップタイム!
重ねた推理で笑顔でジャンプ! 名探偵キュアミスティック
オープン! トップオブリリーフレグランス!
プリキュア! ウェイクアップタイム!
解き放て! 内なる真実の香り 名探偵キュアエクレール!
オープン! シャインアルカナロッド!
プリキュア! ウェイクアップタイム!
真実を照らす白き光 名探偵 キュアアルカナ!
名探偵プリキュア!
EOS

# あんな lives in 2027 and went back to 1999, where みくる and るるか live.
is $anna->birthday->ymd,   '2013-01-24', 'あんな was born in 2013';
is $mikuru->birthday->ymd, '1985-04-22', 'みくる in 1985';
is $ruruka->birthday->ymd, '1983-11-01', 'るるか in 1983';

is [ map { $_->fairy->name } $anna, $mikuru, $kurea, $ruruka ], [qw(ポチタン ポチタン シュシュタン マシュタン)],
    'the partners';

# The series is on air: it has no last day nor episodes yet, and is `now` from its first day on.
my $work = Acme::PrettyCure->work('StarDetective');
is $work->first_aired->ymd, '2026-02-01', 'first aired';
is $work->last_aired,       undef,        'not ended yet';
is $work->episodes,         undef,        'so the episodes are not known';
ok !$work->is_on_air('2026-01-31'), 'not on air before the first day';
ok $work->is_on_air('2026-02-01'),  'on air on the first day';
ok $work->is_on_air('2026-12-06'),  'and after it';
is [ map { ref } Acme::PrettyCure->now(on => '2026-12-06') ],
    [ map { ref } $anna, $mikuru, $kurea, $ruruka ],
    'now: the girls of 名探偵プリキュア!';

done_testing;
