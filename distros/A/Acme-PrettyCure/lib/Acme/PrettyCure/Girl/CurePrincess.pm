# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use utf8;
use experimental qw(class);

class Acme::PrettyCure::Girl::CurePrincess :isa(Acme::PrettyCure::Girl);

# Hime is the princess of the Blue Sky Kingdom, and has the long name of a princess.
method full_name { 'ヒメルダ・ウインドウ・キュアクイーン・オブ・ザ・ブルースカイ' }
