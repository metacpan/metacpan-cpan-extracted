use v5.44;
use utf8;
use experimental qw(class keyword_any);

# A finishing move of Pretty Cure: its name, the girls who do it, and what they say when they do it.
# The data is `%SUPER_MOVES` of Acme::PrettyCure::Data (#52).
class Acme::PrettyCure::SuperMove;

use Acme::PrettyCure::Data;
use Acme::PrettyCure::I18N qw(loc);

# The name of the move in Acme::PrettyCure::Data (MarbleScrew, ...).
field $name :param :reader;
field $data = Acme::PrettyCure::Data->super_move($name) // die "can't find $name at pretty cure\n";

# Its name, as the girls call it (プリキュア・マーブルスクリュー).
method title { loc($data->{title}) }

# The series it is of.
method series_name { $data->{series} }

# The name of the method of the girls that does it (marble_screw).
method method_name { $data->{method} }

# The names of the girls who do it (Acme::PrettyCure::Girl::<name>), in the order they say their
# lines: one girl, or all of them together.
method member_names { $data->{members}->@* }

# Whether more than one girl does it together.
method is_combined { $data->{members}->@* > 1 ? true : false }

# What they say, a line each: hash refs of who says it (a name of `member_names`, an array ref of
# the names of some of them who say it at once, or `together` for all of them) and the words, in
# order; copies, which the caller may change. Nothing for a move whose words are not known.
method lines {
    map { { by => ref $_->[0] ? [ $_->[0]->@* ] : $_->[0], words => loc($_->[1]) } }
        ($data->{lines} // [])->@*;
}

# The words, a line each, as `challenge` of a girl gives them.
method words {
    map { $_->{words} } $self->lines;
}

# Whether a girl is one of the girls who do it: the girl of a name of `member_names`, or another form
# of her (CureBright of CureBloom, CureBlackMH of CureBlack), or a class of a user's own under her, all
# of whom are of her class.
method is_member ($girl) {
    any { $girl isa "Acme::PrettyCure::Girl::$_" } $self->member_names;
}

# The leader and her buddies do the move: the leader must be one of `member_names`, and each of them
# must be one of the leader and the buddies, and be transformed. Each says her lines in her color; the first of them says a line some of them say at once, and the
# leader the lines said `together`.
method fire ($leader, @buddies) {
    die $leader->human_name . " does not do " . $self->title . "\n"
        unless $self->is_member($leader);
    my %by;
    for my $member ($self->member_names) {
        my ($girl) = grep { $_ isa "Acme::PrettyCure::Girl::$member" } $leader, @buddies;
        die $self->title . " needs $member\n"     unless $girl;
        die $girl->name . " is not transformed\n" unless $girl->is_precure;
        $by{$member} = $girl;
    }
    for my $line ($self->lines) {
        my $by   = $line->{by};
        my $girl = ref $by ? $by{ $by->[0] } : $by eq 'together' ? $leader : $by{$by};
        $girl->say($line->{words});
    }
    return $leader;
}

# All the moves, in the order of the series, and of the data in a series.
sub all ($class) {
    map { $class->new(name => $_) } Acme::PrettyCure::Data->super_move_names;
}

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

必殺技の名前（C<title>）、技を出すキャラクター（C<member_names>。ひとりの技も、ふたりや全員の技もある）、技を出すときの口上（C<lines>、C<words>）。データは L<Acme::PrettyCure::Data> の C<%SUPER_MOVES>。

C<fire($leader, @buddies)> で技を出す。リーダーがその技を出すキャラクターでなければ、技を出すキャラクターがそろっていなければ、変身していなければ死ぬ。口上は、それぞれのキャラクターが自分の色で言い、みんなで言う行はリーダーが言う。

キャラクターからは、C<< $girl->super_moves >>（その子の技）、C<< $girl->super_move(@buddies) >>（その子の最初の技を出す）、技の名前のメソッド（C<< $nagisa->marble_screw($honoka) >>）で使う。C<< Acme::PrettyCure::SuperMove->all >> はすべての技。

口上は、公式サイトと Wikipedia で確かめられた短いものだけを入れる。分からない技は口上が無く、出しても何も言わない。

=cut
