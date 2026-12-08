# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use utf8;
use experimental qw(class);

class Acme::PrettyCure::Girl::CureLaMer :isa(Acme::PrettyCure::Girl);

# As a human, Laura leaves out her middle names.
method full_name { 'ローラ・アポロドーロス・ヒュギーヌス・ラメール' }
