use v5.44;
use utf8;
use experimental qw(class);

# A fairy: the partner of a girl (`fairy` of the girl in Acme::PrettyCure::Data), or a fairy of a whole
# team (`fairies` of the series).
class Acme::PrettyCure::Fairy;

use Encode                 qw(encode_utf8);
use Acme::PrettyCure::I18N qw(loc);

field $name :param;

# Her name, in the language of Acme::PrettyCure::I18N.
method name { loc($name) }

# The name of the girl she is the partner of (Acme::PrettyCure::Girl::<name>), or undef.
field $partner :param :reader = undef;

# Prints a line of hers as it is given, with her name in the language (ラビリン「スタート!」), in the
# color of the terminal: a fairy has no color of her own.
method say ($text) {
    print encode_utf8(loc('[_1]「[_2]」', $self->name, $text) . "\n");
}

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Fairy - プリキュアの妖精

=head1 SYNOPSIS

  my $fairy = $saki->fairy;
  say $fairy->name;       # フラッピ
  say $fairy->partner;    # CureBloom

  $nodoka->fairy->say('スタート!');    # ラビリン「スタート!」

=head1 DESCRIPTION

キャラクターのパートナーの妖精（C<partner> はそのキャラクターの名前）、またはチーム全体の妖精（C<partner> は undef）。C<< Acme::PrettyCure::Girl->fairy >> と C<< Acme::PrettyCure::Work->fairies >> が返す。

C<< $fairy->say($text) >> は、妖精の台詞を「ラビリン「スタート!」」のように名前を付けて、端末の既定の色で出す。パートナーの妖精は、キャラクターの変身（C<transform>）と C<powerup> の中で台詞を言う。

=cut
