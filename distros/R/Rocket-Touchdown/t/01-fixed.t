#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Math::BigInt;
use Rocket::Touchdown::Fixed;

# The arithmetic against integers of any size, and the published vectors.

my $ONE = Math::BigInt->new(2)->bpow(32);
my @edge = (0, 1, -1, 2, -2, 1 << 31, -(1 << 31), (1 << 32) - 1, 1 << 32, -(1 << 32), (1 << 32) + 1,
            3 * 2 ** 32 + 12345, -7 * 2 ** 32 - 999, 1 << 46, -(1 << 46));
my @word = Rocket::Touchdown::Fixed::random(2026, 400);
my @some = map { my $w = $_; my $v = $w >> (8 + $w % 40); $w & 1 << 5 ? -$v : $v } @word;

sub product {
    my ($x, $y) = @_;
    my $p = Math::BigInt->new($x)->bmul(Math::BigInt->new($y))->badd(Math::BigInt->new(2)->bpow(31));
    return $p->bdiv($ONE) if $p->sign eq '+';
    # the floor below zero, by a division above it: what bdiv makes of a negative
    # number is not the same in every Math::BigInt
    return $p->bneg->badd($ONE)->bdec->bdiv($ONE)->bneg;
}

sub fits { return $_[0]->copy->babs->bcmp(Math::BigInt->new(2)->bpow(62)) < 0 }

subtest 'the product' => sub {
    my ($tried, $wrong) = (0, 0);
    for my $x (@edge, @some[ 0 .. 60 ]) {
        for my $y (@edge, @some[ 61 .. 120 ]) {
            my $want = product($x, $y);
            next unless fits($want);
            $tried++;
            next if $want->bcmp(Rocket::Touchdown::Fixed::mul($x, $y)) == 0;
            $wrong++;
            diag("$x times $y is not $want");
        }
    }
    cmp_ok($tried, '>', 4000, "$tried products were tried");
    is($wrong, 0, 'and each was the exact product, rounded to nearest');
};

subtest 'the quotient' => sub {
    my ($tried, $wrong) = (0, 0);
    for my $x (@edge, @some[ 0 .. 60 ]) {
        for my $y (grep { $_ } @edge, @some[ 61 .. 120 ]) {
            my $n = Math::BigInt->new($x)->babs->bmul($ONE);
            my $want = $n->bdiv(Math::BigInt->new($y)->babs);
            next unless fits($want);
            $want->bneg if ($x < 0) != ($y < 0);
            $tried++;
            next if $want->bcmp(Rocket::Touchdown::Fixed::div($x, $y)) == 0;
            $wrong++;
            diag("$x over $y is not $want");
        }
    }
    cmp_ok($tried, '>', 3000, "$tried quotients were tried");
    is($wrong, 0, 'and each was the exact quotient, towards zero');
    ok(!eval { Rocket::Touchdown::Fixed::div(1, 0); 1 }, 'there is no dividing by zero');
    like($@, qr/division by zero/, 'and it says so');
};

subtest 'the square root' => sub {
    my $wrong = 0;
    for my $n (0 .. 40, (map { $_ * $_, $_ * $_ + 1, $_ * $_ - 1 } 1000, 65_535, 65_536, 4_294_967_295),
               18_446_744_073_709_551_615, @word[ 0 .. 100 ], map { $_ >> 20 } @word) {
        my $root = Rocket::Touchdown::Fixed::isqrt($n);
        my $r = Math::BigInt->new($root);
        my $big = Math::BigInt->new("$n");
        $wrong++ unless $r->copy->bpow(2)->bcmp($big) <= 0 && $r->copy->badd(1)->bpow(2)->bcmp($big) > 0;
    }
    is($wrong, 0, 'of an integer is exact');
    my $off = 0;
    for my $v (map { $_ >> 3 + $_ % 50 } @word) {
        my $got = Rocket::Touchdown::Fixed::sqrt($v) / 2 ** 32;
        my $want = sqrt($v / 2 ** 32);
        my $by = abs($got - $want) / ($want || 1);
        $off = $by if $by > $off && $v > 2 ** 16;
    }
    cmp_ok($off, '<', 2 ** -24, 'of a number is good');
    is(Rocket::Touchdown::Fixed::sqrt(4 << 32), 2 << 32, 'of four is two');
    is(Rocket::Touchdown::Fixed::sqrt(0), 0, 'of nothing is nothing');
    is(Rocket::Touchdown::Fixed::sqrt(-5), 0, 'and so is one there is none of');
};

