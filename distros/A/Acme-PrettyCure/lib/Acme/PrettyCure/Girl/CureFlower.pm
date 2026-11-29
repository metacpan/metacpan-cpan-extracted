# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use experimental qw(class);

class Acme::PrettyCure::Girl::CureFlower :isa(Acme::PrettyCure::Girl);

use Time::Piece ();

# She transforms only on the holy night.
method transform (@buddies) {
    my $now = Time::Piece::localtime();
    die "CureFlower can transform only holy night\n" unless $now->mon == 12 && $now->mday == 24;
    return $self->SUPER::transform(@buddies);
}
