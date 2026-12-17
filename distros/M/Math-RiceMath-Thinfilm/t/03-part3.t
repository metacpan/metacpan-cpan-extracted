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

# Module => function and argument codes (d number, p polarization, c complex, l layer, L layer
# list, u count, z index) pairs.
my %MODULE = (
    incoherent => [
        internal_transmittance => 'ldd',
        cascade_reflectance    => 'dddddd',
        cascade_transmittance  => 'ddddd',
        slab_reflectance       => 'pdlddd',
        slab_transmittance     => 'pdlddd',
        (   map { ( $_ => 'pdLddd' ) }
                qw(incoherent_stack_reflectance incoherent_stack_transmittance
                incoherent_stack_absorptance)
        ),
    ],
    quarterwave => [
        quarter_wave_thickness      => 'ddd',
        bragg_reflectance           => 'ddudd',
        ideal_ar_index              => 'dd',
        quarter_wave_ar_reflectance => 'ddd',
        v_coat_thicknesses          => 'ddddd',
        bragg_bandwidth             => 'dd',
    ],
    stack => [
        (   map { ( $_ => 'pdLcdd' ) }
                qw(stack_reflection stack_transmission stack_reflectance
                stack_transmittance stack_absorptance stack_layer_absorptances)
        ),
        stack_layer_absorptance  => 'pdLcddz',
        stack_flux_at            => 'pdLcddzd',
        stack_absorption_density => 'pdLcddzd',
    ],
    ellipsometry => [
        ellipsometric_angles          => 'cc',
        pseudo_dielectric             => 'ccdd',
        stack_ellipsometric_angles    => 'dLcdd',
        rho_from_angles               => 'dd',
        ellipsometric_nsc             => 'dd',
        pseudo_dielectric_from_angles => 'dddd',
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
    my %size = ( c => 2 );
    my @call;
    for my $code ( split //xms, $codes ) {
        push @call,
            $code eq 'l' ? { index => [ splice @wire, 0, 2 ], thickness => shift @wire }
            : $code eq 'L'
            ? [ map { +{ index => [ splice @wire, 0, 2 ], thickness => shift @wire } }
                1 .. shift @wire ]
            : $size{$code} ? [ splice @wire, 0, $size{$code} ]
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
            like( $error->reason, qr/\S/xms, 'C reason' );
        }
    );
}

subtest(
    'every name of this row has POD' => sub {
        my $pod = slurp("$Bin/../lib/Math/RiceMath/Thinfilm.pm");
        my %new;
        for my $functions ( values %MODULE ) {
            my %codes = @{$functions};
            $new{$_} = 1 for keys %codes;
        }
        is( scalar keys %new, 29, 'twenty-nine functions' );
        my %exported = map { $_ => 1 } @Math::RiceMath::Thinfilm::EXPORT_OK;
        for my $name ( sort keys %new ) {
            ok( $exported{$name} && $exported{"${name}_f32"},
                "$name and its f32 twin are exported"
            );
            like( $pod, qr{^=item \s [^\n]* (?<!\w) \Q$name\E (?!\w)}xms, "POD for $name" );
        }
    }
);

done_testing();

1;
