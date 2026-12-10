#!/usr/bin/perl -w

# Tests that trim() / trim_inplace() test the input after a tied $chars
# FETCH ran: a FETCH that turns the input into a ref, undef or an object
# must not have that new value stringified or forced to a string.

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use Char::Replace;

{
    package OV;
    use overload '""' => sub { "  ov  " }, fallback => 1;
    sub new { bless {}, shift }
}
{
    package TC;
    sub TIESCALAR { bless { f => $_[1] }, $_[0] }
    sub FETCH     { $_[0]{f}->(); " " }
}

our $s;
my @cases = (
    [ ref   => sub { $s = [1] },      sub { ref $s eq 'ARRAY' } ],
    [ undef => sub { $s = undef },    sub { !defined $s } ],
    [ ov    => sub { $s = OV->new },  sub { ref $s eq 'OV' } ],
);

for my $case (@cases) {
    my ( $name, $retype, $intact ) = @$case;

    $s = "  x  ";
    tie my $c, 'TC', $retype;
    is Char::Replace::trim( $s, $c ), undef, "trim: input turned $name by FETCH gives undef";

    $s = "  x  ";
    tie my $c2, 'TC', $retype;
    is Char::Replace::trim_inplace( $s, $c2 ), 0, "trim_inplace: input turned $name: nothing trimmed";
    ok $intact->(), "trim_inplace: input turned $name is left as FETCH set it";
}

{
    $s = "  x  ";
    tie my $c, 'TC', sub { $s = 42 };
    is Char::Replace::trim( $s, $c ), "42", "trim: input turned into a number is read as one";
}

done_testing;
