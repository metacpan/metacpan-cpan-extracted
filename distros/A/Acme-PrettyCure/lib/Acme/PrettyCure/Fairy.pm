use v5.44;
use utf8;
use experimental qw(class);

# A fairy: the partner of a girl (`fairy` of the girl in Acme::PrettyCure::Data), or a fairy of a whole
# team (`fairies` of the series).
class Acme::PrettyCure::Fairy;

field $name :param :reader;

# The name of the girl she is the partner of (Acme::PrettyCure::Girl::<name>), or undef.
field $partner :param :reader = undef;

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Fairy - プリキュアの妖精

=head1 SYNOPSIS

  my $fairy = $saki->fairy;
  say $fairy->name;       # フラッピ
  say $fairy->partner;    # CureBloom

=head1 DESCRIPTION

キャラクターのパートナーの妖精（C<partner> はそのキャラクターの名前）、またはチーム全体の妖精（C<partner> は undef）。C<< Acme::PrettyCure::Girl->fairy >> と C<< Acme::PrettyCure::Work->fairies >> が返す。

=cut
