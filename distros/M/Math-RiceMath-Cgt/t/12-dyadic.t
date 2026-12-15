#!/usr/bin/env perl

use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use lib File::Spec->catdir( $Bin, 'lib' );

# Load at runtime so perl -c also works without the optional test dependency.
require Test2::V0;
Test2::V0->import;

require Fixture;
Fixture->import(qw(read_rows close_abs close_rel));
require Math::RiceMath::Cgt::Dyadic;

my $D  = 'Math::RiceMath::Cgt::Dyadic';
my $IM = 'Math::RiceMath::Cgt::Error::InvalidInput';
my $NV = 'Math::RiceMath::Cgt::Error::NoValue';

sub d { my ($text) = @_; return $D->from_string($text) }

sub fails_with {
    my ( $class, $code ) = @_;
    my $got = eval { $code->(); 1 } ? undef : $@;
    return ref($got) && $got->isa($class);
}

is( $D->new( 0, 1000 )->exponent, 0, 'zero reduces at a large exponent' );
my $invalid = $IM->new( name => 'exp', reason => 'too large' );
is( [ $invalid->kind, $invalid->name, $invalid->reason, $invalid->message ],
    [ 'InvalidInput', 'exp',          'too large',      'invalid input exp: too large' ],
    'error fields'
);
my $infinity = 'inf' + 0;
ok( !close_rel( $infinity,  1,         0.1 ), 'relative tolerance rejects infinite result' );
ok( !close_rel( 1,          $infinity, 0.1 ), 'relative tolerance rejects infinite reference' );
ok( !close_rel( -$infinity, $infinity, 0.1 ), 'relative tolerance rejects opposite infinities' );

# Edge inputs of the Rust unit tests, one test per function.
is( $D->new( 12, 3 ) . q{}, '3/2', 'new: lowest terms' );
ok( fails_with( $IM, sub { $D->new( 1, 63 ) } ), 'new: exp above 62 is InvalidInput' );
is( $D->new( 2, 63 ) . q{},      '1/4611686018427387904',         'new: reduces before the check' );
is( $D->new( 0, 9 ) . q{},       '0',                             'new: zero at any exponent' );
is( $D->from_int(-3)->numerator, -3,                              'from_int' );
is( d('-9223372036854775808')->numerator, '-9223372036854775808', 'numerator: i64 minimum' );
is( d('1/4611686018427387904')->exponent, 62,                     'exponent: 62' );
ok( d('-8/4')->is_integer && !d('1/2')->is_integer, 'is_integer' );
is( d('-5/8')->floor, -1, 'floor: negative fraction' );
is( d('7/2')->floor,   3, 'floor: positive fraction' );

for my $bad ( q{}, '1/3', 'x', '1/0', '1/', '/2', '99999999999999999999' ) {
    ok( fails_with( $IM, sub { d($bad) } ), "from_string rejects '$bad'" );
}
is( d('3/4')->checked_add( d('1/4') ) . q{}, '1', 'checked_add' );
ok( !defined $D->from_int(9223372036854775807)->checked_add( $D->one ), 'checked_add: overflow' );
is( d('9223372036854775807/4')->checked_add( d('1/4') ) . q{},
    '2305843009213693952', 'checked_add: wide' );
is( d('3/4')->checked_sub( d('7/8') ) . q{}, '-1/8', 'checked_sub' );
is( d('5/2')->checked_neg . q{},             '-5/2', 'checked_neg' );
ok( !defined $D->from_int( -9223372036854775807 - 1 )->checked_neg, 'checked_neg: i64 minimum' );
is( d('5/2')->checked_half . q{}, '5/4', 'checked_half' );
ok( !defined d('1/4611686018427387904')->checked_half, 'checked_half: exponent 63' );
is( d('6')->checked_half . q{},          '3',    'checked_half: even integer' );
is( d('1/2')->try_add( d('1/2') ) . q{}, '1',    'try_add' );
is( d('1/2')->try_sub( d('1/2') ) . q{}, '0',    'try_sub' );
is( d('1/2')->try_neg . q{},             '-1/2', 'try_neg' );
is( d('1/2')->try_half . q{},            '1/4',  'try_half' );
ok( fails_with( $NV, sub { $D->from_int( -9223372036854775807 - 1 )->try_neg } ),
    'try_neg: NoValue' );
ok( fails_with( $NV, sub { $D->from_int(9223372036854775807)->try_add( $D->one ) } ),
    'try_add: NoValue' );
ok( fails_with( $NV, sub { $D->from_int( -9223372036854775807 - 1 )->try_sub( $D->one ) } ),
    'try_sub: NoValue' );
ok( fails_with( $NV, sub { d('1/4611686018427387904')->try_half } ), 'try_half: NoValue' );
is( [ map {"$_"} sort { $a <=> $b } map { d($_) } qw(1/2 -3 5/8 0 -1/4611686018427387904) ],
    [qw(-3 -1/4611686018427387904 0 1/2 5/8)], 'order' );
ok( $D->from_int(9223372036854775807) > d('9223372036854775807/2'), 'order: i64 maximum' );
is( $NV->new( reason => 'r' ) . q{}, 'no value: r', 'error text: NoValue' );
is( $IM->new( name   => 'a', reason => 'x' ) . q{}, 'invalid input a: x',
    'error text: InvalidInput' );

# Replay: every fixture row is read; every dyadic text in them round-trips.
my %count;
my $replayed = 0;
my %want     = (
    File::Spec->catfile( $Bin, 'fixtures', 'exact.tsv' )        => 1961,
    File::Spec->catfile( $Bin, 'fixtures', 'green_graph.tsv' )  => 45,
    File::Spec->catfile( $Bin, 'fixtures', 'hex_games.tsv' )    => 53,
    File::Spec->catfile( $Bin, 'fixtures', 'nim128.tsv' )       => undef,
    File::Spec->catfile( $Bin, 'fixtures', 'nim_log.tsv' )      => undef,
    File::Spec->catfile( $Bin, 'fixtures', 'nim_variants.tsv' ) => undef,
);
for my $file ( sort keys %want ) {
    my $rows = read_rows($file);
    is( scalar @{$rows}, $want{$file}, "rows of $file" ) if defined $want{$file};
    ok( scalar @{$rows} > 0, "rows read: $file" );
    $count{$file} = $rows;
    $replayed += scalar @{$rows};
}
my %arg_dyadic
    = map { $_ => 1 } qw(birthday sign_expansion thermograph_of_number canonical_options);
my $texts = 0;
my @fail;
for my $row ( @{ $count{ File::Spec->catfile( $Bin, 'fixtures', 'exact.tsv' ) } } ) {
    my ( $f, @text ) = ( $row->{function} );
    my @args = split /;/xms, defined $row->{args} ? $row->{args} : q{};
    push @text, $args[0]                    if $arg_dyadic{$f};
    push @text, grep { $_ ne 'none' } @args if $f eq 'simplest_between';
    push @text, ( split /;/xms, $row->{o} )[0] if $f eq 'from_sign_expansion' && defined $row->{o};
    push @text, $row->{o} if $f eq 'simplest_between' && defined $row->{o};
    for my $t (@text) {
        $texts++;
        my $got = eval { d($t)->to_string };
        push @fail, "$f $t" if !defined $got || $got ne $t;
    }
}
is( \@fail, [], 'every dyadic text of the fixtures round-trips' );
ok( $texts > 200,                                                 "dyadic texts replayed: $texts" );
ok( close_abs( 1, 1, 0 ) && close_rel( 'inf' + 0, 'inf' + 0, 0 ), 'tolerance subs' );
diag("rows read: $replayed");

done_testing();