subtest 'lengths and directions' => sub {
    my ($length, $across) = (0, 0);
    for my $i (0 .. 150) {
        my ($x, $y) = @some[ 2 * $i, 2 * $i + 1 ];
        my ($n, $ex, $ey) = Rocket::Touchdown::Fixed::unit($x, $y);
        my $want = sqrt($x ** 2 + $y ** 2);
        next if $want < 2 ** 10;
        my $by = abs($n / $want - 1);
        $length = $by if $by > $length;
        for ([ $ex, $x ], [ $ey, $y ]) {
            my $off = abs($_->[0] / 2 ** 32 - $_->[1] / $want);
            $across = $off if $off > $across;
        }
        is(Rocket::Touchdown::Fixed::hypot($x, $y), $n, 'the two agree') if $i < 3;
    }
    cmp_ok($length, '<', 2e-3, 'a length is good, least so where there are few digits');
    cmp_ok($across, '<', 1e-8, 'a direction is good');
    is_deeply([ Rocket::Touchdown::Fixed::unit(0, 0) ], [ 0, 0, 1 << 32 ], 'nothing points up');
    is_deeply([ Rocket::Touchdown::Fixed::unit(3 << 32, -4 * 2 ** 32) ], [ 5 << 32, Rocket::Touchdown::Fixed::div(3, 5), -Rocket::Touchdown::Fixed::div(4, 5) ],
        'three and four are five');
};

