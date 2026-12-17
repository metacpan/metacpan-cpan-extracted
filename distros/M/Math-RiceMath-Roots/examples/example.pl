#!/usr/bin/env perl
# Copyright (c) 2026 Kevin J. Rice
use strict;
use warnings;
use Carp                  qw(croak);
use Math::RiceMath::Roots qw(bisect brent newton expand_bracket);

my $square = sub { my ($x) = @_; return $x * $x - 2; };
for my $name (qw(bisect brent)) {
    my $solve  = Math::RiceMath::Roots->can($name);
    my $result = $solve->( $square, 0, 2 );
    printf "%s: root=%.12g iterations=%d evaluations=%d stop=%s\n",
        $name, @{$result}{qw(root iterations evaluations stop)};
}
my $result = newton( sub { my ($x) = @_; return ( $x * $x - 2, 2 * $x ); }, 0, 2, 1 );
printf "newton: root=%.12g iterations=%d evaluations=%d stop=%s\n",
    @{$result}{qw(root iterations evaluations stop)};
my $bracket = expand_bracket( $square, 0, 1 );
printf "expand_bracket: lo=%.12g hi=%.12g evaluations=%d\n", @{$bracket}{qw(lo hi evaluations)};
my $ok = eval {
    bisect( sub { my ($x) = @_; return $x * $x + 1; }, -1, 1 );
    1;
};
my $error = $@;
if ( !$ok ) {
    croak $error if !ref($error) || !$error->isa('Math::RiceMath::Roots::Error::NoSignChange');
    printf "bisect: status=%d (%s) f(lo)=%.12g f(hi)=%.12g\n",
        $error->status, $error->status_name, $error->f_lo, $error->f_hi;
}
else { croak 'Expected NoSignChange'; }
