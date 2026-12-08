package Acme::PrettyCure;
use v5.44;
use utf8;
use experimental qw(builtin signature_named_parameters);
our $VERSION = '2.1.0';

use Acme::PrettyCure::Data;
use Acme::PrettyCure::Work;

# The girls of a team: a series (First, Smile, ...) or a team of the movies (AllStar, ...).
sub girls ($class, $team = undef) {
    $team ||= 'First';
    my @names = Acme::PrettyCure::Data->members($team) or die "can't find $team at pretty cure";
    return $class->_get(@names);
}

sub members ($class, @args) { $class->girls(@args) }

# The series and the teams of the movies.
sub all_series ($class) { Acme::PrettyCure::Data->series_names, Acme::PrettyCure::Data->team_names }

# The TV series.
sub tv_series ($class) { Acme::PrettyCure::Data->series_names }

# The girls of the series on air on a day: today, or `on => $day` (a Time::Piece, or YYYY-MM-DD).
# Between two series, or after the last one in the data, the one aired last before the day.
sub now ($class, :$on = undef) {
    my $work = Acme::PrettyCure::Work->on($on) or return;
    return $work->girls;
}

# A TV series (Acme::PrettyCure::Work) by its name, and all of them in the order they were on air.
sub work  ($class, $name) { Acme::PrettyCure::Work->new(name => $name) }
sub works ($class)        { Acme::PrettyCure::Work->all }

# Every girl of AllStar transforms, team by team.
sub allstar ($class) {
    for my $group (Acme::PrettyCure::Data->team('AllStar')->{allstar}->@*) {
        my @names = ref $group ? @$group : Acme::PrettyCure::Data->members($group);
        my ($leader, @buddies) = $class->_get(@names);
        $leader->transform(@buddies);
    }
}

# A new girl of each name (Acme::PrettyCure::Girl::<name>).
sub _get ($class, @names) {
    return map {
        my $module = "Acme::PrettyCure::Girl::$_";
        builtin::load_module($module);
        $module->new;
    } @names;
}

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure - All about Japanese battle heroine "Pretty Cure"

=head1 SYNOPSIS

  use v5.44;
  use Acme::PrettyCure;

  # チームのメンバー
  my @first    = Acme::PrettyCure->girls;                # ふたりはプリキュア
  my @five     = Acme::PrettyCure->girls('Five');
  my @allstar  = Acme::PrettyCure->girls('AllStar');     # オールスターズ

  # 変身
  my ($tsubomi, @buddies) = Acme::PrettyCure->girls('HeartCatch');
  say $tsubomi->name;                 # 花咲つぼみ
  $tsubomi->transform(@buddies);      # プリキュア・オープンマイハート!!!! ...
  say $tsubomi->name;                 # キュアブロッサム

  # 放送中の作品のメンバー（日付も渡せる）
  my @now  = Acme::PrettyCure->now;
  my @then = Acme::PrettyCure->now(on => '2010-03-01');   # ハートキャッチ

  # 作品と妖精
  my $work = Acme::PrettyCure->work('HeartCatch');
  say $work->title;                   # ハートキャッチプリキュア!
  say $tsubomi->fairy->name;          # シプレ

  # 端末に画像を出す（Kitty / iTerm2 / Sixel / 半ブロック）
  $tsubomi->image;

=head1 DESCRIPTION

日本のアニメ「プリキュア」シリーズのキャラクター、チーム、作品を、Perl のオブジェクトとして扱うモジュールです。変身すると、名乗りと決め台詞を端末に（色付きで）出します。

L<https://ja.wikipedia.org/wiki/プリキュアシリーズ>

=head1 REQUIREMENTS（動作環境）

B<最新の安定版の Perl だけ> を対象にしています（今は Perl 5.44）。

このモジュールのコンセプトは「最新の Perl の機能を、無駄に惜しげもなく使う」ことです。C<feature 'class'> やシグネチャなど、新しい Perl で入った機能や試験的な機能を、必要かどうかにかかわらず使っていきます。そのため、古い Perl で動くようにはしません。

=over 4

=item *

新しい安定版の Perl が出たら（例年、夏ごろ）、それに合わせて対象を上げます。前の版の Perl で動き続けることは保証しません。

=item *

CI では、最新の安定版に加えて、開発版（今は 5.45.x）でもテストしています。試験的な機能の仕様が変わるのを、早めに見つけるためです。

=item *

Moo は使わず、Perl 本体の C<feature 'class'> で書いています。キャラクターの情報は L<Acme::PrettyCure::Data> にデータとして持っています。

=back

=head1 使っている Perl の機能

誇らしげに並べます。（試験的）は C<use experimental> で警告を止めて使っているものです。

=over 4

=item * C<use v5.44>（5.44）

