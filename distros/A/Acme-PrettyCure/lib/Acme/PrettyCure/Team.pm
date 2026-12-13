use v5.44;
use utf8;
use experimental qw(class keyword_any);

# How a girl transforms with her buddies: what she checks first, what the team says before and after,
# and how the buddies transform. This is the girl transforming on her own; the girls of a series
# transform as `transform` of the series in Acme::PrettyCure::Data says, with the subclasses below:
#
#   futari  Acme::PrettyCure::Team::Futari
#   each    Acme::PrettyCure::Team::Each
#   chain   Acme::PrettyCure::Team::Chain
class Acme::PrettyCure::Team;

use Acme::PrettyCure::Data;
use Acme::PrettyCure::I18N qw(loc);

# `transform` of the series (the calls, the finale), or empty for a girl on her own.
field $how :param :reader = {};

# The team of a girl: how her series transforms, unless she transforms on her own.
sub for_girl ($class, $girl) {
    return Acme::PrettyCure::Team->new if ($girl->transform_style // '') eq 'alone';
    my $series = Acme::PrettyCure::Data->series($girl->series_name // '')
        or return Acme::PrettyCure::Team->new;
    my $how = $series->{transform};
    return "Acme::PrettyCure::Team::\u$how->{style}"->new(how => $how);
}

method transform ($leader, @buddies) {
    $self->check_needs($leader, @buddies);
    $self->before($leader, @buddies);
    $leader->transform_alone;
    $self->after($leader, @buddies);
    return $leader;
}

# The buddy the leader cannot transform without (`needs`): one of the buddies.
method check_needs ($leader, @buddies) {
    my $needs = $leader->needs or return;
    my $buddy = "Acme::PrettyCure::Girl::$needs->{buddy}";
    die loc($needs->{message}) . "\n" unless any { $_ isa $buddy } @buddies;
}

# The name of the user, to call out to: of the account, or else of USER, LOGNAME or USERNAME (a uid
# with no entry in /etc/passwd, as in a container; Windows, which has no getpwuid), or else someone.
sub user_name ($account = account_name()) {
    $account // $ENV{USER} // $ENV{LOGNAME} // $ENV{USERNAME} // 'だれか';
}

# The name of the account of the user, or undef. getpwuid dies on Windows ("unimplemented").
sub account_name () {
    eval { scalar getpwuid $> }
}

# Nothing, unless a subclass says. Not an empty block: B::Deparse of Perl 5.44.0 (and Devel::Cover,
# which uses it) dies on a method with a signature and an empty body (t/90_perl_features.t).
method before ($leader, @buddies) { return }
method after  ($leader, @buddies) { return }

# Whether the leader starts the transform of her team: the first buddy has not transformed yet.
method is_first (@buddies) { !($buddies[0] && $buddies[0]->is_precure) }

# Says the lines with the placeholders filled in for this many buddies ({!}, {count}), in the language:
# the whole line, filled in, as one (届けふたりの組曲! has a kanji, and is in Japanese as a whole).
method say_lines ($leader, $lines, @buddies) {
    my $excla = '!' x (@buddies + 1);
    my $count = ($how->{count} // [])->[ scalar @buddies ] // '';
    for my $line (@$lines) {
        $leader->say(loc($line =~ s/\{!\}/$excla/gr =~ s/\{count\}/$count/gr));
    }
}

# A pair: the leader needs her partner as the first buddy, who transforms with her without a word. The
# other girls of the team (ShinyLuminous, CureFelice) transform after the pair, each on her own (#75).
class Acme::PrettyCure::Team::Futari :isa(Acme::PrettyCure::Team);

method check_needs ($leader, @buddies) {
    my $needs = $leader->needs or return;
    my $buddy = "Acme::PrettyCure::Girl::$needs->{buddy}";
    die loc($needs->{message}) . "\n" unless $buddies[0] && $buddies[0] isa $buddy;
}

method after ($leader, @buddies) {
    my ($buddy, @others) = @buddies;
    return unless $buddy;
    $buddy->is_precure(true) unless $buddy->is_precure;

    # Not a girl who needs a partner (CureBright, given with CureBloom and CureEgret): she would die.
    for my $girl (@others) {
        $girl->transform unless $girl->is_precure || $girl->needs;
    }
}

# Each girl transforms on her own; the whole team (`finale_with` buddies) says the finale. A girl who
# transforms apart from the team (MilkyRose of FiveGoGo) is not of the finale, which is of the five:
# she transforms after it (#76).
class Acme::PrettyCure::Team::Each :isa(Acme::PrettyCure::Team);

method after ($leader, @buddies) {
    my @team  = grep { ($_->transform_style // '') ne 'alone' } @buddies;
    my @apart = grep { ($_->transform_style // '') eq 'alone' } @buddies;
    $_->transform for @team;
    $self->say_lines($leader, $self->how->{finale}, @team)
        if @team == $self->how->{finale_with};
    $_->transform for @apart;
}

# The leader calls, the buddies transform after her, and she says the finale.
class Acme::PrettyCure::Team::Chain :isa(Acme::PrettyCure::Team);

method before ($leader, @buddies) {
    return unless $self->is_first(@buddies);
    my $call = $leader->call // $self->how->{call} // return;
    $self->say_lines($leader, [$call], @buddies);
}

method after ($leader, @buddies) {
    my $first = $self->is_first(@buddies);
    for my $buddy (@buddies) {
        $buddy->transform($leader) unless $buddy->is_precure;
    }
    if (!@buddies && ($self->how->{alone} // '') eq 'message') {

        # Some of the messages call out to the user by name (%s).
        my $message = $leader->message;
        $message = sprintf $message, Acme::PrettyCure::Team::user_name() if $message =~ /%s/;
        $leader->say($message);
    }
    elsif ($first) {
        $self->say_lines($leader, $self->how->{finale}, @buddies);
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Team - プリキュアの変身の流れ

=head1 DESCRIPTION

キャラクターが仲間と変身するときの流れ。作品のデータ（L<Acme::PrettyCure::Data> の C<transform>）の型ごとに、このクラスを C<:isa> で継いだクラスがある。本体の C<class> にはまだロールが無いので、作品ごとのロールの代わり。

=over 4

=item * C<Acme::PrettyCure::Team::Futari> - ふたりで変身し、3 人目（シャイニールミナス、キュアフェリーチェ）は続けてひとりで変身する（初代、Max Heart、Splash☆Star、魔法つかい）

=item * C<Acme::PrettyCure::Team::Each> - それぞれが変身し、全員そろうと決め台詞（Yes!5、5GoGo!、スマイル）。ミルキィローズは、5 人の決め台詞のあとに変身する

=item * C<Acme::PrettyCure::Team::Chain> - リーダーの掛け声のあと、続けて変身し、リーダーが決め台詞（フレッシュ、ハートキャッチ、スイート、ドキドキ、ハピネスチャージ）

=back

C<< $girl->transform(@buddies) >> から使われる。

=cut
