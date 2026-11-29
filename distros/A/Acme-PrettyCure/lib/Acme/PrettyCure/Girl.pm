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

method human_name   { $data->{human_name} }
method precure_name { $data->{precure_name} }
method age          { $data->{age} }
method blood_type   { $data->{blood_type} }
method color        { $data->{color} }
method fairy_name   { $data->{fairy_name} }
method message      { $data->{message} }
method image_url    { $data->{image_url} // '' }

method birthday {
    my $day = $data->{birthday} // return;
    return Time::Piece->strptime($day, '%Y-%m-%d');
}

# What she says when she transforms, a line each. In scalar context, the last line (as the subs that
# returned a list of strings did).
method challenge {
    my @lines = $data->{challenge}->@*;
    return wantarray ? @lines : $lines[-1];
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

# Her stronger form: the first of her other forms.
method powerup {
    my (undef, $form) = $self->forms;
    die $self->human_name . " has no other form\n" unless defined $form;
    return $self->form($form);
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

# Prints a line in her color.
method say ($text) {
    my $color = $self->color;
    print "\e[38;5;${color}m" if defined $color;
    print encode_utf8("$text\n");
    print "\e[0m" if defined $color;
}

# Transforms with the buddies, as her series does (Acme::PrettyCure::Team).
method transform (@buddies) {
    return Acme::PrettyCure::Team->for_girl($self)->transform($self, @buddies);
}

# Transforms her alone, without her team: what each girl says when she transforms. Called by
# Acme::PrettyCure::Team.
method transform_alone {
    die "already transformed\n" if $is_precure;
    $is_precure = true;
    $self->say($_) for $self->challenge;
    return $self;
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

=head1 METHODS

=head2 name

変身していればプリキュアの名前（C<precure_name>）、していなければ人間の名前（C<human_name>）。

=head2 transform

  $girl->transform(@buddies);

仲間と一緒に、作品のとおりに変身して、名乗りと決め台詞を出す。相方がいないと変身できないキャラクター（キュアブラックなど）は、相方がいなければ死ぬ。変身済みならやはり死ぬ。

=head2 is_precure

変身しているか（C<true> / C<false>）。値を渡すと設定する（真偽値、または 0 か 1）。

=head2 fairy

  my $fairy = $saki->fairy;    # フラッピ

パートナーの妖精（L<Acme::PrettyCure::Fairy>。C<name>、C<partner>）。いなければ無し。

=head2 forms, form, powerup

  my @forms  = $saki->forms;                # CureBloom CureBright
  my $bright = $saki->form('CureBright');
  my $bright = $saki->powerup;              # 最初の別の姿

別の姿（クラスの名前）。C<form> と C<powerup> は、その姿の彼女を返す。変身していれば変身したまま。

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

C<human_name>、C<precure_name>、C<challenge>（名乗り。リストで）、C<age>、C<birthday>（C<Time::Piece>）、C<blood_type>、C<color>（256 色の番号）、C<fairy_name>（彼女自身の妖精の姿の名前）、C<message>、C<image_url>。データに無ければ undef。

=head1 SEE ALSO

L<Acme::PrettyCure>

=cut
