# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use experimental qw(class);
class Acme::PrettyCure::Girl::CureEarth :isa(Acme::PrettyCure::Girl);

# Asumi was born of the earth just now, and looks 20 years old: she has no age, but an apparent one.
method apparent_age { 20 }
