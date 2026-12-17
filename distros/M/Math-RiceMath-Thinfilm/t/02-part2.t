package main;

use strict;
use warnings;

use Carp    qw(croak);
use English qw( -no_match_vars );
use FindBin qw($Bin);
use lib "$Bin/../lib";

require Test2::V0;
Test2::V0->import;

# Expected bits are not typed here: the gate writes one run of the Rust core over every fixture
# row to RICEMATH_THINFILM_RESULTS; each test replays the first two value rows and the first
# error row of that run for its function.
my $results = $ENV{RICEMATH_THINFILM_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
skip_all('no fixture results: set RICEMATH_THINFILM_RESULTS') if !-f $results;

require Math::RiceMath::Thinfilm;

# Module => function and argument codes (d number, p polarization, c complex, l layer, v three
# numbers, a number list) pairs.
my %MODULE = (
    angles => [
        qw(brewster_angle dd critical_angle dd refraction_angle ddd tir_phase_shifts ddd
            tir_phase_difference ddd penetration_depth dddd)
    ],
    color => [
        qw(tristimulus aaaa chromaticity v cielab vv xyz_from_cielab vv cielch v delta_e76 vv
            delta_e2000 vv)
    ],
    interface => [
        normal_index => 'cd',
        (   map { ( $_ => 'pccd' ) }
                qw(fresnel_reflection fresnel_transmission interface_reflectance
                interface_transmittance)
        ),
        (   map { ( $_ => 'pccddd' ) }
                qw(rough_reflection debye_waller_reflection rough_transmission
                rough_interface_reflectance)
        ),
    ],
    film => [
        (   map { ( $_ => 'pdlcdd' ) }
                qw(film_reflection film_transmission film_reflectance
                film_transmittance)
        ),
        qw(film_phase_thickness dldd film_extremum_wavelength ddddd film_thickness_from_fringes ddddd),
    ],
);

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

sub from_bits { my ($bits) = @_; return unpack 'd>', pack 'H16', $bits }

# The names of the Rust function numbers, in the order of the wasm crate.
my ($list) = slurp("$Bin/../../wasm/src/lib.rs") =~ m{ names!\s*\{ (.*?) \n\s*\} }xms;
my @names = $list =~ m{ c"(\w+)" }xmsg;

# Rows of the run: function name => precision => value or error => rows.
my %rows;
for my $line ( split /\n/xms, slurp($results) ) {
    my ( $tag, $precision, $number, undef, $args, $out, $status, $field ) = split /\t/xms, $line;
    next if $tag ne 'R';
    push @{ $rows{ $names[$number] }{$precision}{ $status ? 'error' : 'value' } },
        { args => $args, out => $out, status => $status, field => $field };
}

# Turn the flat numbers of a row into the Perl arguments of the codes.
sub decode {
    my ( $codes, $args ) = @_;
    my @wire = map { from_bits($_) } split /;/xms, $args;
    my %size = ( c => 2, v => 3 );
    my ( @call, $count );
    for my $code ( split //xms, $codes ) {
        $count = @call < 3 ? shift @wire : scalar @wire if $code eq 'a';
        push @call,
              $code eq 'l' ? { index => [ splice @wire, 0, 2 ], thickness => shift @wire }
            : $size{$code} ? [ splice @wire, 0, $size{$code} ]
            : $code eq 'a' ? [ splice @wire, 0, $count ]
            :                shift @wire;
    }
    return @call;
}

sub flat {
    my ($value) = @_;
    return ref $value eq 'HASH' ? @{$value}{qw(re im)} : ref $value ? @{$value} : $value;
}

for my $module ( sort keys %MODULE ) {
    my %code = @{ $MODULE{$module} };
    for my $name ( sort keys %code ) {
        for my $single ( 0, 1 ) {
            my ( $public, $precision, $format )
                = $single ? ( "${name}_f32", 'f32', 'f>' ) : ( $name, 'f64', 'd>' );
            my $call = Math::RiceMath::Thinfilm->can($public);
            my %seen;
            my @values = grep { !$seen{ $_->{args} }++ } @{ $rows{$name}{$precision}{value} // [] };
            subtest(
                "$module $public bits of the Rust core" => sub {
                    ok( $call,        "$public exists" ) or return;
                    ok( @values >= 2, 'the run has two distinct value inputs' );
                    for my $row ( @values[ 0 .. ( $#values > 0 ? 1 : $#values ) ] ) {
                        my @got  = flat( $call->( decode( $code{$name}, $row->{args} ) ) );
                        my @want = map { pack $format, from_bits($_) } split /;/xms, $row->{out};
                        is( [ map { pack $format, $_ } @got ],
                            \@want, 'same bits as the Rust result' );
                    }
                }
            );
        }
    }
    my ($failing) = grep { $rows{$_}{f64}{error} } sort keys %code;
    subtest(
        "$module error case" => sub {
            ok( $failing, 'the run has an error row' ) or return;
            my $row   = $rows{$failing}{f64}{error}[0];
            my $error = eval {
                Math::RiceMath::Thinfilm->can($failing)
                    ->( decode( $code{$failing}, $row->{args} ) );
                1;
            }
                ? undef
                : $EVAL_ERROR;
            my $kind = Math::RiceMath::Thinfilm::Error->class_for_kind( $row->{status} & 255 );
            isa_ok( $error, [ 'Math::RiceMath::Thinfilm::Error', $kind ] );
            is( $error->status, $row->{status}, 'status' );
            is( $error->field, $row->{field} eq q{-} ? q{} : $row->{field}, 'field' );
            is( $error->position, ( $row->{status} >> 8 ) ? ( $row->{status} >> 8 ) - 1 : undef,
                'position' );
            is( $error->kind, $row->{status} & 255, 'kind' );
            like( $error->kind_name, qr/\A\w+\z/xms, 'kind name' );
            like( $error->reason,    qr/\S/xms,      'C reason' );
            like( "$error",          qr/\S/xms,      'stringifies to a message' );
        }
    );
}

sub check_numeric_details {
    my @fields = qw(expected found index expected_value found_value);
    for my $mask ( 0 .. 31 ) {
        my %detail = ( code => 257, set => $mask, field => 'input', reason => 'test' );
        $detail{ $fields[$_] } = $_ + 1 for 0 .. $#fields;
        my $error
            = eval { Math::RiceMath::Thinfilm::Error->from_detail( \%detail ); 1 }
            ? undef
            : $EVAL_ERROR;
        isa_ok( $error, ['Math::RiceMath::Thinfilm::Error::InvalidInput'] );
        is( $error->set, $mask, 'presence mask' );
        for my $bit ( 0 .. $#fields ) {
            my $field = $fields[$bit];
            is( $error->$field, ( $mask & ( 1 << $bit ) ) ? $detail{$field} : undef, $field );
        }
    }
    return;
}

subtest( 'numeric detail presence bits' => \&check_numeric_details );

subtest(
    'library not found' => sub {
        require Math::RiceMath::Thinfilm::FFI;
        local $ENV{RICEMATH_THINFILM_LIB} = '/nonexistent/libricemath_thinfilm_capi.so';
        my $error = eval { Math::RiceMath::Thinfilm::FFI->library_path; 1 } ? undef : $EVAL_ERROR;
        isa_ok( $error, ['Math::RiceMath::Thinfilm::Error::LibraryNotFound'] );
        like( "$error", qr{ /nonexistent/ .* releases }xms,
            'names override and download location' );
    }
);

subtest(
    'every exported name has POD' => sub {
        my $pod      = slurp("$Bin/../lib/Math/RiceMath/Thinfilm.pm");
        my @exported = @Math::RiceMath::Thinfilm::EXPORT_OK;
        is( scalar @exported, 116, 'fifty-eight functions with an f32 twin each' );
        like( $pod, qr{^=item \s [^\n]* (?<!\w) \Q$_\E (?!\w)}xms, "POD for $_" )
            for grep { !m{_f32\z}xms } @exported;
        like( $pod, qr{^=head1 \s ERRORS}xms, 'ERRORS section' );
    }
);

done_testing();

1;
