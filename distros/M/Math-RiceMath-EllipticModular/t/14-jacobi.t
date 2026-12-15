package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture                         qw(read_fixture num same_error_kind eps);
use Math::RiceMath::EllipticModular ();
use Math::RiceMath::EllipticModular::Jacobi;
use Math::RiceMath::EllipticModular::Complete qw(ellipk ellipe);
my $J        = 'Math::RiceMath::EllipticModular::Jacobi';
my %call     = map { $_ => $J->can($_) } @Math::RiceMath::EllipticModular::Jacobi::EXPORT_OK;
my $replayed = 0;
## no critic (Subroutines::ProhibitManyArgs) -- a replay row holds inputs, status and oracle bounds
sub row {
    my ( $key, $arg, $m, $status, $o, $bound, $x ) = @_;
    my $got = eval { $call{$key}->( $arg, $m ) };
    my $err = $@;
    $replayed++;
    return ref($err) && same_error_kind( $status, $err ) ? () : "$key: expected $status, got $err"
        if $status ne q{-};
    return "$key($arg,$m): $err" if $err ne q{};
    return "$key($arg,$m): $got != $o (bound $bound)"
        if !Fixture::within( abs( $got - $o ), $bound );
    return "$key route X" if defined $x && abs( $got - $x ) > $bound + abs( $x - $o );

    if ( $key =~ /\Ajacobi_(sn|cn|dn)(_any_m)?\z/x ) {
        my $index  = { sn => 0, cn => 1, dn => 2 }->{$1};
        my $triple = $2 ? 'jacobi_sn_cn_dn_any_m' : 'jacobi_sn_cn_dn';
        my @v      = $call{$triple}->( $arg, $m );
        return "$triple differs from $key" if $v[$index] != $got;
    }
    return ();
}

sub replay_values {
    my ($f32) = @_;
    my $suffix = $f32 ? "_f32" : q{};
    my @fail;
    for my $r ( @{ read_fixture("$Bin/fixtures/values$suffix.tsv") } ) {
        next if !exists $call{ $r->{function} };
        push @fail,
            row(
            $r->{function},
            num( $r->{a} ),
            num( $r->{b} ),
            $r->{error},
            $r->{error} eq q{-}      ? num( $r->{o} )                           : 0,
            $r->{error} eq q{-}      ? $r->{k} * eps($f32) * num( $r->{scale} ) : 0,
            !$f32 && $r->{x} ne q{-} ? num( $r->{x} )                           : undef
            );
    }
    is \@fail, [], "values$suffix.tsv";
    return;
}

sub replay_any {
    my ($f32) = @_;
    my $suffix = $f32 ? "_f32" : q{};
    my @fail;
    for my $r ( @{ read_fixture("$Bin/fixtures/jacobi_any_m$suffix.tsv") } ) {
        for my $part (qw(sn cn dn)) {
            push @fail,
                row(
                "jacobi_${part}_any_m",
                num( $r->{u} ),
                num( $r->{m} ),
                $r->{error},
                $r->{error} eq q{-} ? num( $r->{$part} ) : 0,
                $r->{error} eq q{-}
                ? $r->{"${part}_k"} * eps($f32) * num( $r->{"${part}_scale"} )
                : 0
                );
        }
    }
    is \@fail, [], "jacobi_any_m$suffix.tsv";
    return;
}

sub replay_inverse {
    my ($f32) = @_;
    my $suffix = $f32 ? "_f32" : q{};
    my @fail;
    open my $fh, '<', "$Bin/fixtures/jacobi_inverse$suffix.tsv" or die "$!\n";
    my @lines = <$fh>;
    close $fh;
    for my $line (@lines) {
        next if $line =~ /\A\#/x || $line !~ /\S/x;
        chomp $line;
        my ( $key, $a, $m, $status, $o, $scale, $k, $x ) = split /\t/x, $line;
        $status = "InvalidInput:$status" if $status ne 'ok' && $status ne 'NoValue';
        push @fail,
            row(
            $key, num($a), num($m),
            $status eq 'ok' ? q{-}                         : $status,
            $status eq 'ok' ? num($o)                      : 0,
            $status eq 'ok' ? $k * eps($f32) * num($scale) : 0
            );
    }
    is \@fail, [], "jacobi_inverse$suffix.tsv";
    return;
}
for my $f32 ( 0, 1 ) { replay_values($f32); replay_any($f32); }

# Inverse fixtures use native f64, matching the Perl NV type and Complete replay.
replay_inverse(0);
note "replayed $replayed scalar rows, with triple comparisons";

# Given edge inputs from Rust's tests, when called, then all fourteen APIs agree.
sub edges {
    for my $key ( sort grep { !/sn_cn_dn/x } keys %call ) {
        my $arg  = $key =~ /arc(?:cn|dn)/x                  ? 1  : 0;
        my $m    = $key =~ /any_m/x                         ? -2 : 0.5;
        my $want = $key =~ /jacobi_(?:cn|dn)(?:_any_m)?\z/x ? 1  : 0;
        is $call{$key}->( $arg, $m ), $want, "$key edge";
    }
    is [ $call{jacobi_sn_cn_dn}->( 0, 0.3 ) ],     [ 0, 1, 1 ], 'triple edge';
    is [ $call{jacobi_sn_cn_dn_any_m}->( 0, 2 ) ], [ 0, 1, 1 ], 'any-m triple edge';

    # Given invalid parameters, when any API runs, then the Rust error class and field survive.
    for my $key ( sort keys %call ) {
        my $err   = eval { $call{$key}->( num('nan'), num('nan') ); 1 } ? undef : $@;
        my $field = $key =~ /arc/x                                      ? 'x'   : 'm';
        ok ref($err) && same_error_kind( "InvalidInput:$field", $err ), "$key validation order";
        ok( Math::RiceMath::EllipticModular->can($key), "$key facade export" );
    }
    return;
}
edges();

sub properties {

    # Given transformed parameters and principal inverses, when composed, then identities hold.
    for my $m ( -5, -0.5, 0, 0.3, 0.9, 1, 2, 10 ) {
        my ( $s, $c, $d ) = $call{jacobi_sn_cn_dn_any_m}->( 0.3, $m );
        ok abs( $s * $s + $c * $c - 1 ) <= 256 * eps(0), "sn/cn identity m=$m";
        ok abs( $d * $d + $m * $s * $s - 1 ) <= 256 * eps(0) * ( 1 + abs($m) ), "dn identity m=$m";
    }
    for my $m ( 0, 0.3, 0.9 ) {
        my $k = ellipk($m);
        ok abs( $call{jacobi_epsilon}->( $k, $m ) - ellipe($m) ) <= 256 * eps(0), 'epsilon(K)=E';
        ok abs( $call{jacobi_zeta}->( $k, $m ) ) <= 256 * eps(0),                 'zeta(K)=0';
        for my $x ( -0.7, 0.2, 0.9 ) {
            ok abs( $call{jacobi_sn}->( $call{jacobi_arcsn}->( $x, $m ), $m ) - $x )
                <= 256 * eps(0),
                'sn inverse';
            ok abs( $call{jacobi_cn}->( $call{jacobi_arccn}->( $x, $m ), $m ) - $x )
                <= 256 * eps(0),
                'cn inverse';
        }
    }
    return;
}
properties();
done_testing;
1;
