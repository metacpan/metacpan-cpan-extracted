use v5.44;
use utf8;
use experimental qw(class builtin keyword_any signature_named_parameters);

# A girl. Each girl is a class of her own, Acme::PrettyCure::Girl::<name>, with this class as its base;
# what she is (her names, what she says, her color) is the data of Acme::PrettyCure::Data for that
# name. How she transforms with her buddies is Acme::PrettyCure::Team.
class Acme::PrettyCure::Girl;

use mro;
use Encode      qw(encode_utf8);
use Time::Piece ();
use Acme::PrettyCure::Data;
use Acme::PrettyCure::Team;
use Acme::PrettyCure::Fairy;
use Acme::PrettyCure::SuperMove;
use Acme::PrettyCure::Style;
use Acme::PrettyCure::I18N qw(loc);

# The data of the girl of this class: the girl of the nearest class under Acme::PrettyCure::Girl:: that
# is in the data. __CLASS__ is the class of the object being made, so this is also right for a subclass
# of a girl: CureBright of CureBloom, or a class of a user's own outside this namespace.
field $data = data_of(__CLASS__);

field $is_precure :param = false;

ADJUST {
    $is_precure = to_boolean($is_precure);
}

sub data_of ($class) { Acme::PrettyCure::Data->girl(data_name($class)) }

# The name of the girl in the data for a class: the nearest class under Acme::PrettyCure::Girl:: that is
# in the data.
sub data_name ($class) {
    for my $c (mro::get_linear_isa($class)->@*) {
        my $name = $c =~ s/\AAcme::PrettyCure::Girl:://r;
        next         if $name eq $c;
        return $name if Acme::PrettyCure::Data->girl($name);
    }
    die "$class is not a girl of Acme::PrettyCure::Data\n";
}

