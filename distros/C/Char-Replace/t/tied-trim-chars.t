#!/usr/bin/perl -w

# Tests that trim(), trim_inplace() and trim_list() read a tied $chars
# argument (get-magic runs before the defined check, once).

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use Char::Replace;

{
    package TiedChars;
    sub TIESCALAR { my ( $c, $v ) = @_; bless { v => $v, fetch => 0 }, $c }
    sub FETCH     { my $s = shift; $s->{fetch}++; $s->{v} }
    sub STORE     { $_[0]{v} = $_[1] }
}

{
    tie my $chars, 'TiedChars', '<';
    is Char::Replace::trim( '<a<', $chars ), 'a', "trim: fresh tied \$chars";
    is tied($chars)->{fetch}, 1, "trim: one FETCH";
}

{
    tie my $chars, 'TiedChars', '<';
    my $s = '<<a<';
    is Char::Replace::trim_inplace( $s, $chars ), 3, "trim_inplace: fresh tied \$chars";
    is $s, 'a', "trim_inplace: result";
}

{
    tie my $chars, 'TiedChars', '<';
    is [ Char::Replace::trim_list( [ '<a<', '<b<' ], $chars ) ], [ 'a', 'b' ], "trim_list: fresh tied \$chars";
    is tied($chars)->{fetch}, 1, "trim_list: one FETCH";
}

done_testing;
