# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use utf8;
use experimental qw(class);

class Acme::PrettyCure::Girl::CureCustard :isa(Acme::PrettyCure::Girl);

# Himari explains sweets by science, as she always says.
method explain { 'スイーツは科学です! 説明します!' }
