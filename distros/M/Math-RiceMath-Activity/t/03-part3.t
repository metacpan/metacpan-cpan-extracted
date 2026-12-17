package main;
use strict;
use warnings;
use Carp         qw(croak);
use FindBin      qw($Bin);
use Scalar::Util qw(refaddr);
use Test2::V0;
use Math::RiceMath::Activity;

sub require_replay {
    plan( skip_all => 'repository replay data required' )
        if !$ENV{RICEMATH_ACTIVITY_RESULTS} && !-e "$Bin/../../.git";
    return;
}
require_replay();

my @names = qw(wilson_ln_gamma wilson_gibbs_excess uniquac_ln_gamma
    uniquac_gibbs_excess unifac_ln_gamma unifac_gibbs_excess
    unifac_dortmund_ln_gamma unifac_dortmund_gibbs_excess unifac_work_len
    uniquac_ln_gamma_dn bubble_pressure dew_pressure);

# Given the part 3 API, when inspecting it, then all precision variants exist.
for my $base (@names) {
    for my $suffix ( q{}, '_f32' ) {
        ok( Math::RiceMath::Activity->can( $base . $suffix ), "$base$suffix exists" );
    }
}

sub take_array {
    my ($args) = @_;
    my $n = shift @{$args};
    return [ splice @{$args}, 0, $n ];
}

sub table {
    my ($args) = @_;
    my $tau = { n => shift @{$args} };
    for my $key (qw(a b e f)) { $tau->{$key} = take_array($args) }
    return $tau;
}

sub arguments {
    my ( $name, $args, $count ) = @_;
    return @{$args} if $name eq 'unifac_work_len';
    my @call;
    if ( $name =~ /uniquac/xms ) { @call = ( take_array($args), take_array($args), table($args) ) }
    elsif ( $name =~ /unifac/xms ) {
        my $groups = { n => shift @{$args}, m => shift @{$args} };
        for my $key (qw(r q main nu)) { $groups->{$key} = take_array($args) }
        @call = ( $groups, table($args) );
    }
    else { @call = ( table($args) ) }
    push @call, shift @{$args}, $args;
    my $n = scalar @{$args};
    push @call, [ (0) x ( $n + 3 * @{ $call[0]->{r} } ) ] if $name =~ /unifac/xms;
    push @call, [ (0) x $n ]     if $name =~ /ln_gamma/xms && $name !~ /unifac/xms;
    push @call, [ (0) x $count ] if $name =~ /ln_gamma/xms;
    return @call;
}

