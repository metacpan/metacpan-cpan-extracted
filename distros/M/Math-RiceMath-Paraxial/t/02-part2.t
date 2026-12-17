package main;
use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use English qw(-no_match_vars);
use FindBin qw($Bin);
require Test2::V0;
Test2::V0->import;

skip_all('repository checkout required') if !-e "$Bin/../../.git";
require Math::RiceMath::Paraxial;

sub text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $value = <$fh>;
    close $fh or croak "Cannot close $path: $OS_ERROR";
    return $value;
}
#<<<
my $root    = "$Bin/../..";
my $header  = text("$root/capi/include/ricemath_paraxial.h");
my @header_names = $header =~ /int32_t\s+rm_paraxial_(\w+)\(/gxms;
my @deferred = qw(rayleigh_range_m2 divergence_half_angle_m2 gouy_phase_hermite_gauss gouy_phase_laguerre_gauss achromat_powers matrix_power system_seidel);
my %deferred = map { ($_ => 1, "${_}_f32" => 1) } @deferred;
my @exports = grep { $_ ne 'error_kind' && !$deferred{$_} } @header_names;
is( [ sort @Math::RiceMath::Paraxial::EXPORT_OK ], [ sort @exports ], 'Bound C computations exclude seven deferred exports' );
my $source  = text("$root/wasm/src/lib.rs");
my ($names) = $source =~ /FUNCTION_NAMES.*?=\s*\[(.*?)\];/xms;
my @names   = $names =~ /c"(\w+)"/gxms;
my %bound   = map { $_ => 1 } @exports;
my %c_exports = map { $_ => 1 } @header_names;
is( [ sort grep { !$c_exports{$_} } @names ], [], 'Every WASM name has a C export' );
my $pod = text("$root/perl/lib/Math/RiceMath/Paraxial.pm");
for my $name (@exports) { like( $pod, qr/\b\Q$name\E\b/xms, "POD covers $name" );
} my @table = @Math::RiceMath::Paraxial::FFI::TABLE;
is( scalar @Math::RiceMath::Paraxial::FFI::TABLE, 42, '42 function table rows' );
my %rows = map { $_->[0] => $_ } @table;
#>>>
my ( %seen, %errors );

sub replay {

    # Given generated inputs, when called, then bits match one native Rust core run
    # (the gate's fixture_results example), not hand-entered reference values.
    for my $line ( split /\n/xms,
        text( $ENV{RICEMATH_PARAXIAL_RESULTS} // "$root/target/perl/fixture_results.tsv" ) )
    {
        next if $line !~ /^R\t/xms;
        my ( undef, $precision, $id, $case, $input, $output, $status, $field ) = split /\t/xms,
            $line;
        my $base = $names[$id];
        next if !$bound{$base};
        my $suffix = $precision eq 'f32' ? '_f32' : q{};
        my $name   = $base . $suffix;
        my @values = map { unpack 'd>', pack 'H*', $_ } split /;/xms, $input;
        my @args;

        for my $parameter ( split /,/xms, $rows{$base}[1] ) {
            my ( $argument, $kind ) = split /:/xms, $parameter;
            next if $kind eq 'size';
            if ( $argument eq 'elements' ) {
                my @matrices;
                while (@values) {
                    push @matrices, { map { $_ => shift @values } qw(a b c d) };
                }
                push @args, \@matrices;
            }
            elsif ( exists $Math::RiceMath::Paraxial::FFI::FIELDS{$kind} ) {
                push @args,
                    { map { $_ => shift @values }
                        @{ $Math::RiceMath::Paraxial::FFI::FIELDS{$kind} } };
            }
            else { push @args, shift @values; }
        }
        my $function = Math::RiceMath::Paraxial->can($name);
        my $result   = eval { $function->(@args) };
        my $error    = $EVAL_ERROR;
        if ($status) {
            my $kind = $status & 255;
            #<<<
            isa_ok($error, 'Math::RiceMath::Paraxial::Error::' . ($kind == 1 ? 'InvalidInput' : 'NoValue'));
            is([$error->kind, $error->field], [$kind, $field eq '-' ? q{} : $field], "$case core detail");
            #>>>
            $errors{$base}++;
            next;
        }
        is( $error, q{}, "$case succeeds" );
        my @actual
            = ref $result eq 'HASH'
            ? @{$result}{ @{ $Math::RiceMath::Paraxial::FFI::FIELDS{ $rows{$base}[2] } } }
            : ref $result eq 'ARRAY' ? @{$result}
            :                          ($result);
        my @expected = map { unpack 'd>', pack 'H*', $_ } split /;/xms, $output;
        my $format   = $suffix ? 'f*' : 'd*';
        is( pack( $format, @actual ), pack( $format, @expected ), "$name $case bits" );
        $seen{$name}{$input} = 1;
    }
    return;
}
replay();
for my $name (@exports) {
    cmp_ok( scalar keys %{ $seen{$name} // {} }, '>=', 2, "$name has two distinct valid inputs" );
}
for my $name (qw(transform_q cardinal_points cavity_waist rayleigh_range)) {
    ok( $errors{$name}, "$name error covered" );
}

# Fixed synthetic mask values exercise fields not supplied by ordinary core errors.
#<<<
my @numbers = qw(expected found index expected_value found_value);
my @values = (64, 65, 3, 1.5, 2.5); my %numbers; @numbers{@numbers} = @values;
for my $mask (0, 1, 2, 4, 8, 16, 31) {
    my $detail = Math::RiceMath::Paraxial::FFI::Detail->new(set => $mask, %numbers);
    my $threw = !eval { Math::RiceMath::Paraxial::Error->from_detail(257, $detail); 1; };
    my $numeric = $EVAL_ERROR;
    ok($threw, "Mask $mask throws");
    is([map {$numeric->$_} @numbers],
       [map {$mask & (1 << $_) ? $values[$_] : undef} 0..$#numbers],
       "Only mask $mask numbers survive");
}
#>>>
# Given invalid module inputs, when called, then the complete C detail survives.
#<<<
my $m = {a=>1,b=>0,c=>0,d=>1};
for my $case ([transform_q=>[$m,{re=>0,im=>0}],513,'q','the imaginary part must be greater than 0'], [cardinal_points=>[$m,0,1],513,'index_in','must be greater than 0'], [cavity_waist=>[-1,1,1,1],257,'length','must be greater than 0'], [rayleigh_range=>[-1,1,1],257,'waist_radius','must be greater than 0']) {
    my ($name,$args,$status,$field,$reason) = @{$case};
    my $failed = !eval {Math::RiceMath::Paraxial->can($name)->(@{$args}); 1;};
    my $error = $EVAL_ERROR;
    ok($failed, "$name fails");
    is([$error->status,$error->kind_name,$error->field,$error->reason,$error->position,$error->expected], [$status,'invalid_input',$field,$reason,($status>>8)-1,undef], "$name C detail");
}
#>>>
my $library_test
    = q{require Math::RiceMath::Paraxial; eval { Math::RiceMath::Paraxial::rayleigh_range(1,1,1) }; my $e = $@; exit(ref($e) eq 'Math::RiceMath::Paraxial::Error::LibraryNotFound' && "$e" =~ /RICEMATH_PARAXIAL_LIB/ && "$e" =~ /target/ ? 0 : 1)};
{
    local $ENV{RICEMATH_PARAXIAL_LIB} = "$root/target/nonexistent-paraxial-library";
    is( system( $EXECUTABLE_NAME, '-I', "$root/perl/lib", '-e', $library_test ),
        0, 'Missing override throws typed error naming both locations' );
}
done_testing();
1;
