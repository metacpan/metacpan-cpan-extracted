package main;
use 5.020;
use strict;
use warnings;
use Test2::V0 qw(!within);
use FindBin   qw($Bin);
use lib "$Bin/lib";
use Fixture                         qw(read_fixture num opt within eps same_error_kind);
use Math::RiceMath::EllipticModular ();
use Math::RiceMath::EllipticModular::Complex;
use Math::RiceMath::EllipticModular::JacobiComplex;
use Math::RiceMath::EllipticModular::ModularGroup qw(reduce_tau);
use Math::RiceMath::EllipticModular::Eta;
my $C        = 'Math::RiceMath::EllipticModular::Complex';
my $replayed = 0;
my %call     = (
    jacobi_sn_complex => \&Math::RiceMath::EllipticModular::JacobiComplex::jacobi_sn_complex,
    jacobi_cn_complex => \&Math::RiceMath::EllipticModular::JacobiComplex::jacobi_cn_complex,
    jacobi_dn_complex => \&Math::RiceMath::EllipticModular::JacobiComplex::jacobi_dn_complex,
    dedekind_eta      => \&Math::RiceMath::EllipticModular::Eta::dedekind_eta,
    eisenstein_e2     => \&Math::RiceMath::EllipticModular::Eta::eisenstein_e2,
);