subtest 'the functions' => sub {
    my %worst;
    my $keep = sub { my ($of, $off) = @_; $off = abs $off; $worst{$of} = $off if $off > ($worst{$of} // 0) };
    for my $i (-2000 .. 2000) {
        my $a = $i * 0.0071;
        my $raw = int($a * 2 ** 32);
        my $x = $raw / 2 ** 32;
        $keep->(sin => Rocket::Touchdown::Fixed::sin($raw) / 2 ** 32 - sin $x);
        $keep->(cos => Rocket::Touchdown::Fixed::cos($raw) / 2 ** 32 - cos $x);
        my ($p, $q) = (sin($x) * 77, cos($x) * 77);
        my $lean = Rocket::Touchdown::Fixed::lean(int($p * 2 ** 32), int($q * 2 ** 32)) / 2 ** 32;
        $keep->(lean => $lean - atan2($p, $q)) if abs(abs($lean) - 3.1415926) > 0.01;
        next if $x < -13 || $x > 13;
        $keep->(exp => (Rocket::Touchdown::Fixed::exp($raw) / 2 ** 32 - exp $x) / ($x > 0 ? exp $x : 1));
    }
    cmp_ok($worst{sin}, '<', 2e-9, 'sine');
    cmp_ok($worst{cos}, '<', 2e-9, 'cosine');
    cmp_ok($worst{lean}, '<', 2e-9, 'lean');
    cmp_ok($worst{exp}, '<', 2e-9, 'the exponential');
    is(Rocket::Touchdown::Fixed::exp(0), 1 << 32, 'e to nothing is one, exactly');
    is(Rocket::Touchdown::Fixed::exp(-100 * 2 ** 32), Rocket::Touchdown::Fixed::exp(-22 * 2 ** 32), 'held below');
    is(Rocket::Touchdown::Fixed::exp(100 << 32), Rocket::Touchdown::Fixed::exp(20 << 32), 'and above');
    is(Rocket::Touchdown::Fixed::lean(0, 0), 0, 'nothing leans nowhere');
    is(Rocket::Touchdown::Fixed::lean(0, -5 * 2 ** 32), 13_493_037_705, 'straight down is pi');
    my $ground = Rocket::Touchdown::Fixed::density(0) / 2 ** 32;
    cmp_ok(abs($ground - 1.225), '<', 1e-9, 'the air at the pad');
    cmp_ok(abs(Rocket::Touchdown::Fixed::density(8500 << 32) / 2 ** 32 - 1.225 / exp 1), '<', 1e-8, 'and 8500 m up');
    is(Rocket::Touchdown::Fixed::density(-9 * 2 ** 32), Rocket::Touchdown::Fixed::density(0), 'and below it');
};

subtest 'text' => sub {
    for my $case ([ '0', 0 ], [ '1', 1 << 32 ], [ '-1', -(1 << 32) ], [ '+2.5', 5 << 31 ], [ '.5', 1 << 31 ],
                  [ '3.', 3 << 32 ], [ '999999999', 999_999_999 << 32 ], [ '-0.25', -(1 << 30) ],
                  [ '0.1234565', Rocket::Touchdown::Fixed::parse('0.123457') ],
                  [ '0.1234564', Rocket::Touchdown::Fixed::parse('0.123456') ],
                  [ '0.12345649999', Rocket::Touchdown::Fixed::parse('0.123456') ]) {
        is(Rocket::Touchdown::Fixed::parse($case->[0]), $case->[1], "'$case->[0]'");
    }
    for my $not ('', '-', '.', '1e3', '1.2.3', '1.2x', ' 1', '1 ', 'ten', '1234567890', '--1', '0x10', "1\n") {
        is(Rocket::Touchdown::Fixed::parse($not), undef, "not '$not'");
    }
    my $bad = 0;
    for my $word (@word) {
        my $micro = $word % 2_000_000_000_000 - 1_000_000_000_000;
        my $text = sprintf '%s%d.%06d', $micro < 0 ? '-' : '', int(abs($micro) / 1e6), abs($micro) % 1_000_000;
        $text =~ s/\.?0+\z// if $text =~ m/\./;
        my $raw = Rocket::Touchdown::Fixed::parse($text);
        $bad++ if Rocket::Touchdown::Fixed::text($raw) ne $text || Rocket::Touchdown::Fixed::to_micro($raw) != $micro;
    }
    is($bad, 0, 'what came from text goes back to the same text');
    is(Rocket::Touchdown::Fixed::text(0), '0', 'zero is 0');
    is(Rocket::Touchdown::Fixed::text(-1), '0', 'and so is next to nothing below it');
    is(Rocket::Touchdown::Fixed::text(1200 << 32), '1200', 'a whole number keeps its noughts');
    is_deeply([ Rocket::Touchdown::Fixed::read_text('012.50') ], [ 25 << 31, '12.5' ], 'a text has one spelling');
    is_deeply([ Rocket::Touchdown::Fixed::read_text('x') ], [], 'what is no number has none');
    is_deeply([ Rocket::Touchdown::Fixed::read_text(undef) ], [], 'nor has nothing');
    is(Rocket::Touchdown::Fixed::number(3 << 31), 1.5, 'a raw value as a number');
};

subtest 'chance' => sub {
    # splitmix64 from 0 gives e220a8397b1dcdaf 6e789e6aa1b965f4 06c45d188009454f
    # f88bb8a8724c81ec, and xoshiro256** goes on from those
    is_deeply([ map { sprintf '%016x', $_ } Rocket::Touchdown::Fixed::random(0, 3) ],
        [ '99ec5f36cb75f2b4', 'bf6e1f784956452a', '1a5f849d4933e6e0' ], 'the published sequence');
    my @n = map { $_ / 2 ** 32 } Rocket::Touchdown::Fixed::normal(7, 20_000);
    my ($sum, $square, $most) = (0, 0, 0);
    for (@n) { $sum += $_; $square += $_ ** 2; $most = abs if abs > $most }
    cmp_ok(abs($sum / @n), '<', 0.03, 'the deviate has mean 0');
    cmp_ok(abs($square / @n - 1), '<', 0.03, 'and variance 1');
    cmp_ok($most, '<', 3, 'and is never past 3');
};

subtest 'the fingerprint' => sub {
    is(sprintf('%016x', Rocket::Touchdown::Fixed::hash()), 'cbf29ce484222325', 'of nothing');
    # FNV-1a of the bytes "foobar\0\0", which as a little endian word is this
    my $h = Math::BigInt->new('0xcbf29ce484222325');
    my $two64 = Math::BigInt->new(2)->bpow(64);
    for my $byte (map { ord } split //, "foobar\0\0") {
        $h->bxor($byte)->bmul(Math::BigInt->new('0x100000001b3'))->bmod($two64);
    }
    my $word = unpack 'Q<', "foobar\0\0";
    is(Rocket::Touchdown::Fixed::hash($word), $h->bstr, 'of a word is FNV-1a of its bytes, low first');
    isnt(Rocket::Touchdown::Fixed::hash(1, 2), Rocket::Touchdown::Fixed::hash(2, 1), 'and the order counts');
};

done_testing;
