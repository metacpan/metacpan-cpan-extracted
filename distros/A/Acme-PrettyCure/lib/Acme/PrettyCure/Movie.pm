use v5.44;
use utf8;
use experimental qw(class);

# A movie of Pretty Cure: its title, the day it was released, the series it is the movie of, and its
# girls. The data is `%MOVIES` of Acme::PrettyCure::Data.
class Acme::PrettyCure::Movie;

use Time::Piece ();
use Acme::PrettyCure::Data;
use Acme::PrettyCure::I18N qw(loc);
use Acme::PrettyCure::Work;

# The name of the movie in Acme::PrettyCure::Data (HappinessChargeMovie, AllStarF, ...).
field $name :param :reader;
field $data = Acme::PrettyCure::Data->movie($name) // die "can't find $name at pretty cure\n";

method title { loc($data->{title}) }

# The day it was released, as Time::Piece.
method released { Time::Piece->strptime($data->{released}, '%Y-%m-%d') }

# The series it is the movie of (Acme::PrettyCure::Work), or undef for a movie across the series.
method work {
    my $series = $data->{series} // return;
    return Acme::PrettyCure::Work->new(name => $series);
}

# Whether it is a movie across the series (AllStarF, ...): one with a team of its own.
method is_crossover { defined Acme::PrettyCure::Data->team($name) ? true : false }

# The names of its girls (Acme::PrettyCure::Girl::<name>).
method member_names { Acme::PrettyCure::Data->members($name) }

# Its girls, as new objects.
method girls {
    require Acme::PrettyCure;
    return Acme::PrettyCure->girls($name);
}

# All the movies, in the order they were released.
sub all ($class) {
    map { $class->new(name => $_) } Acme::PrettyCure::Data->movie_names;
}

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Movie - プリキュアの映画

=head1 SYNOPSIS

  my $movie = Acme::PrettyCure->movie('HappinessChargeMovie');
  say $movie->title;              # 映画 ハピネスチャージプリキュア! 人形の国のバレリーナ
  say $movie->released->ymd;      # 2014-10-11
  say $movie->work->title;        # ハピネスチャージプリキュア!

  my $f = Acme::PrettyCure->movie('AllStarF');
  say scalar $f->girls;           # 80

=head1 DESCRIPTION

映画の題名、公開日、どの作品の映画か、キャラクター。データは L<Acme::PrettyCure::Data> の C<%MOVIES>。作品の映画（C<HappinessChargeMovie> など）と、作品をまたぐ映画（オールスターズなど。C<AllStarF> など）がある。同時上映の短編は入れていない。

C<girls> と C<member_names> は、作品をまたぐ映画では、その映画でプリキュアとして出たキャラクター（応援だけの歴代のプリキュアは入れない）。作品の映画では、その作品のキャラクター（テレビシリーズの全員）と、ゲストのキャラクター（ほかの作品のプリキュアと、キュアモフルンのような映画だけのプリキュア）。

C<work> は作品（L<Acme::PrettyCure::Work>）。作品をまたぐ映画では undef（オールスターズメモリーズは HUGっと!の映画でもあるので、HUGっと!）。C<is_crossover> は作品をまたぐ映画か。C<< Acme::PrettyCure::Movie->all >> はすべての映画を、公開の順に返す。

=cut
