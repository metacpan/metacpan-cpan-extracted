use v5.44;
use utf8;
use experimental qw(class keyword_any);

# A style or a form a girl takes without a name of her own (the Star Kiraring Form of Cure Answer): its
# name, the girls who take it, and what is said when they take it. The data is `%STYLES` of
# Acme::PrettyCure::Data (#85); the rest is of Acme::PrettyCure::Ensemble.
class Acme::PrettyCure::Style :isa(Acme::PrettyCure::Ensemble);

use Acme::PrettyCure::Data;

# Whether it is called so: by its name in the data (StarKiraringForm), or by its title, in Japanese
# or in the language (スターキラリングフォーム).
method is_called ($called) {
    any { $_ eq $called } $self->name, Acme::PrettyCure::Data->style($self->name)->{title},
        $self->title;
}

# The leader and her buddies take the style (`perform` of Acme::PrettyCure::Ensemble). Their names do
# not change: it returns the leader, as she is.
method take ($leader, @buddies) { $self->perform($leader, @buddies) }

sub find  ($class, $name) { Acme::PrettyCure::Data->style($name) }
sub names ($class)        { Acme::PrettyCure::Data->style_names }
sub verb  ($class)        { 'take' }

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Style - 名前の変わらないスタイルやフォーム

=head1 SYNOPSIS

  my @girls  = Acme::PrettyCure->girls('StarDetective');
  my $answer = $girls[0];
  $answer->transform(@girls[ 1 .. 3 ]);

  my ($style) = $answer->styles;
  say $style->title;                   # スターキラリングフォーム
  say for $style->member_names;        # CureAnswer CureMystic CureEclair CureArcana

  $answer->style_up('スターキラリングフォーム', @girls[ 1 .. 3 ]);
                                       # 答え!! 神秘!! きらめき!! 秘密!! スターキラリングフォーム!!
  say $answer->name;                   # キュアアンサー（名前は変わらない）

=head1 DESCRIPTION

プリキュア自身の名前が変わらないスタイルやフォーム（スターキラリングフォーム、魔法つかいのスタイル、ハピネスチャージのフォームチェンジなど）の名称（C<title>）、その姿になるキャラクター（C<member_names>。ひとりのものも、全員でなるものもある）、なるときの掛け声（C<lines>、C<words>）。データは L<Acme::PrettyCure::Data> の C<%STYLES>。C<is_called> と C<take> のほかは L<Acme::PrettyCure::Ensemble> にある。

名前の変わる姿（キュアブライト、フォーエバーラブリー）と、チームそろってなる姿（スーパーシルエット、プリンセスフォーム）は、ここではなくキャラクター（C<forms>、C<powerup>）にある。必殺技の時だけの姿（モードエレガント、ミックストロピカルスタイル）は入れていない。

C<take($leader, @buddies)> でその姿になり、掛け声を言う。リーダーがその姿になるキャラクターでなければ、なるキャラクターがそろっていなければ、変身していなければ死ぬ。掛け声は、それぞれのキャラクターが自分の色で言い、みんなで言う行はリーダーが言い、妖精の行（C<< by => { fairy => 'ニコ' } >>）は妖精が名前を付けて言う。キャラクターのクラスも名前も変わらず、リーダーをそのまま返す。

キャラクターからは、C<< $girl->styles >>（その子の姿）と C<< $girl->style_up($name, @buddies) >>（その姿になる）で使う。C<< Acme::PrettyCure::Style->all >> はすべての姿。C<is_called($name)> は、データの名前（C<StarKiraringForm>）か名称（日本語、または今の言語）でその姿を呼んでいるか。

名称は ja.wikipedia.org の各作品の記事で確かめたもの。掛け声は、記事が誰が言うかを書いている行だけを入れる。分からない姿は掛け声が無く、なっても何も言わない。

=cut
