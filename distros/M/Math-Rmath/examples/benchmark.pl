#!/usr/bin/env perl
use v5.36;
use Time::HiRes qw(time);
use Math::Rmath;
my $n = shift // 1_000_000;
set_seed(123);
my $start = time;
my $v = rnorm($n);
my $sample_seconds = time-$start;
my $pointer = $v->as_native->{data_ptr};
$start = time;
$v->inplace->dnorm(log=>1)->pnorm;
my $chain_seconds = time-$start;
die 'Inplace pipeline copied its buffer' unless $pointer == $v->as_native->{data_ptr};
printf "%d observations\nrnorm: %.4fs\nnative inplace dnorm + pnorm: %.4fs\nmean: %.10f\n",
    $n,$sample_seconds,$chain_seconds,$v->mean->to_scalar;
