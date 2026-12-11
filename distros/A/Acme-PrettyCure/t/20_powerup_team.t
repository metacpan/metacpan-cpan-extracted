use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

# The other forms of #49: the forms the team takes together (`team_form`), the forms that are not
# stronger (`kind` 'other'), and the girls of the middle of the series.

use Acme::PrettyCure;

# HeartCatch: スーパーシルエット, the four of them, after the call the leader says.
my ($tsubomi, @hc) = Acme::PrettyCure->girls('HeartCatch');
quietly { $tsubomi->transform(@hc) };
my @super;
is_output sub { @super = $tsubomi->powerup(@hc) },
    "鏡よ鏡、プリキュアに力を! 世界に輝く一面の花、ハートキャッチプリキュア! スーパーシルエット!!\n",
    'the call of スーパーシルエット';
is(
    [ map { $_->name } @super ],
    [qw(スーパーキュアブロッサム スーパーキュアマリン スーパーキュアサンシャイン スーパーキュアムーンライト)],
    'the four of them in their forms'
);
ok(!(grep { !$_->is_precure } @super), 'transformed');
is(scalar quietly { scalar $tsubomi->powerup(@hc) }->name, 'スーパーキュアブロッサム',
    'in scalar context, she');
is_output sub { $super[0]->powerup(@super[ 1 .. 3 ]) }, '', 'in the form already, no call';

# Not transformed: no call, as she says nothing then.
my ($t2, @hc2) = Acme::PrettyCure->girls('HeartCatch');
is_output sub { $t2->powerup(@hc2) }, '', 'not transformed, no call';

# Smile: プリンセスフォーム first; ウルトラ after it; キュアキャンディ is not stronger.
my ($miyuki, @smile) = Acme::PrettyCure->girls('Smile');
is([ $miyuki->forms ], [qw(CureHappy PrincessHappy UltraHappy CureCandy)], 'the forms of Happy');
quietly { $miyuki->transform(@smile) };
my @princess;
is_output sub { @princess = $miyuki->powerup(@smile) },
    "ペガサスよ、私達に力を!\nプリキュア・プリンセスフォーム!\n", 'the call of プリンセスフォーム';
is(
    [ map { $_->name } @princess ],
    [qw(プリンセスハッピー プリンセスサニー プリンセスピース プリンセスマーチ プリンセスビューティ)],
    'the five in プリンセスフォーム'
);
is(quietly { $miyuki->powerup }->name, 'プリンセスハッピー', 'alone, she takes it alone');
my @ultra = quietly { $princess[0]->powerup(@princess[ 1 .. 4 ]) };
is(
    [ map { $_->name } @ultra ],
    [qw(ウルトラハッピー ウルトラサニー ウルトラピース ウルトラマーチ ウルトラビューティ)],
    'from プリンセスフォーム, the five in ウルトラプリキュア'
);
my ($m2, @smile2) = Acme::PrettyCure->girls('Smile');
quietly { $m2->transform(@smile2) };
my @mixed = quietly { $m2->powerup->powerup(@smile2) };
is(
    [ map { $_->name } @mixed ],
    [qw(ウルトラハッピー ウルトラサニー ウルトラピース ウルトラマーチ ウルトラビューティ)],
    'the buddies take the form of the team, whatever form they are in'
);
my $still;
is_output sub { $still = $ultra[0]->powerup }, '', 'the last stronger form: she says nothing';
is($still->name, 'ウルトラハッピー', 'and stays in it');
my $candy = $miyuki->form('CureCandy');
is($candy->name,                      'キュアキャンディ',                  'CureCandy is a form of hers');
is([ $candy->challenge ],             ['クルクルきらめく未来の光! キュアキャンディ!'], 'with what she says');
is(quietly { $candy->powerup }->name, 'プリンセスハッピー', 'and her stronger form is still プリンセスフォーム');

# A buddy without a form of the team stays as she is.
my ($love, @fresh) = Acme::PrettyCure->girls('Fresh');
quietly { $love->transform(@fresh) };
my ($nozomi) = Acme::PrettyCure->girls('Five');
my @angels = quietly { $love->powerup(@fresh, $nozomi) };
is(
    [ map { $_->name } @angels ],
    [qw(エンジェルピーチ エンジェルベリー エンジェルパイン エンジェルパッション)],
    'キュアエンジェル: the four of Fresh, not CureDream'
);

# A buddy not transformed does not take the form with a transformed leader, and stays as she is.
my ($t3, @hc4) = Acme::PrettyCure->girls('HeartCatch');
quietly { $t3->transform };
my @half = quietly { $t3->powerup(@hc4) };
is([ map { $_->name } @half ], ['スーパーキュアブロッサム'], 'the buddies not transformed do not take it');
is([ map { $_->name } @hc4 ],  [qw(来海えりか 明堂院いつき 月影ゆり)], 'and stay as they are');

# Not transformed, she takes it with the buddies not transformed, as `form` does.
my @plain = quietly { $t2->powerup(@hc2) };
is(scalar @plain,                      4,  'not transformed: the four of them');
is([ grep { $_->is_precure } @plain ], [], 'none transformed');

# SplashStar: Bright and Windy together, each saying her words.
my ($saki, $mai) = Acme::PrettyCure->girls('SplashStar');
quietly { $saki->transform($mai) };
my @pair;
is_output sub { @pair = $saki->powerup($mai) }, "未来を照らし!\n勇気を運べ!\n", 'Bright and Windy together';
is([ map { $_->name } @pair ], [qw(キュアブライト キュアウィンディ)], 'the two of them');

# HappinessCharge: フォーエバーラブリー, of CureLovely alone.
my ($megumi, @hc3) = Acme::PrettyCure->girls('HappinessCharge');
quietly { $megumi->transform(@hc3) };
my @forever;
is_output sub { @forever = $megumi->powerup(@hc3) }, "世界を照らす永遠の愛! フォーエバーラブリー!\n",
    'フォーエバーラブリー says her name';
is([ map { $_->name } @forever ], ['フォーエバーラブリー'], 'alone: not a form of the team');

# A girl whose only other form is not stronger.
my ($answer, $mystic, $eclair, $ruruka) = Acme::PrettyCure->girls('StarDetective');
is($ruruka->form('CureArcanaShadow')->precure_name, 'キュアアルカナ・シャドウ', 'キュアアルカナ・シャドウ');
like(dies { $ruruka->powerup }, qr/\A森亜るるか has no stronger form/, 'no stronger form');

# The girls of the middle of the series, each on her own.
for (
    [ CureOasis    => 'アウネーテ', 'キュアオアシス',  ['乾いた心に! キュアオアシス!'] ],
    [ CureNoble    => 'エルレイン', 'キュアノーブル',  ['降り立つ気高き神秘! キュアノーブル!'] ],
    [ CureTender   => '氷川まりあ', 'キュアテンダー',  [] ],
    [ CureMirage   => 'ミラージュ', 'キュアミラージュ', [] ],
    [ CureTomorrow => 'はぐたん',  'キュアトゥモロー', [] ],
    [ CureInfini   => '若宮アンリ', 'キュアアンフィニ', [] ],
    )
{
    my ($class, $human, $precure, $challenge) = @$_;
    my ($girl) = Acme::PrettyCure->_get($class);
    is($girl->name, $human, "$class: $human");
    is_output sub { $girl->transform }, join('', map { "$_\n" } @$challenge),
        "$class transforms alone";
    is($girl->name, $precure, "$class: $precure");
}

done_testing;