# A boolean of `true`/`false`, or 0 or 1, as `true` or `false`; anything else dies.
sub to_boolean ($v) {
    die(($v // 'undef') . " is not a boolean\n")
        unless builtin::is_bool($v) || (defined $v && $v =~ /\A[01]\z/);
    return $v ? true : false;
}

# The names and the words are in the language of Acme::PrettyCure::I18N (Japanese, unless set).
method human_name   { loc($data->{human_name}) }
method precure_name { loc($data->{precure_name}) }
method age          { $data->{age} }
method blood_type   { $data->{blood_type} }
method color        { $data->{color} }
method fairy_name   { loc($data->{fairy_name}) }
method message      { loc($data->{message}) }
method image_url    { $data->{image_url} // '' }

method birthday {
    my $day = $data->{birthday} // return;
    return Time::Piece->strptime($day, '%Y-%m-%d');
}

# What she says when she transforms, a line each: hers, and those she says with her fairy, but not
# what her fairy says alone. In scalar context, the last line (as the subs that returned a list of
# strings did). Nothing (an empty string in scalar context) for a girl whose words are not known
# (CureSupreme, CurePuka).
method challenge {
    my @lines = map { loc($_) } map { ref $_ ? $_->{together} // () : $_ } $data->{challenge}->@*;
    return wantarray ? @lines : $lines[-1] // '';
}

# Says the lines of `challenge` or `powerup` of the data, in order: a string is hers, `{ fairy => ... }`
# is what her fairy says, and `{ together => ... }` is what she says with her fairy.
my method recite ($key) {
    for my $line (($data->{$key} // [])->@*) {
        if (!ref $line) { $self->say(loc($line)); next }
        die "a line of $key is a string, or fairy or together\n"
            unless exists $line->{together} || exists $line->{fairy};

        # Both need her fairy: with none, the data is wrong (t/50_data.t), and she would say a line
        # of two alone.
        my $fairy = $self->fairy // die $self->human_name . " has no fairy to say it\n";
        if   (exists $line->{together}) { $self->say(loc($line->{together})) }
        else                            { $fairy->say(loc($line->{fairy})) }
    }
}

# Who she transforms with, and how.
# The girl she is another form of, at the root of `isa` (or herself): CureBloom for CureBright.
my method base_form {
    my $name = data_name(ref $self);
    while (my $isa = Acme::PrettyCure::Data->girl($name)->{isa}) { $name = $isa }
    return $name;
}

# Her partner fairy (Acme::PrettyCure::Fairy), or none.
method fairy {
    my $name = $data->{fairy} // return;
    return Acme::PrettyCure::Fairy->new(name => $name, partner => $self->&base_form);
}

# Her forms: herself as first made, then her other forms (`forms`), by the names of their classes
# (Acme::PrettyCure::Girl::<name>).
method forms { $self->&base_form, ($data->{forms} // [])->@* }

# She in another of her forms (a name of `forms`), transformed if she is.
method form ($name) {
    die "$name is not a form of " . $self->human_name . "\n"
        unless any { $_ eq $name } $self->forms;
    my $class = "Acme::PrettyCure::Girl::$name";
    builtin::load_module($class);
    return $class->new(is_precure => $is_precure);
}

# She in the form, saying what she says when she takes it, transformed.
my method take_form ($form) {
    my $girl = $self->form($form);

    # By the names of the forms in the data, not the classes: a class of a user's own under
    # CureBright is CureBright already.
    $girl->&recite('powerup') if $is_precure && data_name(ref $self) ne $form;
    return $girl;
}

# Her stronger form (`stronger_form`): the first of her other forms that is stronger (not of `kind`
# 'other', as CureCandy is), or the next one from a stronger form (UltraHappy from PrincessHappy).
# Transformed, she (and her fairy) says what the data of the form has for it (`powerup`), unless she
# is in that form already.
#
# A form of the team (`team_form`: SuperSilhouette, ...) is taken by the buddies too (#49): each buddy
# with a form of it takes hers, after the call of the team (`powerups` of the series) that the leader
# says. In list context, she and the buddies in their forms; in scalar context, she.
method powerup (@buddies) {
    my $form = $self->stronger_form // die $self->human_name
        . ((my @forms = $self->forms) > 1 ? " has no stronger form\n" : " has no other form\n");
    my $team = Acme::PrettyCure::Data->girl($form)->{team_form};

    # The buddies who take a form of the team with her, and theirs: those transformed as she is (a
    # buddy not transformed stays as she is, with a transformed leader). Whatever form each is in: a
    # buddy as first made takes UltraSunny with PrincessHappy.
    my @pairs = !defined $team ? () : map {
        my $buddy = $_;
        my ($their) =
            grep { (Acme::PrettyCure::Data->girl($_)->{team_form} // '') eq $team } $buddy->forms;
        defined $their ? [ $buddy, $their ] : ()
    } grep { !$_->is_precure == !$is_precure } @buddies;

    if ($is_precure && defined $team && data_name(ref $self) ne $form) {
        my $series = Acme::PrettyCure::Data->series($data->{series} // '') // {};
        $self->say(loc($_)) for (($series->{powerups} // {})->{$team}{call} // [])->@*;
    }
    my @girls = ($self->&take_form($form), map { $_->[0]->&take_form($_->[1]) } @pairs);
    return wantarray ? @girls : $girls[0];
}

# The form she takes at `powerup`, by its name, or undef for none: of her stronger forms (not of `kind`
# 'other'), in the order of `forms`, the one after the form she is in (UltraHappy after PrincessHappy),
# or the first (from herself as first made, or from a form that is not stronger). In the last of them,
# that one: she stays in it.
method stronger_form {
    my (undef, @forms) = $self->forms;
    my @stronger = grep { (Acme::PrettyCure::Data->girl($_)->{kind} // '') ne 'other' } @forms;
    my $now      = data_name(ref $self);
    for my ($i, $form) (builtin::indexed @stronger) {
        return $stronger[ $i + 1 ] // $form if $form eq $now;
    }
    return $stronger[0];
}

method series_name     { $data->{series} }
method transform_style { $data->{transform} }
method needs           { $data->{needs} }
method call            { $data->{call} }

# Whether she is transformed. Given a value, sets it: a boolean, or 0 or 1.
method is_precure (@value) {
    $is_precure = to_boolean($value[0]) if @value;
    return $is_precure;
}

method name { $is_precure ? $self->precure_name : $self->human_name }

# Prints a line in her color, as it is given: those who give the words of the data give them in the
# language (`loc`).
method say ($text) {
    my $color = $self->color;
    print "\e[38;5;${color}m" if defined $color;
    print encode_utf8("$text\n");
    print "\e[0m" if defined $color;
}

# Whether two girls are of one team: of one series (CureBloom and CureWindy, of SplashStar), or both
# among the members of a TV series (CureDream and MilkyRose of FiveGoGo, though their series are Yes and
# FiveGoGo). A girl of no series (CureSupreme) is of none.
my sub one_team ($girl, $other) {
    my $series = $girl->series_name;
    return true if defined $series && $series eq ($other->series_name // '');
    my ($a, $b) = map { data_name(ref $_) } $girl, $other;
    any {
        my @members = Acme::PrettyCure::Data->members($_);
        (any { $_ eq $a } @members) && (any { $_ eq $b } @members)
    } Acme::PrettyCure::Data->series_names;
}

# Transforms with the buddies, as her series does (Acme::PrettyCure::Team). The buddies of other teams
# (a team of a movie: DreamStars) transform after her, each team with its own girls as its data says,
# led by the first of them; a girl of no team (CureSupreme) transforms on her own (#68). Those of other
# teams transformed already are passed over, as the teams pass over their own.
method transform (@buddies) {
    my @mine = grep { one_team($self,  $_) } @buddies;
    my @rest = grep { !one_team($self, $_) && !$_->is_precure } @buddies;
    Acme::PrettyCure::Team->for_girl($self)->transform($self, @mine);
    while (my $leader = shift @rest) {
        my @theirs = grep { one_team($leader, $_) } @rest;
        @rest = grep { !one_team($leader, $_) } @rest;
        $leader->transform(@theirs);
    }
    return $self;
}

# The calls she transforms with (#51): `calls` of hers, or else of `transform` of her series, unless she
# transforms on her own (`transform` 'alone': CureFlower, who has none). A hash of the names of the
# methods (dual_aurora_wave) to the words (デュアル・オーロラ・ウェイブ!).
method transform_calls {
    my $calls = $data->{calls};
    $calls //= (Acme::PrettyCure::Data->series($data->{series} // '') // {})->{transform}{calls}
        unless ($data->{transform} // '') eq 'alone';
    return { ($calls // {})->%* };
}

# Transforms with the buddies, by the call of the words: what the methods of the calls do.
method transform_by ($words, @buddies) {
    my @hers = sort values $self->transform_calls->%*;
    die $self->human_name . " has no call to transform with\n" unless @hers;
    die $self->human_name . " transforms with " . (join ' / ', @hers) . ", not $words\n"
        unless any { $_ eq $words } @hers;
    return $self->transform(@buddies);
}

# The name of the method of the words in Japanese: the words without the marks that are not in a
# name of Perl (・, !, the spaces): デュアルオーロラウェイブ.
sub japanese_method_name ($words) { $words =~ s/\W+//gr }

# A method for each call of the data, by its name (dual_aurora_wave) and by its words in Japanese
# (デュアルオーロラウェイブ), on every girl: a girl of another series dies at it.
for my ($name, $words) (Acme::PrettyCure::Data->transform_calls) {
    for my $method ($name, japanese_method_name($words)) {

        # Not over a method of this class (`transform`, say): t/20_transform_call.t checks the
        # classes of the girls.
        die "the call $name is a method already: $method\n" if Acme::PrettyCure::Girl->can($method);
        no strict 'refs';
        *{"Acme::PrettyCure::Girl::$method"} = sub ($self, @buddies) {
            $self->transform_by($words, @buddies);
        };
    }
}

# Transforms her alone, without her team: what each girl says when she transforms. Called by
# Acme::PrettyCure::Team.
method transform_alone {
    die "already transformed\n" if $is_precure;
    $is_precure = true;
    $self->&recite('challenge');
    return $self;
}

# Her finishing moves (Acme::PrettyCure::SuperMove), those she does alone and those she does with her
# buddies, in order (#52).
method super_moves {
    grep { $_->is_member($self) } Acme::PrettyCure::SuperMove->all;
}

# Does her first finishing move with the buddies.
method super_move (@buddies) {
    my ($move) = $self->super_moves or die $self->human_name . " has no finishing move\n";
    return $move->fire($self, @buddies);
}

# A method for each finishing move, by its name (`marble_screw`), on every girl: a girl who does not
# do it dies at it.
for my $name (Acme::PrettyCure::Data->super_move_names) {
    my $method = Acme::PrettyCure::Data->super_move($name)->{method};
    die "the finishing move $name is a method already: $method\n"
        if Acme::PrettyCure::Girl->can($method);
    no strict 'refs';
    *{"Acme::PrettyCure::Girl::$method"} = sub ($self, @buddies) {
        return Acme::PrettyCure::SuperMove->new(name => $name)->fire($self, @buddies);
    };
}

# Her styles and forms without a name of their own (Acme::PrettyCure::Style), those she takes alone and
# those she takes with her buddies, in order (#85).
method styles {
    grep { $_->is_member($self) } Acme::PrettyCure::Style->all;
}

# Takes the style of hers called so (by its name in the data or its title) with the buddies, saying
# its words; she is herself still, and returned.
method style_up ($called, @buddies) {
    my ($style) = grep { $_->is_called($called) } $self->styles
        or die $self->human_name . " has no style $called\n";
    return $style->take($self, @buddies);
}

# Shows her image in the terminal (Acme::PrettyCure::Image::Terminal), fetched from the official site
# the first time and kept in the cache after that (Acme::PrettyCure::Image).
#
#   $girl->image;                                    # the best way the terminal has, 40 cells wide
#   $girl->image(protocol => 'halfblock', width => 20);
method image (
    :$protocol  = 'auto',
    :$width     = 40,
    :$fh        = \*STDOUT,
    :$http      = undef,
    :$cache_dir = undef
    )
{
    my $url = $self->image_url or die $self->human_name . " has no image\n";
    require Acme::PrettyCure::Image;
    require Acme::PrettyCure::Image::Terminal;
    my $image = Acme::PrettyCure::Image->new(
        url  => $url,
        http => $http,
        crop => $data->{image_crop},
        defined $cache_dir ? (cache_dir => $cache_dir) : (),
    );
    print {$fh} encode_utf8(
        Acme::PrettyCure::Image::Terminal->render(
            $image->imager,
            protocol => $protocol,
            width    => $width
        )
    );
    return $self;
}

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Girl - プリキュアのキャラクター

=head1 SYNOPSIS

  my ($tsubomi, @buddies) = Acme::PrettyCure->girls('HeartCatch');
  say $tsubomi->name;                    # 花咲つぼみ
  $tsubomi->transform(@buddies);
  say $tsubomi->name;                    # キュアブロッサム

  my ($saki, $mai) = Acme::PrettyCure->girls('SplashStar');
  $saki->transform($mai);
  say $saki->powerup->name;              # キュアブライト
  say $saki->fairy->name;                # フラッピ

=head1 DESCRIPTION

全部のキャラクターの基底クラスです。キャラクターごとのクラス（C<Acme::PrettyCure::Girl::CureXxx>）は、これを C<:isa> で継いだ 1 行のクラスで、名前や台詞などのデータは L<Acme::PrettyCure::Data> にあります。どう変身するかは L<Acme::PrettyCure::Team> が決めます。

名前と台詞は、L<Acme::PrettyCure::I18N> の言語で返し、出す（既定は日本語で、データのまま）。

=head1 METHODS

=head2 name

変身していればプリキュアの名前（C<precure_name>）、していなければ人間の名前（C<human_name>）。

=head2 transform

  $girl->transform(@buddies);

仲間と一緒に、作品のとおりに変身して、名乗りと決め台詞を出す。パートナーの妖精が変身の途中で言う台詞（ヒーリングっど♥の「スタート!」、デリシャスパーティの「コメコメ!」など）は、妖精の名前を付けて出す（L<Acme::PrettyCure::Fairy>）。相方がいないと変身できないキャラクター（キュアブラックなど）は、相方がいなければ死ぬ（「ほのかがいないと変身できないメポ!」のように、妖精の言う台詞で）。変身済みならやはり死ぬ。

仲間にほかの作品の子がいる（映画のチーム。C<DreamStars> など）と、まず自分の作品の子と変身し、続けてほかの作品の子が、作品ごとに、その作品の最初の子を先頭にして、その作品のとおりに変身する。作品の無い子（キュアシュプリームなど）は、ひとりで変身する。ほかの作品の子で変身済みの子は飛ばす。

=head2 変身の掛け声のメソッド

  use utf8;
  my ($nagisa, $honoka) = Acme::PrettyCure->girls('First');
  $nagisa->dual_aurora_wave($honoka);           # デュアル・オーロラ・ウェイブ!
  # または（変身済みの子がもう一度変身すると死ぬので、どちらか一方）
  # $nagisa->デュアルオーロラウェイブ($honoka);

  my ($nozomi) = Acme::PrettyCure->girls('Five');
  $nozomi->dual_aurora_wave;   # 死ぬ: 夢原のぞみ transforms with プリキュア・メタモルフォーゼ!, ...

変身の掛け声の名前のメソッドで C<transform> する。名前は、ローマ字や英語の名前（C<metamorphose>、C<smile_charge> など）と、掛け声から「・」「!」「、」や空白を外した日本語の名前（C<use utf8> のもとで C<< $nozomi->プリキュアメタモルフォーゼ >>）の 2 つ。メソッドはすべてのキャラクターにあり、違う作品の掛け声で呼ぶと、その子の掛け声を添えて死ぬ。掛け声の無い作品（ハピネスチャージ、アラモード）のキャラクターと、作品のチームと別にひとりで変身する子のうち自分の掛け声の無い子（キュアフラワー）は、どの掛け声でも死ぬ。

C<transform_calls> は、その子の掛け声（メソッドの名前から掛け声へのハッシュ）。C<transform_by($words, @buddies)> は、掛け声の言葉で変身する。

=head2 super_moves, super_move, 必殺技の名前のメソッド

  my ($nagisa, $honoka) = Acme::PrettyCure->girls('First');
  $nagisa->transform($honoka);
  $nagisa->marble_screw($honoka);     # プリキュア・マーブル・スクリュー
  $nagisa->super_move($honoka);       # 最初の技（同じ）
  my @moves = $nagisa->super_moves;   # MarbleScrew RainbowStorm

必殺技（L<Acme::PrettyCure::SuperMove>）。C<super_moves> はその子の技（ひとりの技と、仲間との技）を、作品の中で出た順に返す。C<super_move(@buddies)> は最初の技を出す。技の名前のメソッドは、すべてのキャラクターにあり、その技を出さない子が呼ぶと死ぬ。技を出す仲間がそろっていないとき、変身していないときも死ぬ。技のデータは、テレビシリーズのすべての作品にある（口上が分からない技は、何も言わない）。

=head2 styles, style_up

  my ($anna, @buddies) = Acme::PrettyCure->girls('StarDetective');
  $anna->transform(@buddies);
  my @styles = $anna->styles;                            # StarKiraringForm
  $anna->style_up('スターキラリングフォーム', @buddies);   # 答え!! ... スターキラリングフォーム!!
  $anna->style_up('StarKiraringForm', @buddies);         # 同じ

名前の変わらないスタイルやフォーム（L<Acme::PrettyCure::Style>）。C<styles> はその子の姿（ひとりでなる姿と、仲間となる姿）を、作品の中で出た順に返す。C<style_up($name, @buddies)> は、データの名前か名称で選んだその子の姿になり、掛け声を言う。名前もクラスも変わらず、彼女をそのまま返す。その子の姿でなければ、なる仲間がそろっていないとき、変身していないときは死ぬ。掛け声の分からない姿は、何も言わない。

名前の変わる姿は C<forms> と C<powerup>（下）にある。

=head2 is_precure

変身しているか（C<true> / C<false>）。値を渡すと設定する（真偽値、または 0 か 1）。

=head2 fairy

  my $fairy = $saki->fairy;    # フラッピ

パートナーの妖精（L<Acme::PrettyCure::Fairy>。C<name>、C<partner>）。いなければ無し。

=head2 forms, form, powerup

  my @forms  = $saki->forms;                # CureBloom CureBright
  my $bright = $saki->form('CureBright');
  my $bright = $saki->powerup;              # 最初の強化形態
  my ($bright, $windy) = $saki->powerup($mai);   # ふたりそろって

  my ($tsubomi, @buddies) = Acme::PrettyCure->girls('HeartCatch');
  $tsubomi->transform(@buddies);
  my @super = $tsubomi->powerup(@buddies);  # 鏡よ鏡、プリキュアに力を! ... スーパーシルエット!!

別の姿（クラスの名前）。C<form> と C<powerup> は、その姿の彼女を返す。変身していれば変身したまま。変身していれば、C<powerup> ではその姿になるときの台詞を出す（キュアブライトの「未来を照らし!」など。妖精の台詞もデータに書ける）。

C<powerup> がなるのは、強化形態のうち最初のもの（スマイルならプリンセスフォーム）。強化形態からは、その次の強化形態になる（プリンセスフォームからウルトラプリキュア）。いちばん強い姿からは、その姿のまま（何も言わない）。強化でない別の姿（キュアキャンディ、キュアアルカナ・シャドウ）には C<powerup> ではならず、C<form> でなる。強化形態が無ければ死ぬ。

チームそろってなる姿（キュアエンジェル、スーパーシルエット、プリンセスフォーム、ウルトラプリキュア、ブライトとウィンディ）は、仲間を渡すと、その姿を持つ仲間も一緒になる。一緒になるのは、彼女と同じく変身している（変身していなければ、同じく変身していない）仲間だけで、変身していない仲間は変身した彼女と一緒にはならず、そのままの姿でいる（返すリストにも入らない）。変身していれば、リーダーが作品の掛け声を言う。リストの文脈では、彼女と仲間の新しい姿を、スカラーの文脈では彼女を返す。オブジェクトのクラスは変えられないので、仲間の元のオブジェクトはそのまま残る。

=head2 image

  $girl->image;
  $girl->image(protocol => 'halfblock', width => 20);

彼女の画像を端末に出す。画像は初回に公式サイトから HTTPS で取り（HTTP::Tiny）、その後は C<$XDG_CACHE_HOME/acme-prettycure>（C<~/.cache/acme-prettycure>）から読む。公式サイトの画像に複数のポーズが並んでいるとき（ドキドキ！プリキュア）は、公式サイトが最初に見せる 1 ポーズを切り出して出す。C<protocol> は出し方（既定は C<auto>）:

=over 4

=item * C<kitty> - Kitty graphics protocol（Kitty、WezTerm、Ghostty）

=item * C<iterm2> - iTerm2 の inline images

=item * C<sixel> - Sixel（foot、mlterm など）

=item * C<halfblock> - 24 ビットカラーと上半分のブロック。どの端末でも

=back

C<auto> は、環境変数（C<ACME_PRETTYCURE_IMAGE_PROTOCOL>、C<TERM>、C<TERM_PROGRAM> など）と、端末の DA1 の答えから選ぶ。C<width> はセル数（既定は 40）。JPEG と GIF を読むには L<Imager::File::JPEG> と L<Imager::File::GIF> が要る。

=head2 その他

C<human_name>、C<precure_name>、C<challenge>（名乗り。リストで。妖精と一緒に言う台詞を含み、妖精だけが言う台詞は含まない。分からないキャラクター（キュアシュプリーム、キュアプーカ）は無し）、C<age>、C<birthday>（C<Time::Piece>）、C<blood_type>、C<color>（256 色の番号）、C<fairy_name>（彼女自身の妖精の姿の名前）、C<message>、C<image_url>。データに無ければ undef。

=head1 SEE ALSO

L<Acme::PrettyCure>

=cut
