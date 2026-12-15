package main;
use 5.020;
use strict;
use warnings;
use Test2::V0 qw(!within);
use FindBin   qw($Bin);
use lib "$Bin/lib";
use Fixture                         qw(read_fixture num within eps same_error_kind);
use Math::RiceMath::EllipticModular qw(eisenstein_e4 eisenstein_e6 modular_discriminant klein_j
    weierstrass_g2 weierstrass_g3 weierstrass_p weierstrass_p_prime weierstrass_zeta weierstrass_sigma);
my $C    = "Math::RiceMath::EllipticModular::Complex";
my %call = map { $_ => Math::RiceMath::EllipticModular->can($_) }
    qw(eisenstein_e4 eisenstein_e6 modular_discriminant klein_j weierstrass_g2 weierstrass_g3
    weierstrass_p weierstrass_p_prime weierstrass_zeta weierstrass_sigma);
my $replayed = 0;

# Given an oracle row, when called, then its value or Rust error class agrees.
sub check_row {
    my ( $f, $arg, $status, $values, $f32 ) = @_;
    my $got = eval {
        my $v = $call{$f}->( @{$arg} );
        Math::RiceMath::EllipticModular::Error::NoValue->throw( reason => "f32 overflow" )
            if $f32
            && ( abs( $v->re ) > 3.4028234663852886e38 || abs( $v->im ) > 3.4028234663852886e38 );
        $v;
    };
    my $err = $@;
    $replayed++;
    if ( $status ne q{-} ) {
        return ref($err) && same_error_kind( $status, $err ) ? () : "$f: want $status, got $err";
    }
    return "$f: $err" if $err ne q{};
    my ( $re, $im, $scale, $k, @x ) = @{$values};
    my $bound = num($scale) * num($k) * eps($f32);
    for my $v ( [ $re, $im ], ( @x ? ( \@x ) : () ) ) {
        my $diff = $got->sub( $C->new( map { num($_) } @{$v} ) )->abs;
        return "$f: error $diff > $bound" if !within( $diff, $bound );
    }
    return;
}
for my $f32 ( 0, 1 ) {
    my $suffix = $f32 ? "_f32" : q{};
    my @fail;
    for my $r ( @{ read_fixture("$Bin/fixtures/values$suffix.tsv") } ) {
        my $f = $r->{function};
        next if !exists $call{$f};
        push @fail,
            check_row( $f, [ $C->new( num( $r->{a} ), num( $r->{a_im} ) ) ],
            $r->{error}, [ @{$r}{qw(o o_im scale k)} ], $f32 );
    }
    for my $kind (qw(weierstrass weierstrass_zeta)) {
        open my $fh, "<", "$Bin/fixtures/$kind$suffix.tsv" or die "$!\n";
        my @lines = <$fh>;
        close $fh;
        for my $line (@lines) {
            next if $line =~ /\A\#/x;
            chomp $line;
            my @v = split /\t/x, $line, -1;
            my @names
                = $kind eq "weierstrass_zeta" ? qw(weierstrass_zeta weierstrass_sigma)
                : $v[0] eq "weierstrass_g2"   ? qw(weierstrass_g2 weierstrass_g3)
                :                               qw(weierstrass_p weierstrass_p_prime);
            for my $j ( 0, 1 ) {
                my @arg = ( $C->new( map { num($_) } @v[ 3, 4 ] ) );
                unshift @arg, $C->new( map { num($_) } @v[ 1, 2 ] ) if $names[$j] !~ /_g[23]\z/x;
                my $offset = 6 + $j * ( $kind eq "weierstrass_zeta" ? 6 : 4 );
                my $status
                    = $v[5] eq "ok" ? q{-} : $v[5] eq "NoValue" ? $v[5] : "InvalidInput:$v[5]";
                my $end = $offset + ( $kind eq "weierstrass_zeta" ? 5 : 3 );
                push @fail,
                    check_row( $names[$j], \@arg, $status, [ @v[ $offset .. $end ] ], $f32 );
            }
        }
    }
    is \@fail, [], "Given fixture rows, when replayed, then Rust bounds and errors $suffix";
}
note "replayed $replayed function rows";
is $replayed, 420, "all selected function rows replayed";
my $i   = $C->new(  0,   1 );
my $rho = $C->new( -0.5, sqrt(3) / 2 );

# Given special lattices, when evaluated, then the modular values have their defining limits.
ok eisenstein_e4($rho)->abs < 64 * eps(0),             "E4 at rho";
ok eisenstein_e6($i)->abs < 64 * eps(0),               "E6 at i";
ok abs( klein_j($i)->re - 1728 ) < 64 * eps(0) * 1728, "j at i";
ok modular_discriminant($i)->re > 0,                   "Delta at i";
ok weierstrass_g2($rho)->abs < 1e-10,                  "g2 at rho";
ok weierstrass_g3($i)->abs < 1e-10,                    "g3 at i";
for my $f (qw(weierstrass_p weierstrass_p_prime weierstrass_zeta)) {
    my $err = dies { $call{$f}->( $C->zero, $i ) };
    ok same_error_kind( "NoValue", $err ), "$f origin pole";
}
ok weierstrass_sigma( $C->zero, $i )->eq_exact( $C->zero ), "sigma origin zero";
for my $f ( sort keys %call ) {
    ok( Math::RiceMath::EllipticModular->can($f), "$f facade export" );
}
done_testing;
1;
