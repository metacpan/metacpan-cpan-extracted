# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use utf8;
use experimental qw(class);

class Acme::PrettyCure::Girl::CureSky :isa(Acme::PrettyCure::Girl);

# What Sora always says, when someone needs a hero.
method hero_time { 'ヒーローの出番です!' }
