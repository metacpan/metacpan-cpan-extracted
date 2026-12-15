package main;
use strict;
use warnings;
use Test2::V0;
use FindBin    ();
use File::Spec ();
use lib "$FindBin::Bin/lib";
use Fixture ();
use Math::RiceMath::Padic::Padic;
use Math::RiceMath::Padic::Convert qw(from_integer from_rational);
use Math::RiceMath::Padic::Expansion
    qw(digits from_digits to_rational mahler_coefficients mahler_values);

my $P = 'Math::RiceMath::Padic::Padic';

# A fixture value 'v:u:r' or 'v:u:r@q' (prime q instead of the row prime).
sub value {
    my ( $p,    $text ) = @_;
    my ( $body, $q )    = split /@/msx, $text, 2;
    my ( $v,    $u, $r ) = split /:/msx, $body;
    return $P->new( $q // $p, $v, $u, $r );
}

sub show {
    my ($x) = @_;
    return join q{:}, $x->valuation, $x->unit, $x->precision;
}

# One result text per function: the fields joined by ';'.
my %op = (
    from_integer  => sub { show( from_integer( $_[0], $_[1][0], $_[1][1] ) ) },
    from_rational => sub { show( from_rational( $_[0], $_[1][0], $_[1][1], $_[1][2] ) ) },
    digits        => sub {
        my @out = (0) x $_[1][1];
        my $n   = digits( value( $_[0], $_[1][0] ), \@out );
        return join q{;}, @out[ 0 .. $n - 1 ];
    },
    from_digits => sub {
        my ( $p,   $a ) = @_;
        my ( $val, @d ) = @{$a};
        return show( from_digits( $p, $val, \@d ) );
    },
    to_rational => sub {
        join q{;}, map {"$_"} to_rational( value( $_[0], $_[1][0] ) );
    },
);
my %want = (
    from_integer  => 286,
    from_rational => 281,
    digits        => 121,
    from_digits   => 107,
    to_rational   => 128
);

sub run_rows {
    my ( $rows, $ops ) = @_;
    my ( %count, %bad );
    for my $row ( @{$rows} ) {
        my $f = $ops->{ $row->{function} } or next;
        $count{ $row->{function} }++;
        my @args = Fixture::fields( $row->{args} );
        my $got  = eval { $f->( $row->{p}, \@args ) };
        my $err  = $@;
        my $ok
            = defined $row->{error} ? Fixture::error_ok( $row->{error}, $err )
            : defined $got          ? $got eq ( $row->{o} // q{} )
            :                         0;
        $bad{ $row->{function} }++ if !$ok;
    }
    return ( \%count, \%bad );
}

my $rows = Fixture::read_rows( File::Spec->catfile( $FindBin::Bin, 'fixtures', 'exact.tsv' ) );
my ( $count, $bad ) = run_rows( $rows, \%op );
my $total = 0;
for my $name ( sort keys %want ) {
    is( $count->{$name},    $want{$name}, "$name has $want{$name} rows" );
    is( $bad->{$name} // 0, 0,            "$name: every row matches" );
    $total += $count->{$name} // 0;
}

# Mahler rows: the args are the values, the buffer length is out_len, the result lists every value.
sub mahler_op {
    my ($f) = @_;
    return sub {
        my ( $p, $args, $len ) = @_;
        my @in  = map { value( $p, $_ ) } @{$args};
        my @out = map { $P->zero( $p, 0 ) } 1 .. $len;
        my $n   = $f->( \@in, \@out );
        return join q{;}, map { show($_) } @out[ 0 .. $n - 1 ];
    };
}
my %mahler = (
    mahler_coefficients => mahler_op( \&mahler_coefficients ),
    mahler_values       => mahler_op( \&mahler_values )
);
my $mrows = Fixture::read_rows( File::Spec->catfile( $FindBin::Bin, 'fixtures', 'mahler.tsv' ) );
my %mcount;
for my $row ( @{$mrows} ) {
    my $f = $mahler{ $row->{function} } or next;
    $mcount{ $row->{function} }++;
    my @args = Fixture::fields( $row->{args} );
    my $got  = eval { $f->( $row->{p}, \@args, $row->{out_len} ) };
    my $err  = $@;
    my $ok
        = defined $row->{error}
        ? Fixture::error_ok( $row->{error}, $err )
        : defined $got && $got eq $row->{o};
    $mcount{bad}{ $row->{function} }++ if !$ok;
}
for my $name ( sort keys %mahler ) {
    cmp_ok( $mcount{$name}, '>=', 100, "$name has at least 100 rows" );
    is( $mcount{bad}{$name} // 0, 0, "$name: every row matches" );
    $total += $mcount{$name};
}
diag("replayed $total rows");

subtest 'edge inputs of the Rust tests' => sub {
    is( dies { from_rational( 4, 1, 0, 0 ) }->name, 'p',       'composite p is checked first' );
    is( dies { from_rational( 5, 1, 0, 0 ) }->name, 'den',     'zero denominator' );
    is( show( from_integer( 7, -1, 3 ) ),           '0:342:3', 'minus one modulo 7^3' );
    is( show( from_integer( 5, 0, 3 ) ),            '3:0:0', 'zero keeps the absolute precision' );
    my $x   = from_integer( 5, 7, 3 );
    my @out = (0) x 62;
    is( digits( $x, \@out ),                   3,           'digit count' );
    is( [ @out[ 0 .. 2 ] ],                    [ 2, 1, 0 ], '7 = 2 + 1 * 5' );
    is( dies { digits( $x, [ 0, 0 ] ) }->name, 'out',       'short buffer' );
    is( show( from_digits( 5, -1, [ 0, 2, 1 ] ) ),
        '0:7:2', 'leading zero digit moves into the valuation' );
    is( dies { from_digits( 5, 0, [5] ) }->name, 'digits', 'digit not below p' );
    my @q = to_rational( from_rational( 7, -2, 3, 5 ) );
    is( [ map {"$_"} @q ], [ '-2', '3' ], 'rational round trip' );
    is( dies { to_rational( $P->new( 2, 130, 1, 10 ) ) }->kind, 'NoValue',    'i128 overflow' );
    is( [ map {"$_"} to_rational( $P->zero( 3, 4 ) ) ],         [ '0', '1' ], 'zero gives 0/1' );
    my @f = map { from_integer( 5, $_, 3 ) } 0, 1, 4;
    my @a = @f;
    is( mahler_coefficients( \@f, \@a ),        3,        'mahler_coefficients count' );
    is( $a[2]->unit,                            2,        'second difference of j^2' );
    is( dies { mahler_values( [], [] ) }->name, 'coeffs', 'empty input' );
};

done_testing;

1;
