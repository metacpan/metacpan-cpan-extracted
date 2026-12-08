# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use utf8;
use experimental qw(class);

class Acme::PrettyCure::Girl::CureMiracle :isa(Acme::PrettyCure::Girl);

# The spell of the magic users, with a wish: by default the one of the ending of the series.
method cure_up_rapapa ($wish = '今日もいい日になあれ') { "キュアップ・ラパパ! $wish!" }
