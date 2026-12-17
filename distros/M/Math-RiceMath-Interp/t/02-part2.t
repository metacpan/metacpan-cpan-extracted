package main;
use strict;
use warnings;
use Test2::V0;
use Carp                   qw(croak);
use FindBin                qw($Bin);
use Math::RiceMath::Interp ();

# Replay the gate's native Rust fixture_results run; pack f restores f32 bits.
my $path = $ENV{RICEMATH_INTERP_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
plan( skip_all => 'fixture results required' ) if !-f $path;
open my $fh, '<', $path or croak "$path: $!";
my @lines = <$fh>;
close $fh or croak "$path: $!";
my %seen;

sub decode {
    my ($text) = @_;
    return [ unpack 'd>*', pack 'H*', join q{}, split /,/msx, $text ];
}

sub call_public {
    my ( $name, @args ) = @_;
    return Math::RiceMath::Interp->can($name)->(@args);
}

sub replay {
    my ( $name, $rule, $args ) = @_;
    my @a = @{$args};
    if ( $name =~ /find_interval/msx ) {
        my $t = shift @a;
        return [ call_public( $name, \@a, $t ) ];
    }
    my $take = sub { return [ splice @a, 0, $_[0] ] };
    if ( $name =~ /bi(?:linear|cubic)/msx ) {
        my @p = $name =~ /slopes/msx ? () : splice @a, 0, 2;
        my ( $nx, $ny ) = splice @a, 0, 2;
        my @grid = map { $take->($_) } ( $nx, $ny, $nx * $ny );
        if ( !@p ) {
            my $d = [ (0) x ( 3 * $nx * $ny ) ];
            call_public( $name, @grid, [ (0) x ( 3 * ( $nx > $ny ? $nx : $ny ) ) ], $d );
            return $d;
        }
        push @grid, \@a if $name =~ /bicubic/msx;
        my $result = call_public( $name, @grid, \@p, $rule );
        return [ @{$result}{qw(value dx dy)} ];
    }
    my @end  = $name =~ /cubic_spline/msx ? splice @a, 0, 2 : ();
    my $n    = shift @a;
    my @args = ( $take->($n), \@a );
    push @args, { kind => $rule, left => $end[0], right => $end[1] } if @end;
    push @args, [ (0) x ( 2 * $n ) ] if $name =~ /spline/msx;
    my $d = [ (0) x $n ];
    call_public( $name, @args, $d );
    return $d;
}

sub replay_lines {
    for my $line (@lines) {
        chomp $line;
        my ( $tag, $precision, $file, $case, $name, $rule, $args, $status, $expected )
            = split /\t/msx, $line;
        next if $tag ne 'C' || $status || !Math::RiceMath::Interp->can($name);
        my $public = $name . ( $precision eq 'f32' ? '_f32' : q{} );
        next if ( $seen{$public} // 0 ) >= 2;
        my $got  = replay( $public, $rule, decode($args) );
        my $pack = $precision eq 'f32' ? 'f*' : 'd*';
        is( pack( $pack, @{$got} ),
            pack( $pack, @{ decode($expected) } ),
            "$public $case Rust bits"
        );
        $seen{$public}++;
    }
    return;
}
replay_lines();

sub errors {
    for my $suffix ( q{}, '_f32' ) {
        for my $x ( [ 0, 1 ], [ -2, 0, 3 ] ) {
            is( call_public( "check_grid$suffix",   'x', $x, 2 ), undef, 'valid grid' );
            is( call_public( "check_values$suffix", 'v', $x, scalar @{$x} ), undef,
                'valid values' );
        }
        my @cases = (
            [ 'akima_slopes',           [1], [1], [0] ],
            [ 'pchip_slopes',           [1], [1], [0] ],
            [ 'periodic_spline_slopes', [1], [1], [ 0, 0 ],      [0] ],
            [ 'cubic_spline_slopes',    [1], [1], { kind => 0 }, [0],         [0] ],
            [ 'bilinear',               [1], [1], [1],           [ 1, 1 ],    0 ],
            [ 'bicubic_slopes',         [1], [1], [1],           [ 0, 0, 0 ], [ 0, 0, 0 ] ],
        );
        for my $case (@cases) {
            my ( $name, @args ) = @{$case};
            my $error = dies { call_public( "$name$suffix", @args ) };
            isa_ok( $error, ['Math::RiceMath::Interp::Error::TooFewPoints'] );
            is( [ $error->status, $error->field, $error->expected, $error->found,   $error->index ],
                [ 257,            'x',           $name =~ /periodic/msx ? 3 : 2, 1, undef ],
                'C detail and unset field'
            );
        }
        my $error = dies { call_public( "check_grid$suffix", 'knots', [ 0, 0 ], 2 ) };
        isa_ok( $error, ['Math::RiceMath::Interp::Error::NotIncreasing'] );
        is( [ $error->index, $error->field, $error->status ], [ 1, 'knots', 258 ], 'grid detail' );
        $error = dies { call_public( "check_values$suffix", 'data', [1], 2 ) };
        is( [ $error->expected, $error->found ], [ 2, 1 ], 'length detail' );
    }
    return;
}
errors();
open my $pod, '<', "$Bin/../lib/Math/RiceMath/Interp.pm" or croak $!;
my $text = do { local $/ = undef; <$pod> };
close $pod or croak $!;
($text) = ( split /__END__/msx, $text )[1];
for my $name (@Math::RiceMath::Interp::EXPORT_OK) {
    like( $text, qr/\b\Q$name\E\b/msx, "$name documented" );
    is( $seen{$name}, 2, "$name has two native cases" ) if $name !~ /check_/msx;
}
done_testing;
1;
