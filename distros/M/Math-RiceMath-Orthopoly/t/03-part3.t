package main;
use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Spec ();
use FindBin    ();

BEGIN {
    my $up = File::Spec->catdir( $FindBin::Bin, File::Spec->updir, File::Spec->updir );
    if ( !-e File::Spec->catfile( $up, '.git' ) && !defined $ENV{RICEMATH_ORTHOPOLY_RESULTS} ) {
        plan( skip_all => 'repository checkout or RICEMATH_ORTHOPOLY_RESULTS required' );
    }
}
use Math::RiceMath::Orthopoly ();

my $gauss_re = qr/\Agauss_(?:legendre|lobatto|radau)/xms;
my $gauss_cl = qr/\Agauss_(?:hermite|laguerre|gen_|gegenbauer|jacobi)/xms;
my $other_re = qr/\A(?:gen_)?laguerre_l|\Alegendre_p|\Arecurrence_|_series/xms;
my %public   = map { $_ => 1 }
    grep { $_ =~ $gauss_re || $_ =~ $gauss_cl || $_ =~ $other_re }
    @Math::RiceMath::Orthopoly::EXPORT_OK;
is( scalar keys %public, 44, '22 functions in both precisions' );
my %seen;

# One run of the direct Rust core example fixture_results supplies these bits.
# No expected floating-point value is entered by hand or obtained through C.
my $path = $ENV{RICEMATH_ORTHOPOLY_RESULTS}
    // File::Spec->catfile( $FindBin::Bin, '../../target/perl/fixture_results.tsv' );

sub decode {
    my ( $token, $format ) = @_;
    my $tag = substr $token, 0, 1, q{};
    my $one = sub { return unpack $format, pack 'H*', $_[0] };
    return 0 + $token if $tag eq 'i';
    return [ map { $one->($_) } split /,/xms, $token ] if $tag eq 'a';
    return [ map { /\A[[:lower:]_]+\z/xms ? $_ : $one->($_) } split /:/xms, $token ]
        if $tag eq 'F';
    return $one->($token);
}

sub encode {
    my ( $value, $format ) = @_;
    return join q{,}, map { unpack 'H*', pack $format, $_ } @{$value} if ref $value eq 'ARRAY';
    return unpack 'H*', pack $format, $value;
}

# Build the Perl arguments and the list of values to compare for one transcript row.
sub shape {
    my ( $routine, $args ) = @_;
    my @args  = @{$args};
    my $zeros = sub { return [ (0) x $_[0] ] };
    if    ( $routine =~ /_all\z/xms ) { $args[-1] = $zeros->( $args[-1] ) }
    elsif ( $routine =~ /\Arecurrence_table\z/xms ) {
        push @args, $zeros->( $args[1] ), $zeros->( $args[1] );
        splice @args, 1, 1;
    }
    elsif ( $routine =~ /\Agauss_/xms ) {
        my $n     = pop @args;
        my $count = $routine =~ /\Agauss_(?:legendre|lobatto|radau)/xms ? 2 : 3;
        push @args, map { $zeros->($n) } 1 .. $count;
    }
    return @args;
}

sub pick {
    my ( $routine, $result, @args ) = @_;
    return @{$result}{qw(value derivative)} if $routine =~ /_with_derivative\z/xms;
    return @{$result}{qw(alpha beta)}       if $routine eq 'recurrence_coefficients';
    return ( $args[-1] )                    if $routine =~ /_all\z/xms;
    return @args[ 1, 2 ]                    if $routine eq 'recurrence_table';
    return @args[ -3, -2 ] if $routine =~ /\Agauss_(?:hermite|laguerre|gen_|gegenbauer|jacobi)/xms;
    return @args[ -2, -1 ] if $routine =~ /\Agauss_/xms;
    return ($result);
}

open my $fh, '<', $path or croak "Rust transcript: $!";
my @lines = <$fh>;
close $fh or croak "Rust transcript: $!";

for my $line (@lines) {
    chomp $line;
    my ( $tag, $precision, $routine, $input, $status, $output ) = split /\t/xms, $line;
    next if $tag ne 'CALL' || $status;
    my $name = $routine . ( $precision eq 'f32' ? '_f32' : q{} );
    next if !$public{$name} || ( $seen{$name} // 0 ) >= 2;
    my $format   = $precision eq 'f32' ? 'f>' : 'd>';
    my @args     = shape( $routine, [ map { decode( $_, $format ) } split /\s+/xms, $input ] );
    my $result   = Math::RiceMath::Orthopoly->can($name)->(@args);
    my @expected = map { substr $_, 1 } split /\s+/xms, $output;
    my @actual   = pick( $routine, $result, @args );
    is( [ map { encode( $_, $format ) } @actual ], \@expected, "$name Rust bits" );
    $seen{$name}++;
}
is( \%seen, { map { $_ => 2 } keys %public }, 'two valid inputs per function' );

# One error case per module: class, C status and the detail fields.
for my $case (
    [ 'laguerre_l',              [ 1_048_577, 0 ],           'OrderTooLarge', 'n',      2 ],
    [ 'legendre_p',              [ 1_048_577, 0 ],           'OrderTooLarge', 'n',      2 ],
    [ 'gauss_legendre',          [ [], [] ],                 'EmptySlice',    'nodes',  4 ],
    [ 'gauss_lobatto_legendre',  [ [], [] ],                 'EmptySlice',    'nodes',  4 ],
    [ 'recurrence_coefficients', [ [ 'jacobi', -1, 0 ], 1 ], 'InvalidInput',  'alpha',  1 ],
    [ 'gauss_hermite',           [ [], [], [] ],             'EmptySlice',    'nodes',  4 ],
    [ 'chebyshev_series',        [ [], 0 ],                  'EmptySlice',    'coeffs', 4 ],
    )
{
    my ( $name, $args, $kind, $field, $status ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $error = dies { Math::RiceMath::Orthopoly->can("$name$suffix")->( @{$args} ) };
        isa_ok( $error, ["Math::RiceMath::Orthopoly::Error::$kind"] );
        is( [ $error->status, $error->kind_name, $error->field ],
            [ $status,        $kind,             $field ],
            "$name$suffix detail fields"
        );
        if ( $status == 2 ) {
            is( [ $error->value, $error->max ], [ 1_048_577, 1_048_576 ], 'order numbers' );
        }
        if ( $status == 1 ) { ok( length $error->reason, 'C reason is retained' ) }
    }
}
my $unknown = dies { Math::RiceMath::Orthopoly::recurrence_table( 'nope', [0], [0] ) };
isa_ok( $unknown, ['Math::RiceMath::Orthopoly::Error::UnknownFamily'] );
my $length = dies { Math::RiceMath::Orthopoly::gauss_jacobi( 0, 0, [0], [0], [] ) };
isa_ok( $length, ['Math::RiceMath::Orthopoly::Error::LengthMismatch'] );
is( [ $length->field, $length->found, $length->expected ], [ 'work', 0, 1 ], 'length guard' );

open my $pod, '<', File::Spec->catfile( $FindBin::Bin, '../lib/Math/RiceMath/Orthopoly.pm' )
    or croak "POD: $!";
my $text = do { local $/ = undef; <$pod> };
$text = ( split /^__END__$/xms, $text, 2 )[1];
close $pod or croak "POD: $!";
for my $name ( sort keys %public ) { like( $text, qr/\b\Q$name\E\b/xms, "$name has POD" ) }
done_testing;
1;
