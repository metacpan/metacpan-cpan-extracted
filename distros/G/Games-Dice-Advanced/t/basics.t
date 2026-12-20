use strict;
use warnings;
use Test::More;
use Test::Exception;

use Games::Dice::Advanced;

my $die1 = Games::Dice::Advanced->new(3);
my $die2 = Games::Dice::Advanced->new(2);

ok(
    (!grep { $_ != 3 } map { Games::Dice::Advanced->roll(3) } (1..5)),
    "class method: can roll constants"
);

ok(
    (!grep { $_ != 5 } map { Games::Dice::Advanced->roll(3,2) } (1..5)),
    "class method: can add constants"
);

ok(
    (!grep { $_ != 5 } map { Games::Dice::Advanced->roll($die1, $die2) } (1..5)),
    "class method: can roll pre-defined dice"
);

$die1 = Games::Dice::Advanced->new('d6');
my @data = map { $die1->roll() } (1..10000);
ok(
    (!grep { $_ < 1 || $_ > 6 || $_ != int($_) } @data),
    "object method: dN returns values in the right range"
);

$die1 = Games::Dice::Advanced->new('d6', 2);
@data = map { $die1->roll() } (1..10000);
ok(
    (!grep { $_ < 2 || $_ > 12 || $_/2 != int($_/2) } @data),
    "M * dN returns values in the right range"
);

$die1 = Games::Dice::Advanced->new('2d6');
@data = map { $die1->roll() } (1..100000);
ok(
    (!grep { $_ < 2 || $_ > 12 } @data),
    "MdN returns values in the right range"
);

my @distrib = (); $distrib[$_]++ foreach (@data);
ok(
    $distrib[2] != 0 &&
    $distrib[7] != 0 &&
    $distrib[7] > $distrib[2],
    "we're really calling rand()"
);

$die1 = Games::Dice::Advanced->new(sub { int(1+rand(4)) ** 2 });
@data = map { $die1->roll() } (1..10000);
ok(
    (!grep { $_ != 1 && $_ != 4 && $_ != 9 && $_ != 16 } @data),
    "sub{} returns correct values"
);

# non-numeric
$die1 = Games::Dice::Advanced->new(sub { return 'XYZ' });
ok(
    $die1->roll() eq 'XYZ',
    "non-numeric sub{} returns correct value"
);

# float
$die1 = Games::Dice::Advanced->new(sub { return 3.14 });
ok(
    $die1->roll() == 3.14,
    "floating point sub{} returns correct value"
);

$die1 = Games::Dice::Advanced->new(sub {
    my @alphas = qw(C D E F G A B);
    return $alphas[int rand @alphas];
}, 5);
dies_ok(
    sub { $die1->roll(); },
    "refuse to multiply non-numeric results"
);

$die1 = Games::Dice::Advanced->new(sub {
    my @numerics = qw(1.2 3 -2.9e97);
    return $numerics[int rand @numerics];
}, 5);
lives_ok(
    sub { $die1->roll() for (1..100); },
    "but can multiply floats"
);

done_testing;