# Given reference rows from one Rust core run (the gate fixture_results example),
# when two distinct inputs per precision/function run, then their bits match.
my %ids = (
    4  => 0,
    5  => 1,
    8  => 2,
    9  => 3,
    14 => 4,
    15 => 5,
    16 => 6,
    17 => 7,
    18 => 8,
    26 => 9
);
my $path = $ENV{RICEMATH_ACTIVITY_RESULTS} // 'target/perl/fixture_results.tsv';
open my $fh, '<', $path or croak "$path: $!";
my @rows = <$fh>;
close $fh or croak "close: $!";
my ( %counts, %seen );
for my $line (@rows) {
    chomp $line;
    my ( $tag, $type, $id, $case, $input, $output, $status ) = split /\t/xms, $line;
    next if $tag ne 'R' || $status || !exists $ids{$id};
    my $name = $names[ $ids{$id} ] . ( $type eq 'f32' ? '_f32' : q{} );
    next if $seen{"$name:$input"}++ || ( $counts{$name} // 0 ) >= 2;
    my @values = map {
        [ map { unpack 'd>', pack 'H*', $_ } split /,/xms, $_ ]
    } ( $input, $output );
    my @args   = arguments( $names[ $ids{$id} ], $values[0], scalar @{ $values[1] } );
    my $actual = Math::RiceMath::Activity->can($name)->(@args);
    $actual = [$actual] if ref $actual ne 'ARRAY';
    my $format = $type eq 'f32' ? 'f*' : 'd*';
    is( pack( $format, @{$actual} ), pack( $format, @{ $values[1] } ), "$name Rust bits $case" );
    $counts{$name}++;
}
for my $base ( @names[ 0 .. 9 ] ) {
    for my $suffix ( q{}, '_f32' ) {
        is( $counts{ $base . $suffix }, 2, "$base$suffix has two distinct inputs" );
    }
}

# Given invalid model temperatures, when called, then the C detail fields survive.
my $groups = { n => 1, m => 1, r => [1], q => [1], main => [0], nu => [1] };
my @bad    = (
    sub { Math::RiceMath::Activity::wilson_gibbs_excess( { n => 1 }, 0, [1] ) },
    sub { Math::RiceMath::Activity::uniquac_gibbs_excess( [1], [1], { n => 1 }, 0, [1] ) },
    sub {
        Math::RiceMath::Activity::unifac_gibbs_excess( $groups, { n => 1 }, 0, [1], [ (0) x 4 ] );
    },
    sub {
        Math::RiceMath::Activity::unifac_dortmund_gibbs_excess( $groups, { n => 1 },
            0, [1], [ (0) x 4 ] );
    },
);
for my $call (@bad) {
    my $error = dies { $call->() };
    isa_ok( $error, ['Math::RiceMath::Activity::Error::InvalidInput'] );
    is( [ $error->status, $error->kind, $error->kind_name, $error->field, $error->position ],
        [ 513,            1,            'invalid_input',   't',           1 ],
        'temperature C detail'
    );
    ok( length $error->reason, 'reason retained' );
    is( $error->expected, undef, 'unset numeric detail absent' );
}

# Given two valid VLE inputs, when a nested Margules callback runs, then bits
# match one direct Rust core run of bubble_pressure/dew_pressure with that callback.
my @vle = (
    [ split( /\s+/xms, 'f64 0.3 false 4034e8ffa0dce9fe,3fcdb03e6de7a953,3fe893f0648615ab' ) ],
    [ split( /\s+/xms, 'f64 0.3 true 40340c5ca887fe6e,3fde676ac825e487,3fe0cc4a9bed0dbc' ) ],
    [ split( /\s+/xms, 'f64 0.1 false 40350d4e3f41d21d,3fbe6d55e18ca6a0,3fec325543ce6b2c' ) ],
    [ split( /\s+/xms, 'f64 0.1 true 4034f8620c14836d,3fb446b2a53f5a86,3fed7729ab5814af' ) ],
    [ split( /\s+/xms, 'f32 0.3 false 4034e8ffa0000000,3fcdb03ea0000000,3fe893f060000000' ) ],
    [ split( /\s+/xms, 'f32 0.3 true 40340c5ca0000000,3fde676620000000,3fe0cc4d00000000' ) ],
    [ split( /\s+/xms, 'f32 0.1 false 40350d4e40000000,3fbe6d5620000000,3fec325540000000' ) ],
    [ split( /\s+/xms, 'f32 0.1 true 4034f86200000000,3fb446b4e0000000,3fed772960000000' ) ],
);

sub vle_bits {
    for my $row (@vle) {
        my ( $type, $first, $dew, $bits ) = @{$row};
        my $suffix = $type eq 'f32' ? '_f32' : q{};
        my $name   = ( $dew eq 'true' ? 'dew_pressure' : 'bubble_pressure' ) . $suffix;
        my $model  = Math::RiceMath::Activity->can( 'margules_ln_gamma' . $suffix );
        my $callback
            = sub { my ( $x, $lg ) = @_; @{$lg} = @{ $model->( 1.2, 0.8, $x->[0] ) }; return };
        my $out  = [ 0, 0 ];
        my @args = ( [ 10.1, 20.3 ], [ $first, 1 - $first ], $callback );
        push @args, [ 0, 0 ] if $dew eq 'true';
        push @args, $out;
        my $pressure = Math::RiceMath::Activity->can($name)->(@args);
        my @expected = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $bits;
        my $format   = $type eq 'f32' ? 'f*' : 'd*';
        is( pack( $format, $pressure, @{$out} ),
            pack( $format, @expected ),
            "$name Rust bits $first"
        );
    }

    return;
}
vle_bits();

# Given a callback that dies, when either VLE call returns, then rethrow its exact
# exception, including object identity; subsequent calls must have no saved error.
sub callback_errors {
    for my $base (qw(bubble_pressure dew_pressure)) {
        for my $suffix ( q{}, '_f32' ) {
            my $call = Math::RiceMath::Activity->can( $base . $suffix );
            for my $exception ( "callback failed\n", bless( [], 'CallbackFailure' ) ) {
                my @args = (
                    [ 10, 20 ], [ 0.4, 0.6 ], sub { die $exception }    ## no critic (ErrorHandling::RequireCarping) -- Exercise exact callback exception rethrow.
                );
                push @args, [ 0, 0 ] if $base eq 'dew_pressure';
                push @args, [ 0, 0 ];
                my $caught = dies { $call->(@args) };
                is( $caught,          $exception,          'callback exception unchanged' );
                is( refaddr($caught), refaddr($exception), 'same exception object' )
                    if ref $exception;
                $args[2] = sub { my ( $x, $lg ) = @_; @{$lg} = ( 0, 0 ); return };
                ok( lives { $call->(@args) }, 'success after callback failure' );
                $args[0] = [ 0, 20 ];
                my $error = dies { $call->(@args) };
                isa_ok( $error, ['Math::RiceMath::Activity::Error::InvalidInput'] );
                is( [ $error->status, $error->position, $error->field, $error->index ],
                    [ 257,            0,                'psat',        undef ],
                    'VLE C detail'
                );
            }
        }
    }

    return;
}
callback_errors();

# Given every exported name, when examining POD, then each has a signature.
open my $pod, '<', $INC{'Math/RiceMath/Activity.pm'} or croak "POD: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod or croak "close: $!";
for my $name (@Math::RiceMath::Activity::EXPORT_OK) {
    like( $text, qr/\b\Q$name\E\(/xms, "$name has POD" );
}
done_testing;
1;