# One value row: the error class, or the value within k * eps * scale.
sub value_row {
    my ( $r, $f32 ) = @_;
    my @arg = ( $C->new( num( $r->{a} ), opt( $r->{a_im} ) // 0 ) );
    push @arg, num( $r->{b} ) if $r->{b} ne q{-};
    my $f   = $r->{function};
    my $got = eval { $call{$f}->(@arg) };
    my $err = $@;
    $replayed++;
    my $at = "$f($r->{a},$r->{a_im},$r->{b})";

    if ( $r->{error} ne q{-} ) {
        return ref($err)
            && same_error_kind( $r->{error}, $err ) ? () : "$at: want $r->{error}, got $err";
    }
    return "$at: $err" if $err ne q{};
    my $o     = $C->new( num( $r->{o} ), opt( $r->{o_im} ) // 0 );
    my $bound = $r->{k} * eps($f32) * num( $r->{scale} );
    my $diff  = $got->sub($o)->abs;
    return within( $diff, $bound ) ? () : "$at: error $diff > $bound";
}

sub replay_values {
    my ($f32) = @_;
    my $suffix = $f32 ? '_f32' : q{};
    my @fail;
    for my $r ( @{ read_fixture("$Bin/fixtures/values$suffix.tsv") } ) {
        push @fail, value_row( $r, $f32 ) if exists $call{ $r->{function} };
    }
    is \@fail, [], "values$suffix.tsv";
    return;
}

# The e2 files have no column line.
sub replay_e2 {
    my ($f32) = @_;
    my $suffix = $f32 ? '_f32' : q{};
    my @fail;
    open my $fh, '<', "$Bin/fixtures/e2$suffix.tsv" or die "$!\n";
    my @lines = <$fh>;
    close $fh;
    for my $line (@lines) {
        chomp $line;
        next if $line =~ /\A\#/x || $line !~ /\S/x;
        my %r;
        @r{qw(function a a_im b b_im o o_im scale k x error)} = split /\t/x, $line, -1;
        push @fail, value_row( \%r, $f32 );
    }
    is \@fail, [], "e2$suffix.tsv";
    return;
}

sub mobius {
    my ( $tau, $m ) = @_;
    my ( $nr, $ni ) = ( $m->[0] * $tau->re + $m->[1], $m->[0] * $tau->im );
    my ( $dr, $di ) = ( $m->[2] * $tau->re + $m->[3], $m->[2] * $tau->im );
    my $den = $dr * $dr + $di * $di;
    return ( ( $nr * $dr + $ni * $di ) / $den, ( $ni * $dr - $nr * $di ) / $den, $tau->abs / $den );
}

sub reduce_row {
    my ( $r, $e ) = @_;
    $replayed++;
    my $tau = $C->new( num( $r->{tau} ), num( $r->{tau_im} ) );
    my $g   = eval { reduce_tau($tau) };
    my $err = $@;
    my $at  = "reduce($r->{tau},$r->{tau_im})";
    if ( $r->{error} ne q{-} ) {
        return ref($err) && same_error_kind( $r->{error}, $err ) ? () : "$at: want $r->{error}";
    }
    return "$at: $err" if $err ne q{};
    my @m = map { $g->$_ } qw(a b c d);
    my ( $mr, $mi, $sc ) = mobius( $tau, \@m );
    my ( $y, $yi ) = ( $g->tau->re, $g->tau->im );
    my $k = $r->{k};
    my @bad;
    push @bad,
        "$at: not a reduction"
        if !(
           $m[0] * $m[3] - $m[1] * $m[2] == 1
        && ( $m[2] > 0 || ( $m[2] == 0 && $m[3] == 1 ) )
        && abs($y) <= 0.5 + 4 * $e
        && $y * $y + $yi * $yi >= 1 - 16 * $e
        && within(
            sqrt( ( $y - $mr )**2 + ( $yi - $mi )**2 ),
            $k * $e * ( sqrt( $mr**2 + $mi**2 ) + $sc )
        )
        );
    return @bad if $r->{exact} ne '1';
    push @bad, "$at: matrix @m r=" . $g->eta_root
        if "@m " . $g->eta_root ne join q{ }, @{$r}{qw(a b c d r)};
    my $o = $C->new( num( $r->{t} ), num( $r->{t_im} ) );
    push @bad, "$at: route O" if !within( $g->tau->sub($o)->abs, $k * $e * num( $r->{scale} ) );
    return @bad;
}

sub replay_reduce {
    my ($f32) = @_;
    my $suffix = $f32 ? '_f32' : q{};
    my @fail;
    for my $r ( @{ read_fixture("$Bin/fixtures/reduce$suffix.tsv") } ) {
        push @fail, reduce_row( $r, eps($f32) );
    }
    is \@fail, [], "reduce$suffix.tsv";
    return;
}

for my $f32 ( 0, 1 ) { replay_values($f32); replay_e2($f32); replay_reduce($f32); }
note "replayed $replayed rows";

# Given an edge input of the Rust unit tests, when called, then the Rust value results.
sub edges {
    my $z = $C->new( 0, 0 );
    ok $call{jacobi_sn_complex}->( $z, 0.3 )->eq_exact( $C->zero ), 'sn(0) = 0';
    ok $call{jacobi_cn_complex}->( $z, 0.3 )->eq_exact( $C->one ),  'cn(0) = 1';
    ok $call{jacobi_dn_complex}->( $z, 0.3 )->eq_exact( $C->one ),  'dn(0) = 1';
    my @t = Math::RiceMath::EllipticModular::JacobiComplex::jacobi_sn_cn_dn_complex( $z, 0.3 );
    is scalar(@t), 3, 'triple';
    my $r = reduce_tau( $C->new( 0, 0.5 ) );
    is [ $r->a, $r->b, $r->c, $r->d, $r->eta_root, $r->tau->re, $r->tau->im ],
        [ 0, -1, 1, 0, 21, 0, 2 ], 'reduce_tau(0.5i)';
    my $eta = $call{dedekind_eta}->( $C->new( 0, 1 ) );
    ok $eta->re > 0 && $eta->re < 1 && abs( $eta->im ) <= 4 * 2**-52, 'eta(i)';
    my $e2 = $call{eisenstein_e2}->( $C->new( 0, 1 ) );
    ok abs( $e2->re - 3 / ( 4 * atan2( 1, 1 ) ) ) < 1e-14, 'e2(i)';
    my $err = eval { reduce_tau( $C->new( 1e20, 1 ) ); 1 } ? undef : $@;
    ok ref($err) && same_error_kind( 'Unsupported:tau', $err ), 'Unsupported';
    ok( Math::RiceMath::EllipticModular->can($_), "$_ facade export" ) for keys %call;
    return;
}
edges();
done_testing;
1;
