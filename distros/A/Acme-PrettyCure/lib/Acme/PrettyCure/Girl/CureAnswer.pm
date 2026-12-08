# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use utf8;
use experimental qw(class);

class Acme::PrettyCure::Girl::CureAnswer :isa(Acme::PrettyCure::Girl);

# Cure Answer gives her answer, when she has solved the case.
method answer { '私の答え、見せてあげる!' }
