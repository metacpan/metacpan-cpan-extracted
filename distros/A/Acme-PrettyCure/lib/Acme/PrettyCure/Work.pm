use v5.44;
use utf8;
use experimental qw(class);

# A TV series of Pretty Cure: its title, when it was on air, its girls and its fairies. The data is
# `%SERIES` of Acme::PrettyCure::Data.
class Acme::PrettyCure::Work;

use Time::Piece ();
use Acme::PrettyCure::Data;
use Acme::PrettyCure::Fairy;

# The name of the series in Acme::PrettyCure::Data (First, Smile, ...).
field $name :param :reader;
field $data = Acme::PrettyCure::Data->series($name) // die "can't find $name at pretty cure\n";

method title  { $data->{title} }
method number { $data->{number} }

# The number of episodes: undef while it is on air.
method episodes { $data->{episodes} }

# A day of YYYY-MM-DD, as Time::Piece. Lexical: only the methods here call it, with ->&.
my method day ($ymd) { Time::Piece->strptime($ymd, '%Y-%m-%d') }

# The days of the first and the last episodes, as Time::Piece. The last is undef while it is on air.
method first_aired { $self->&day($data->{on_air}[0]) }

method last_aired {
    my $last = $data->{on_air}[1];
    return defined $last ? $self->&day($last) : undef;
}

# Whether it was on air on the day (a Time::Piece, or YYYY-MM-DD), from the first to the last episode;
# while it is on air, from the first episode on.
method is_on_air ($day) {
    my $ymd = ref $day ? $day->ymd : $day;
    my ($first, $last) = $data->{on_air}->@*;
    return $first le $ymd && (!defined $last || $ymd le $last);
}

# The names of its girls (Acme::PrettyCure::Girl::<name>).
method member_names { $data->{members}->@* }

# Its girls, as new objects.
method girls {
    require Acme::PrettyCure;
    return Acme::PrettyCure->_get($self->member_names);
}

# Its fairies: the partners of the girls, in the order of the girls, then the fairies of the team.
method fairies {
    my (@fairies, %seen);
    for my $girl ($self->member_names) {
        my $fairy = Acme::PrettyCure::Data->girl($girl)->{fairy} // next;
        push @fairies, Acme::PrettyCure::Fairy->new(name => $fairy, partner => $girl)
            unless $seen{$fairy}++;
    }
    push @fairies, map { Acme::PrettyCure::Fairy->new(name => $_) }
        grep { !$seen{$_}++ } ($data->{fairies} // [])->@*;
    return @fairies;
}

# All the series, in the order they were on air.
sub all ($class) {
    map { $class->new(name => $_) } Acme::PrettyCure::Data->series_names;
}

# The series on air on the day (today by default). Between two series, or after the last one in the
# data, the one aired last before the day. Before the first one, none.
sub on ($class, $day = undef) {
    my $ymd = !defined $day ? Time::Piece::localtime()->ymd : ref $day ? $day->ymd : $day;
    my ($work) = grep { $_->first_aired->ymd le $ymd } reverse $class->all;
    return $work;
}

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Work - プリキュアの作品（テレビシリーズ）

=head1 SYNOPSIS

  my $work = Acme::PrettyCure->work('HeartCatch');
  say $work->title;               # ハートキャッチプリキュア!
  say $work->number;              # 7
  say $work->episodes;            # 49
  say $work->first_aired->ymd;    # 2010-02-07
  say $work->last_aired->ymd;     # 2011-01-30
  my @girls   = $work->girls;
  my @fairies = $work->fairies;   # シプレ, コフレ, ポプリ, コロン

  my $then = Acme::PrettyCure::Work->on('2010-03-01');   # その日に放送中の作品

=head1 DESCRIPTION

作品のタイトル、シリーズでの通算の番号、話数、放送期間（テレビ朝日での初回と最終回）、キャラクター、妖精。データは L<Acme::PrettyCure::Data>。

放送中の作品は、最終回の日と話数がまだ無いので、C<last_aired> と C<episodes> が undef を返し、C<is_on_air> は初回から後のどの日にも真を返す。

C<is_on_air($day)> はその日に放送中か、C<fairies> はキャラクターのパートナーの妖精と、チームの妖精（L<Acme::PrettyCure::Fairy>）。C<< Acme::PrettyCure::Work->all >> はすべての作品、C<on($day)> はその日に放送中の作品（作品の間の日は、その前の作品）。

=cut
