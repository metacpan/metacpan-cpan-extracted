# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use utf8;
use experimental qw(class);

class Acme::PrettyCure::Girl::CureNyammy :isa(Acme::PrettyCure::Girl);

# Yuki is a cat, and would not say "wan" like the dogs: the name of the cats.
method cat_team { 'ニャンダフルプリキュア!' }
