package main;
use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use FindBin    ();
use File::Spec ();
use lib "$FindBin::Bin/lib";
use Fixture                       ();
use Math::RiceMath::Padic::Hensel qw(roots_mod_p hensel_lift hensel_lift_general
    simple_roots newton_polygon root_valuations roots_in_zp);

sub show {
    my ($x) = @_;
    return join q{:}, $x->valuation, $x->unit, $x->precision;
}

sub representative {
    my ($x) = @_;
    use integer;
    return $x->unit * $x->prime**$x->valuation;
}

sub execute {
    my ( $f, $p, $a ) = @_;
    my @a = @{$a};
    if ( $f eq 'hensel_lift' ) {
        my ( $a0, $prec ) = splice @a, 0, 2;
        return show( hensel_lift( $p, \@a, $a0, $prec ) );
    }
    my $prec = $f eq 'simple_roots' ? shift @a : 0;
    my $len  = shift @a;
    my @out  = (0) x $len;
    my $n
        = $f eq 'roots_mod_p'
        ? roots_mod_p( $p, \@a, \@out )
        : simple_roots( $p, \@a, $prec, \@out );
    return join q{;}, map { $prec ? show($_) : $_ } @out[ 0 .. $n - 1 ];
}
my ( %count, %errors );

sub check_row {
    my ( $f, $label, $error, $want, $call ) = @_;
    my $got = eval { $call->() };
    my $err = $@;
    $count{$f}++;
    if ( defined $error && $error ne q{-} ) {
        $errors{$f}++;
        ok( Fixture::error_ok( $error, $err ), "$f $label: $error" );
    }
    else {
        is( $err, q{},          "$f $label: success" );
        is( $got, $want // q{}, "$f $label: exact result" );
    }
    return;
}
for my $r (
    @{ Fixture::read_rows( File::Spec->catfile( $FindBin::Bin, 'fixtures', 'exact.tsv' ) ) } )
{
    my $f = $r->{function};
    next if $f ne 'roots_mod_p' && $f ne 'hensel_lift' && $f ne 'simple_roots';
    my @a = Fixture::fields( $r->{args} );
    check_row( $f, $r->{case}, $r->{error}, $r->{o}, sub { execute( $f, $r->{p}, \@a ) } );
}

sub replay_data {
    my ($file) = @_;
    open my $fh, '<', File::Spec->catfile( $FindBin::Bin, 'fixtures', "$file.tsv" )
        or croak "$file: $!";
    my @lines = <$fh>;
    close $fh or croak "close: $!";
    for my $line (@lines) {
        next if $line =~ m{\A\#}msx;
        chomp $line;
        my ( $f, $case, $p, $cs, @a ) = split /\t/msx, $line, -1;
        my @c = Fixture::fields($cs);
        my ( $error, $want ) = splice @a, -2;
        check_row(
            $f, $case, $error,
            $want eq q{-} ? q{} : $want,
            sub {
                if ( $f eq 'hensel_lift_general' ) {
                    my $x = hensel_lift_general( $p, \@c, @a );
                    is( $x->absolute_precision, $a[2], 'general lift absolute precision' );
                    return representative($x);
                }
                my $prec = $f eq 'roots_in_zp' ? shift @a : 0;
                my @out  = (0) x $a[0];
                my $n
                    = $f eq 'newton_polygon'  ? newton_polygon( $p, \@c, \@out )
                    : $f eq 'root_valuations' ? root_valuations( $p, \@c, \@out )
                    :                           roots_in_zp( $p, \@c, $prec, \@out );
                return join q{;},
                    map { $prec ? representative($_) : join q{:}, @{$_} } @out[ 0 .. $n - 1 ];
            }
        );
    }
    return;
}
replay_data($_) for qw(general_hensel newton roots_in_zp);
my %want = (
    roots_mod_p         => 91,
    hensel_lift         => 444,
    simple_roots        => 223,
    hensel_lift_general => 304,
    newton_polygon      => 162,
    root_valuations     => 162,
    roots_in_zp         => 60
);

for my $f ( sort keys %want ) {
    is( $count{$f}, $want{$f}, "$f: all fixture rows replayed" );
    ok( $errors{$f}, "$f: error rows replayed" );
}
subtest 'Rust edge inputs' => sub {
    is( dies { roots_mod_p( 1_048_583, [ -1, 1 ], [0] ) }->name, 'p',       'trial cap' );
    is( dies { hensel_lift( 7, [ 1, -2, 1 ], 1, 5 ) }->kind,     'NoValue', 'double root' );
    my @out = (0) x 6;
    is( simple_roots( 7, [ -1, 0, 0, 0, 0, 0, 1 ], 5, \@out ), 6,       'six unit roots' );
    is( show( hensel_lift_general( 2, [ 0, 1 ], 0, 1, 8 ) ),   '8:0:0', 'exact zero root' );
    is( newton_polygon( 2, [ 4, 0, 1 ], \@out ),           2, 'polygon skips zero coefficient' );
    is( root_valuations( 2, [ 0, 0, 4, 0, 1, 0 ], \@out ), 1, 'zero roots omitted' );
    is( roots_in_zp( 2, [ -17, 0, 1 ], 8, \@out ),         2, 'nonunit derivatives' );
};
my $total = 0;
$total += $_ for values %count;
diag("replayed $total rows");
done_testing;
1;