全部のファイルの先頭。strict、warnings、say、シグネチャなどがまとめて有効になる。C<1;> で終わらなくてよい（C<module_true>、5.38）ので、キャラクターごとのクラスは本当に 1 行

=item * C<class> / C<field> / C<method> / C<ADJUST> / C<:isa> / C<:param>（5.38、試験的）

L<Acme::PrettyCure::Girl>、L<Acme::PrettyCure::Team>、L<Acme::PrettyCure::Work>、L<Acme::PrettyCure::Fairy>、L<Acme::PrettyCure::Image> と、キャラクターごとのクラス。作品ごとの変身の流れは、ロールの代わりに C<Team> を C<:isa> で継いだクラス（futari / each / chain）

=item * C<field :reader>、フィールドの初期値での C<__CLASS__>（5.40）

キャラクターは、C<__CLASS__> から自分のデータを引く。ブライトのように別の姿のクラスでも、利用者のサブクラスでも

=item * C<my method> と C<< ->& >>（5.42）

外から呼べないメソッド（作品の日付の読み取り、別の姿の元の子）

=item * C<any> 演算子（5.42、試験的）

相方がいるか、別の姿か。List::MoreUtils の代わり

=item * 名前付き引数のシグネチャ（5.44、試験的）

C<< now(on => $day) >>、C<< image(protocol => 'kitty', width => 20) >>。知らない名前を渡すと死ぬ

=item * C<defer>（5.36、試験的）

端末に DA1 を問い合わせた後、端末の設定を必ず元に戻す

=item * C<builtin::true> / C<false> / C<is_bool> / C<load_module> / C<indexed>（5.36〜5.40）

C<is_precure> の真偽値、クラスの読み込み（UNIVERSAL::require の代わり）、Kitty の画像の分割

=item * 複数変数の C<foreach>（5.36）、C<isa> 演算子（5.36）

=back

使いたかったが、まだ使えていないもの:

=over 4

=item * 複数変数の C<foreach> と参照エイリアス C<foreach my ($k, \%v) (%h)>（5.44、試験的）

5.44.0 では、同じループを 2 回目に通ると死ぬ。直ったら C<t/90_perl_features.t> の TODO が通るので、そこで使い始める

=back

=head1 METHODS

=head2 girls

  my @girls = Acme::PrettyCure->girls('AllStar');

チーム（作品、またはオールスターズ映画のチーム）のメンバーを、L<Acme::PrettyCure::Girl> のオブジェクトで返す。チームを省くと C<First>（ふたりはプリキュア）。チームの名前は C<all_series> で分かる。

=head2 members

C<girls> と同じ。

=head2 tv_series

  my @names = Acme::PrettyCure->tv_series;

テレビシリーズの名前を、放送の順に返す。

=head2 all_series

  my @names = Acme::PrettyCure->all_series;

テレビシリーズと、オールスターズ映画のチームの名前を返す。

=head2 now

  my @girls = Acme::PrettyCure->now;
  my @girls = Acme::PrettyCure->now(on => '2010-03-01');   # ハートキャッチ

今日（または C<on> の日。C<Time::Piece> か YYYY-MM-DD）に放送中の作品のメンバーを返す。作品と作品の間の日や、データにある最後の作品より後の日は、その前の作品。最初の作品より前の日は、空。

=head2 work

  my $work = Acme::PrettyCure->work('HeartCatch');
  say $work->title;               # ハートキャッチプリキュア!
  say $work->first_aired->ymd;    # 2010-02-07
  my @fairies = $work->fairies;   # シプレ, コフレ, ポプリ, コロン

作品を L<Acme::PrettyCure::Work> のオブジェクトで返す。

=head2 works

  my @works = Acme::PrettyCure->works;

すべての作品を、放送の順に返す。

=head2 allstar

  Acme::PrettyCure->allstar;

オールスターズの全員が、作品ごとに変身する。

=head1 キャラクター

キャラクターは L<Acme::PrettyCure::Girl> のオブジェクト（クラスは C<Acme::PrettyCure::Girl::CureXxx>）。C<name>、C<human_name>、C<precure_name>、C<transform>、C<fairy>、C<form> / C<powerup>、C<image> などは、そちらを見てください。

=head1 データ

作品、チーム、キャラクターの情報は L<Acme::PrettyCure::Data> にあります。新しい作品を足すのは、そこへの追記と、キャラクターごとのクラスのファイル（C<author/generate-girls.pl> が作る）と、テストだけです。データの整合性は C<t/50_data.t> が確かめます。

=head1 AUTHOR

Kan Fushihara E<lt>kan.fushihara at gmail.comE<gt>

Kazuhiro Osawa E<lt>ko@yappo.ne.jpE<gt>

Makamaka Hannyaharamitu E<lt>makamaka[at]cpan.orgE<gt>

=head1 SEE ALSO

C<Acme::MorningMusume>, C<Acme::AKB48>

=head1 LICENSE

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
