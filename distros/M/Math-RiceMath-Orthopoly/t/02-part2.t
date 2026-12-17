package main;
use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Spec ();
use Cwd        qw(getcwd);
use FindBin    ();

BEGIN {
    my $up = File::Spec->catdir( $FindBin::Bin, File::Spec->updir, File::Spec->updir );
    if ( !-e File::Spec->catfile( $up, '.git' ) && !defined $ENV{RICEMATH_ORTHOPOLY_RESULTS} ) {
        plan( skip_all => 'repository checkout or RICEMATH_ORTHOPOLY_RESULTS required' );
    }
}
use Math::RiceMath::Orthopoly      ();
use Math::RiceMath::Orthopoly::FFI ();

is( scalar @Math::RiceMath::Orthopoly::EXPORT_OK, 90, '45 functions in both precisions' );

# Part 3 names are replayed by 03-part3.t.
my $gauss_re = qr/\Agauss_(?:legendre|lobatto|radau)/xms;
my $gauss_cl = qr/\Agauss_(?:hermite|laguerre|gen_|gegenbauer|jacobi)/xms;
my $other_re = qr/\A(?:gen_)?laguerre_l|\Alegendre_p|\Arecurrence_|_series/xms;
my %public   = map { $_ => 1 }
    grep { $_ !~ $gauss_re && $_ !~ $gauss_cl && $_ !~ $other_re }
    @Math::RiceMath::Orthopoly::EXPORT_OK;
my %seen;

# One run of the direct Rust core example fixture_results supplies these bits.
# No expected floating-point value is entered by hand or obtained through C.
my $path = $ENV{RICEMATH_ORTHOPOLY_RESULTS}
    // File::Spec->catfile( $FindBin::Bin, '../../target/perl/fixture_results.tsv' );

sub decode {
    my ( $token, $format ) = @_;
    my $tag = substr $token, 0, 1, q{};
    return 0 + $token                                                     if $tag eq 'i';
    return [ map { unpack $format, pack 'H*', $_ } split /,/xms, $token ] if $tag eq 'a';
    return unpack $format, pack 'H*', $token;
}

sub encode {
    my ( $value, $format ) = @_;
    return join q{,}, map { unpack 'H*', pack $format, $_ } @{$value} if ref $value eq 'ARRAY';
    return unpack 'H*', pack $format, $value;
}
open my $fh, '<', $path or croak "Rust transcript: $!";
my @lines = <$fh>;
close $fh or croak "Rust transcript: $!";

