# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use utf8;
use experimental qw(class);

class Acme::PrettyCure::Girl::CureAmour :isa(Acme::PrettyCure::Girl);

# Ruru is an android, of the model RUR-9500.
method model_number { 'RUR-9500' }
