use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;
use experimental qw(class builtin);

# The classes of the girls take what the Moo classes of 1.0.0 took, and check it as they did (#8).

use Acme::PrettyCure;
use Acme::PrettyCure::Girl::CurePeace;
use Acme::PrettyCure::Girl::MilkyRose;
use Acme::PrettyCure::Girl::CureDream;

# A class of the user's own, outside Acme::PrettyCure::Girl::, is still that girl.
class My::Happy :isa(Acme::PrettyCure::Girl::CureHappy) {
    method greet { 'やっほー' }
}
my $happy = My::Happy->new;
is($happy->precure_name, 'キュアハッピー', 'a subclass of the user is the girl she is made from');
is($happy->greet,        'やっほー',    'with her own methods');

# The constructor takes the fields the attributes of Moo took.
is(
    Acme::PrettyCure::Girl::CurePeace->new(janken_db => ['グー'])->challenge_with_jankenpon(1),
    'ピカピカぴかりんじゃんけんぽん（グー）♪ キュアピース!',
    'CurePeace takes janken_db'
);
is(Acme::PrettyCure::Girl::MilkyRose->new(is_fairy => 1)->name, 'ミルク', 'MilkyRose takes is_fairy');
ok(Acme::PrettyCure::Girl::CureDream->new(is_precure => 1)->is_precure, 'a girl takes is_precure');
ok(builtin::is_bool(Acme::PrettyCure::Girl::CureDream->new(is_precure => 1)->is_precure),
    'which is a boolean');

# They are checked to be booleans (or 0 and 1), in the constructor too.
like(
    dies { Acme::PrettyCure::Girl::CureDream->new(is_precure => 'yes') },
    qr/\Ayes is not a boolean/,
    'new checks is_precure'
);
like(
    dies { Acme::PrettyCure::Girl::MilkyRose->new(is_fairy => 2) },
    qr/\A2 is not a boolean/,
    'new checks is_fairy'
);
like(
    dies { Acme::PrettyCure::Girl::MilkyRose->new->is_fairy('yes') },
    qr/\Ayes is not a boolean/,
    'is_fairy checks the value'
);

my $warnings = warns {
    like(
        dies { Acme::PrettyCure::Girl::CureDream->new->is_precure(undef) },
        qr/\Aundef is not a boolean/,
        'is_precure(undef) says so'
    );
};
is($warnings, 0, 'without a warning');

done_testing;
