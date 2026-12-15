package main;
use 5.020;
use strict;
use warnings;
use Test2::V0 qw(!within);
use FindBin   qw($Bin);
use lib "$Bin/lib";
use Fixture                         qw(read_fixture num within eps same_error_kind);
use Math::RiceMath::EllipticModular qw(nome parameter_from_nome theta1 theta2 theta3 theta4
    theta1_prime theta2_prime theta3_prime theta4_prime theta_tau);
my $C    = 'Math::RiceMath::EllipticModular::Complex';
my %call = map { $_ => Math::RiceMath::EllipticModular->can($_) }
    qw(nome parameter_from_nome theta1 theta2 theta3 theta4
    theta1_prime theta2_prime theta3_prime theta4_prime theta_tau);
my $replayed = 0;

# Given a fixture row, when evaluated, then its value or named error matches Rust.
sub check_row {
    my ( $r, $f32 ) = @_;
    my $f       = $r->{function};
    my $complex = $f =~ /theta/x;
    my @arg
        = $complex
        ? (
        $C->new( num( $r->{a} ), num( $r->{a_im} ) ),
        $C->new( num( $r->{b} ), num( $r->{b_im} ) )
        )
        : ( num( $r->{a} ) );

    # Replay the f32 endpoint in the double API; 0.6 rounds upward in f32.
    if ( $f32 && $complex ) {
        my $limit = unpack 'f', pack 'f', 0.6;
        $arg[1] = $C->new( map { abs($_) == $limit ? ( $_ < 0 ? -0.6 : 0.6 ) : $_ }
                ( $arg[1]->re, $arg[1]->im ) );
    }
    my $got = eval {
        my @values = $call{$f}->(@arg);
        my $v      = $values[ $r->{index} // 0 ];

        # Converting a double result beyond f32's range has the Rust NoValue class.
        if (   $f32
            && $complex
            && ( abs( $v->re ) > 3.4028234663852886e38 || abs( $v->im ) > 3.4028234663852886e38 ) )
        {
            Math::RiceMath::EllipticModular::Error::NoValue->throw(
                reason => 'f32 result overflow' );
        }
        $v;
    };
    my $err = $@;
    $replayed++;
    my $at = "$f($r->{a},$r->{a_im},$r->{b},$r->{b_im})";
    if ( $r->{error} ne q{-} ) {
        return ref($err)
            && same_error_kind( $r->{error}, $err ) ? () : "$at: want $r->{error}, got $err";
    }
    return "$at: $err" if $err ne q{};
    my $o     = num( $r->{o} );
    my $diff  = $complex ? $got->sub( $C->new( $o, num( $r->{o_im} ) ) )->abs : abs( $got - $o );
    my $bound = num( $r->{k} ) * eps($f32) * num( $r->{scale} );
    return within( $diff, $bound ) ? () : "$at: error $diff > $bound";
}

sub replay_values {
    my ($f32) = @_;
    my $suffix = $f32 ? '_f32' : q{};
    my @fail;
    for my $r ( @{ read_fixture("$Bin/fixtures/values$suffix.tsv") } ) {
        push @fail, check_row( $r, $f32 ) if exists $call{ $r->{function} };
    }
    is \@fail, [], "Given value rows, when replayed, then Rust tolerances: $suffix";
    return;
}

# The derivative and tau fixtures store all four outputs on each row.
sub replay_four {
    my ( $kind, $f32 ) = @_;
    my $suffix = $f32 ? '_f32' : q{};
    open my $fh, '<', "$Bin/fixtures/theta_$kind$suffix.tsv" or die "$!\n";
    my @lines = <$fh>;
    close $fh;
    my @fail;
    for my $line (@lines) {
        next if $line =~ /\A\#/x;
        chomp $line;
        my @v = split /\t/x, $line, -1;
        for my $i ( 0 .. 3 ) {
            my $f      = $kind eq 'tau' ? 'theta_tau' : 'theta' . ( $i + 1 ) . '_prime';
            my $offset = 6 + 4 * $i;
            my %r;
            @r{qw(function a a_im b b_im)} = ( $f, @v[ 1 .. 4 ] );
            @r{qw(o o_im scale k error)}
                = $v[5] eq 'ok'
                ? ( @v[ $offset .. $offset + 3 ], q{-} )
                : ( q{-}, q{-}, 0, 0, $v[5] );
            $r{index} = $i if $kind eq 'tau';
            push @fail, check_row( \%r, $f32 );
        }
    }
    is \@fail, [], "Given $kind rows, when replayed, then Rust results: $suffix";
    return;
}
for my $f32 ( 0, 1 ) {
    replay_values($f32);
    replay_four( 'prime', $f32 );
    replay_four( 'tau',   $f32 );
}
note "replayed $replayed function rows";
is $replayed,                 1724, 'all selected fixture results replayed';
is nome(0),                   0,    'nome zero endpoint';
is nome(1),                   1,    'nome one endpoint';
is parameter_from_nome(0.95), 1,    'inverse rounds near one';
for my $n ( 1 .. 4 ) {
    my $f = "theta$n";
    ok $call{$f}->( $C->zero, $C->zero )->eq_exact( $n <= 2 ? $C->zero : $C->one ), "$f zero nome";
    ok $call{"${f}_prime"}->( $C->one, $C->zero )->eq_exact( $C->zero ), "$f derivative zero nome";
}
my @tau = theta_tau( $C->zero, $C->new( 0, 0.02 ) );
is scalar(@tau), 4, 'theta_tau has four values';
ok $tau[2]->re > 1, 'theta_tau supports nome above 0.6';
for my $f ( keys %call ) {
    ok( Math::RiceMath::EllipticModular->can($f), "$f facade export" );
}

# Given theta-null values, when multiplied, then they equal the odd derivative.
my $q       = $C->new( 0.1, 0 );
my $product = theta2( $C->zero, $q )->mul( theta3( $C->zero, $q ) )->mul( theta4( $C->zero, $q ) );
ok within( theta1_prime( $C->zero, $q )->sub($product)->abs, 256 * eps(0) * ( 1 + $product->abs ) ),
    'theta derivative identity';
done_testing;
1;
