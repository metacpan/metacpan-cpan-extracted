use v5.44;
use utf8;
use experimental qw(class);

# A TV series of Pretty Cure: its title, when it was on air, its girls and its fairies. The data is
# `%SERIES` of Acme::PrettyCure::Data.
class Acme::PrettyCure::Work;

use Time::Piece ();
use Acme::PrettyCure::Data;
use Acme::PrettyCure::Fairy;
use Acme::PrettyCure::I18N qw(loc);

# The name of the series in Acme::PrettyCure::Data (First, Smile, ...).
field $name :param :reader;
field $data = Acme::PrettyCure::Data->series($name) // die "can't find $name at pretty cure\n";

method title  { loc($data->{title}) }
method number { $data->{number} }

# The title of its article in ja.wikipedia.org, as Wikipedia writes it: not always its title (the
# wave dash of トロピカル〜ジュ!, and MaxHeart and FiveGoGo, which are in the articles of the series
# before them).
method wikipedia_title { $data->{wikipedia} }

# The URL of its article in ja.wikipedia.org: the title in UTF-8, with a space as "_" and the rest
# percent-encoded but the unreserved characters of RFC 3986 and the sub-delims that Wikipedia leaves
# as they are ("!" and so on).
method wikipedia_url {
    my $path = $data->{wikipedia} =~ tr/ /_/r;
    utf8::encode($path);
    $path =~ s/([^A-Za-z0-9\-._~!*'()])/sprintf '%%%02X', ord $1/ge;
    return "https://ja.wikipedia.org/wiki/$path";
}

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

# Its movies (Acme::PrettyCure::Movie), in the order they were released: the movies of the series,
# not those across the series it is in (but AllStarMemories, which is a movie of Hugtto as well).
method movies {
    require Acme::PrettyCure::Movie;
    return map { Acme::PrettyCure::Movie->new(name => $_) }
        grep { (Acme::PrettyCure::Data->movie($_)->{series} // '') eq $name }
        Acme::PrettyCure::Data->movie_names;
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
  say $work->wikipedia_url;       # https://ja.wikipedia.org/wiki/%E3%83%8F...!
  my @girls   = $work->girls;
  my @fairies = $work->fairies;   # シプレ, コフレ, ポプリ, コロン
  my ($movie) = $work->movies;    # 映画 ハートキャッチプリキュア! 花の都でファッションショー…ですか!?

  my $then = Acme::PrettyCure::Work->on('2010-03-01');   # その日に放送中の作品

=head1 DESCRIPTION

作品のタイトル、シリーズでの通算の番号、話数、放送期間（テレビ朝日での初回と最終回）、キャラクター、妖精。データは L<Acme::PrettyCure::Data>。

放送中の作品は、最終回の日と話数がまだ無いので、C<last_aired> と C<episodes> が undef を返し、C<is_on_air> は初回から後のどの日にも真を返す。

C<wikipedia_url> は ja.wikipedia.org の作品の記事の URL（UTF-8 でパーセントエンコードした形）、C<wikipedia_title> はその記事名。記事名は Wikipedia の表記で、題名と違うことがある（トロピカル〜ジュ!の波ダッシュ、Splash Star の「☆」が無いこと）。Max Heart と 5GoGo! は独立した記事が無く、前の作品の記事（ふたりはプリキュア、Yes!プリキュア5）にまとめて書かれているので、その記事を指す。

C<is_on_air($day)> はその日に放送中か、C<fairies> はキャラクターのパートナーの妖精と、チームの妖精（L<Acme::PrettyCure::Fairy>）、C<movies> はその作品の映画（L<Acme::PrettyCure::Movie>。公開の順。オールスターズなどの作品をまたぐ映画は入らないが、HUGっと!にはオールスターズメモリーズが入る）。C<< Acme::PrettyCure::Work->all >> はすべての作品、C<on($day)> はその日に放送中の作品（作品の間の日は、その前の作品）。

=cut
