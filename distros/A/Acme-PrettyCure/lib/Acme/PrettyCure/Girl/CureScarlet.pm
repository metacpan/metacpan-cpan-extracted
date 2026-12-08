# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use utf8;
use experimental qw(class);

class Acme::PrettyCure::Girl::CureScarlet :isa(Acme::PrettyCure::Girl);

# Towa is the princess of the Hope Kingdom; 紅城 is the family name she takes in the human world.
method full_name { 'プリンセス・ホープ・ディライト・トワ' }
