#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use Math::RiceMath::OptimSmall
    qw(golden brent_min cholesky_factor cholesky_logdet nelder_mead nelder_mead_work_len);

my $golden = golden( sub { ( $_[0] - 2 )**2 }, 0, 4 );
printf "golden x = %.2f\n", $golden->{x};

my $brent = brent_min( sub { ( $_[0] - 1 )**2 }, -3, 3 );
printf "brent_min x = %.2f\n", $brent->{x};

my @matrix = ( 4, 2, 2, 3 );
cholesky_factor( \@matrix, 2 );
printf "cholesky_logdet = %.4f\n", cholesky_logdet( \@matrix, 2 );

my @point = ( 0, 0 );
my @work  = (0) x nelder_mead_work_len(2);
nelder_mead( sub { ( $_[0][0] - 1 )**2 + ( $_[0][1] + 2 )**2 }, \@point, undef, \@work );
printf "nelder_mead x = %.2f %.2f\n", @point;

my $done = eval {
    golden( sub { $_[0] }, 1, 1 );
    1;
};
if ( !$done && ref $@ && $@->isa('Math::RiceMath::OptimSmall::Error::InvalidInput') ) {
    printf "error: %s in %s\n", $@->kind_name, $@->field;
}
elsif ( !$done ) {
    croak $@;
}
