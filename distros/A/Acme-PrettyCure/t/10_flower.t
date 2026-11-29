use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;
use Time::Piece ();

use Acme::PrettyCure::Girl::CureFlower;

# CureFlower transforms only on the holy night. The day is given by replacing Time::Piece::localtime.
sub on_day ($day, $code) {
    no warnings 'redefine';
    local *Time::Piece::localtime = sub { Time::Piece->strptime($day, '%Y-%m-%d') };
    return $code->();
}

my $kaoru = Acme::PrettyCure::Girl::CureFlower->new;
like(
    dies {
        on_day('2026-12-23', sub { $kaoru->transform })
    },
    qr/\ACureFlower can transform only holy night/,
    'cure flower transform ng',
);
ok(!$kaoru->is_precure, 'she is not transformed');

is_output {
    on_day('2026-12-24', sub { $kaoru->transform })
}
<<EOS, 'cure flower transform ok on the holy night';
聖なる光に輝く一輪の花、キュアフラワー！
EOS
is($kaoru->name, 'キュアフラワー', 'she is transformed');

done_testing;
