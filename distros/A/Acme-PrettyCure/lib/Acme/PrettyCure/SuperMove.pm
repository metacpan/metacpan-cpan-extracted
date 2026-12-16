use v5.44;
use utf8;
use experimental qw(class);

# A finishing move of Pretty Cure: its name, the girls who do it, and what they say when they do it.
# The data is `%SUPER_MOVES` of Acme::PrettyCure::Data (#52); the rest is of Acme::PrettyCure::Ensemble.
class Acme::PrettyCure::SuperMove :isa(Acme::PrettyCure::Ensemble);

use Acme::PrettyCure::Data;

# The name of the method of the girls that does it (marble_screw).
method method_name { Acme::PrettyCure::Data->super_move($self->name)->{method} }

# The leader and her buddies do the move (`perform` of Acme::PrettyCure::Ensemble).
method fire ($leader, @buddies) { $self->perform($leader, @buddies) }

sub find  ($class, $name) { Acme::PrettyCure::Data->super_move($name) }
sub names ($class)        { Acme::PrettyCure::Data->super_move_names }

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::SuperMove - プリキュアの必殺技

=head1 SYNOPSIS

  my ($nagisa, $honoka) = Acme::PrettyCure->girls('First');
  $nagisa->transform($honoka);
  $nagisa->marble_screw($honoka);       # ブラックサンダー! ホワイトサンダー! ...

  my ($move) = $nagisa->super_moves;
  say $move->title;                     # プリキュア・マーブルスクリュー
  say for $move->member_names;          # CureBlack CureWhite
  $move->fire($nagisa, $honoka);

=head1 DESCRIPTION

必殺技の名前（C<title>）、技を出すキャラクター（C<member_names>。ひとりの技も、ふたりや全員の技もある）、技を出すときの口上（C<lines>、C<words>）。データは L<Acme::PrettyCure::Data> の C<%SUPER_MOVES>。C<method_name> と C<fire> のほかは L<Acme::PrettyCure::Ensemble> にある。

C<fire($leader, @buddies)> で技を出す。リーダーがその技を出すキャラクターでなければ、技を出すキャラクターがそろっていなければ、変身していなければ死ぬ。口上は、それぞれのキャラクターが自分の色で言い、みんなで言う行はリーダーが言う。

キャラクターからは、C<< $girl->super_moves >>（その子の技）、C<< $girl->super_move(@buddies) >>（その子の最初の技を出す）、技の名前のメソッド（C<< $nagisa->marble_screw($honoka) >>）で使う。C<< Acme::PrettyCure::SuperMove->all >> はすべての技。

口上は、公式サイトと Wikipedia で確かめられた短いものだけを入れる。分からない技は口上が無く、出しても何も言わない。

=cut
