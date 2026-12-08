use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($megumi, $hime, $yuko, $iona) = Acme::PrettyCure->girls('HappinessCharge');

isa_ok $megumi, 'Acme::PrettyCure::Girl::CureLovely';
isa_ok $hime,   'Acme::PrettyCure::Girl::CurePrincess';
isa_ok $yuko,   'Acme::PrettyCure::Girl::CureHoney';
isa_ok $iona,   'Acme::PrettyCure::Girl::CureFortune';

is_output sub { $megumi->transform($hime, $yuko, $iona); }, <<EOS, '変身時の台詞';
世界に広がるビッグな愛! キュアラブリー!
天空に舞う蒼き風! キュアプリンセス!
大地に実る命の光! キュアハニー!
夜空にきらめく希望の星! キュアフォーチュン!
ハピネス注入! 幸せチャージ!
ハピネスチャージプリキュア!
EOS

# CureFortune joined the team later (episode 24), and transforms on her own too.
my ($lovely, $princess, $honey, $fortune) = Acme::PrettyCure->girls('HappinessCharge');
is_output sub { $fortune->transform }, <<EOS, 'キュアフォーチュンの変身';
夜空にきらめく希望の星! キュアフォーチュン!
ハピネス注入! 幸せチャージ!
ハピネスチャージプリキュア!
EOS

is $lovely->fairy->name,   'リボン',  'the fairy of CureLovely';
is $princess->fairy->name, 'リボン',  'and of CurePrincess';
is $honey->fairy,          undef,  'CureHoney has none';
is $fortune->fairy->name,  'ぐらさん', 'the fairy of CureFortune';
is [ map { $_->name } Acme::PrettyCure->work('HappinessCharge')->fairies ],
    [qw(リボン ぐらさん)], 'the fairies of the series';

done_testing;
