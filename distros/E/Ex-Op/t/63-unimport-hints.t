#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use B ();

our @keys;
our (%key_len, %after_no, @warn);
BEGIN { @keys = ('Ex::Op/op', 'Ex::Op/strict') }

BEGIN { $SIG{__WARN__} = sub { push @warn, $_[0] } }

{
    use Ex::Op 'strict';
    BEGIN {
        for my $k (@keys) {
            my ($mg) = grep { $_->TYPE eq 'h' } B::svref_2object(\$^H{$k})->MAGIC;
            $key_len{$k} = $mg ? $mg->LENGTH : 'none';
        }
    }
    no Ex::Op;
    BEGIN { $after_no{$_} = exists $^H{$_} for @keys }
}

{
    use Ex::Op;
    BEGIN { $^H{'Ex::Op/strict'} = 1 }
    {
        no Ex::Op;
        no Ex::Op;
        BEGIN { $after_no{"block two $_"} = exists $^H{$_} for @keys }
    }
}

BEGIN { delete $SIG{__WARN__} }

for my $k (@keys) {
    is( $key_len{$k}, -2, "$k is stored in a block with an SV key on its hint magic" );
    is( $after_no{$k}, '', "no Ex::Op deletes $k inside the block" );
    is( $after_no{"block two $k"}, '', "... in an inner block, and a second no Ex::Op finds it gone" );
}
is( scalar keys %after_no, 4, 'every check ran at compile time' );
is_deeply( \@warn, [], 'use then no Ex::Op in a block is quiet' );

done_testing;
