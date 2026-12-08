use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

# 紅城トワ is the princess of the Hope Kingdom.
my ($haruka, $minami, $kirara, $towa) = Acme::PrettyCure->girls('GoPrincess');
is $towa->human_name, '紅城トワ',               'her name';
is $towa->full_name,  'プリンセス・ホープ・ディライト・トワ', 'her full name';
ok !$_->can('full_name'), $_->human_name . ' has none' for $haruka, $minami, $kirara;

done_testing;
