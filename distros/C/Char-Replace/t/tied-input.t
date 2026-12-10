#!/usr/bin/perl -w

# Tests that every function runs get-magic on its input once, before
# deciding whether the input is defined (tied scalars, cold $1).

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use Char::Replace;

{
    package TiedIn;
    sub TIESCALAR { my ( $c, $v ) = @_; bless { v => $v, fetch => 0 }, $c }
    sub FETCH     { my $s = shift; $s->{fetch}++; $s->{v} }
    sub STORE     { $_[0]{v} = $_[1] }
}

my $map = [ (undef) x 97, "A" ];
my $exp = [ (undef) x 97, "AA" ];

{
    tie my $in, 'TiedIn', 'abc';
    my $obj = tied $in;
    is Char::Replace::replace( $in, $map ), "Abc", "replace: fresh tied input, fast path";
    is $obj->{fetch}, 1, "replace: one FETCH";
    is Char::Replace::replace( $in, $exp ), "AAbc", "replace: tied input, general path";
}

{
    tie my $in, 'TiedIn', '  abc  ';
    is Char::Replace::trim($in), "abc", "trim: fresh tied input";
    is tied($in)->{fetch}, 1, "trim: one FETCH";
}

{
    tie my $in, 'TiedIn', 'abca';
    is Char::Replace::replace_inplace( $in, $map ), 2, "replace_inplace: fresh tied input";
    is tied($in)->{v}, "AbcA", "replace_inplace: STORE got the result";
}

{
    tie my $in, 'TiedIn', '  abc ';
    is Char::Replace::trim_inplace($in), 3, "trim_inplace: fresh tied input";
    is tied($in)->{v}, "abc", "trim_inplace: STORE got the result";
}

{
    my ( @r, @t );
    tie $r[0], 'TiedIn', 'abc';
    tie $t[0], 'TiedIn', '  x ';
    is [ Char::Replace::replace_list( \@r, $map ) ], ["Abc"], "replace_list: fresh tied element";
    is [ Char::Replace::trim_list( \@t ) ], ["x"], "trim_list: fresh tied element";
    is tied( $r[0] )->{fetch}, 1, "replace_list: one FETCH";
}

{
    my @in;
    tie $in[0], 'TiedIn', 'aa';
    is [ Char::Replace::replace_inplace_list( \@in, $map ) ], [2], "replace_inplace_list: fresh tied element";
}

{
    "abc" =~ /(a.c)/ or die;
    is Char::Replace::replace( $1, $map ), "Abc", "replace: cold \$1";
}

done_testing;
