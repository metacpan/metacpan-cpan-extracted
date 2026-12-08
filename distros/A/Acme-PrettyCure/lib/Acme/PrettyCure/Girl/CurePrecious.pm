# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use utf8;
use experimental qw(class);

class Acme::PrettyCure::Girl::CurePrecious :isa(Acme::PrettyCure::Girl);

# Yui punches with the energy of the rice she ate: 500 kcal, or more.
method kcal_punch ($kcal = 500) { "${kcal}キロカロリーパンチ!" }