sub replay {
    for my $line (@lines) {
        chomp $line;
        my ( $tag, $precision, $routine, $input, $status, $output ) = split /\t/xms, $line;
        next if $tag ne 'CALL' || $status;
        my $name = $routine . ( $precision eq 'f32' ? '_f32' : q{} );
        next if !$public{$name} || ( $seen{$name} // 0 ) >= 2;
        my $format = $precision eq 'f32' ? 'f>' : 'd>';
        my @args   = map { decode( $_, $format ) } split /\s+/xms, $input;
        if ( $routine =~ /_all\z/xms ) { $args[-1] = [ (0) x $args[-1] ] }

        if ( $routine =~ /\Agauss_chebyshev/xms ) {
            @args = map { [ (0) x $args[0] ] } 1 .. 2;
        }
        if ( $routine eq 'gauss_from_recurrence' ) {
            push @args, map { [ (0) x @{ $args[0] } ] } 1 .. 3;
        }
        if ( $routine eq 'stieltjes' || $routine eq 'lanczos' ) {
            my $n = pop @args;
            push @args, [ (0) x $n ], [ (0) x $n ], [ (0) x ( 2 * @{ $args[0] } ) ];
        }
        my $result = Math::RiceMath::Orthopoly->can($name)->(@args);
        my @actual
            = $routine =~ /_with_derivative\z/xms ? @{$result}{qw(value derivative)}
            : $routine =~ /_all\z/xms             ? ( $args[-1] )
            : $routine =~ /\Agauss_chebyshev/xms  ? @args
            : $routine eq 'gauss_from_recurrence'
            || $routine eq 'stieltjes' || $routine eq 'lanczos' ? @args[ 2, 3 ]
            : ($result);
        my @expected = map { substr $_, 1 } split /\s+/xms, $output;
        is( [ map { encode( $_, $format ) } @actual ], \@expected, "$name Rust bits" );
        $seen{$name}++;
    }
    return;
}
replay();
is( \%seen, { map { $_ => 2 } keys %public }, 'two valid inputs per exported function' );
for my $case (
    [ 'chebyshev_t',           [ 1_048_577, 0 ],       'OrderTooLarge', 'n',      2 ],
    [ 'hermite_h_all',         [ 0, [] ],              'EmptySlice',    'out',    4 ],
    [ 'gegenbauer_c',          [ 1, -1, 0 ],           'InvalidInput',  'lambda', 1 ],
    [ 'jacobi_p',              [ 1, -1, 0, 0 ],        'InvalidInput',  'alpha',  1 ],
    [ 'gauss_chebyshev_t',     [ [], [] ],             'EmptySlice',    'nodes',  4 ],
    [ 'gauss_from_recurrence', [ [], [], [], [], [] ], 'EmptySlice',    'nodes',  4 ],
    [ 'stieltjes',             [ [], [], [], [], [] ], 'EmptySlice',    'nodes',  4 ],
    )
{
    my ( $name, $args, $kind, $field, $status ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $error = dies { Math::RiceMath::Orthopoly->can("$name$suffix")->( @{$args} ) };
        isa_ok( $error, ["Math::RiceMath::Orthopoly::Error::$kind"] );
        is( [ $error->status, $error->kind, $error->kind_name, $error->field ],
            [ $status,        $status,      $kind,             $field ],
            "$name$suffix detail fields"
        );
        ok( length "$error", 'error stringifies' );
        if ( $status == 2 ) {
            is( [ $error->value, $error->max ], [ 1_048_577, 1_048_576 ], 'order numbers' );
            is( $error->limit,                  1_048_576, 'limit accessor equals the max order' );
        }
        if ( $status == 1 ) { ok( length $error->reason, 'C reason is retained' ) }
        is( $error->position, undef, 'ABI has no position' );
    }
}
for my $status ( -1, 11 ) {
    my $error = dies { Math::RiceMath::Orthopoly::Error->throw( status => $status ) };
    isa_ok( $error, ['Math::RiceMath::Orthopoly::Error::UnknownError'] );
    is( $error->status, $status, 'unknown status is retained' );
}
my $c_error = dies { Math::RiceMath::Orthopoly::lanczos( [1], [1], [], [], [ 0, 0 ] ) };
isa_ok( $c_error, ['Math::RiceMath::Orthopoly::Error::LengthMismatch'] );
is( [ $c_error->field, $c_error->found, $c_error->expected ], [ 'alpha', 0, 1 ],
    'C length detail' );
my $error = dies { Math::RiceMath::Orthopoly::gauss_chebyshev_t( [0], [] ) };
isa_ok( $error, ['Math::RiceMath::Orthopoly::Error::LengthMismatch'] );
is( [ $error->field, $error->found, $error->expected ], [ 'weights', 0, 1 ], 'length guard' );
{
    local $ENV{RICEMATH_ORTHOPOLY_LIB} = '/nonexistent/orthopoly';
    my $missing = dies { Math::RiceMath::Orthopoly::FFI::load() };
    isa_ok( $missing, ['Math::RiceMath::Orthopoly::Error::LibraryNotFound'] );
    my $override = qr{RICEMATH_ORTHOPOLY_LIB=/nonexistent/orthopoly\b}xms;
    like( "$missing", $override, 'missing library names override' );
    like(
        "$missing",
        qr{https://github[.]com/ricemath/ricemath-orthopoly/releases}xms,
        'and prebuilt archives'
    );
}
{
    local $ENV{RICEMATH_ORTHOPOLY_LIB} = undef;
    my $cwd = getcwd();
    chdir File::Spec->tmpdir() or croak "chdir: $!";
    my $load_error = dies { Math::RiceMath::Orthopoly::FFI::load() };
    chdir $cwd or croak "restore directory: $!";
    is( $load_error, undef, 'default library remains anchored after changing directory' );
}

# SVERIF D5: unknown family payload in both types; a later call is unaffected.
my $first = Math::RiceMath::Orthopoly::legendre_p( 2, 0.5 );
for my $suffix ( q{}, '_f32' ) {
    my $call   = Math::RiceMath::Orthopoly->can("recurrence_table$suffix");
    my $family = dies { $call->( 'nope', [0], [0] ) };
    isa_ok( $family, ['Math::RiceMath::Orthopoly::Error::UnknownFamily'] );
    is( [ $family->status, $family->kind_name ], [ 9, 'UnknownFamily' ], 'family status' );
    ok( length "$family", 'family error stringifies' );
}
for my $suffix ( q{}, '_f32' ) {
    my $call    = Math::RiceMath::Orthopoly->can("stieltjes$suffix");
    my $stalled = dies { $call->( [ 0, 0 ], [ 1, 1 ], [ 0, 0 ], [ 0, 0 ], [ (0) x 4 ] ) };
    isa_ok( $stalled, ['Math::RiceMath::Orthopoly::Error::NoConvergence'] );
    is( $stalled->status, 5, 'no convergence status' );
    ok( length $stalled->reason, 'no convergence reason' );
    my $series = Math::RiceMath::Orthopoly->can("legendre_p_all$suffix");
    my $empty  = dies { $series->( 0.5, [] ) };
    is( [ $empty->status, $empty->field ], [ 4, 'out' ], 'empty slice payload' );
}
is( Math::RiceMath::Orthopoly::legendre_p( 2, 0.5 ), $first, 'call after error' );

open my $pod, '<', File::Spec->catfile( $FindBin::Bin, '../lib/Math/RiceMath/Orthopoly.pm' )
    or croak "POD: $!";
my $text = do { local $/ = undef; <$pod> };
$text = ( split /^__END__$/xms, $text, 2 )[1];
close $pod or croak "POD: $!";
for my $name ( sort keys %public ) { like( $text, qr/\b\Q$name\E\b/xms, "$name has POD" ) }
done_testing;
1;
