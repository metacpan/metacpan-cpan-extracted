package Replay;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use File::Spec;
use File::Temp             qw(tempdir);
use File::Basename         qw(dirname);
use Cwd                    qw(abs_path);
use Math::RiceMath::HtConv ();
my %functions;

while ( my $line = <DATA> ) {
    my ( $name, $module, @args ) = split /\s+/xms, $line;
    my $group    = pop @args;
    my @integers = grep { $args[$_] =~ /\A(?:layout|rows|heat_flow|assisting)\z/xms } 0 .. $#args;
    $functions{$name} = {
        module   => $module,
        args     => \@args,
        integers => \@integers,
        group    => $group,
        f64      => Math::RiceMath::HtConv->can($name),
        f32      => Math::RiceMath::HtConv->can("${name}_f32")
    };
}
sub function_names { my @names = sort keys %functions; return @names; }

sub native_names {
    return grep { $functions{$_}{group} eq 'native' } function_names();
}

sub number {
    my ($hex) = @_;
    my $word  = unpack 'Q>', pack 'H16', $hex;
    return unpack 'd<', pack 'Q<', $word;
}
sub bits { my ($value) = @_; return sprintf '%016x', unpack 'Q<', pack 'd<', $value; }

sub read_lines {
    my ($file) = @_;
    open my $fh, '<', $file or croak "Cannot open $file: $!";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $file: $!";
    return @lines;
}

sub write_text {
    my ( $file, $text ) = @_;
    open my $fh, '>', $file or croak "Cannot open $file: $!";
    print {$fh} $text;
    close $fh or croak "Cannot close $file: $!";
    return;
}

sub decode_line {
    my ($line) = @_;
    chomp $line;
    my @fields = split /\t/xms, $line, -1;
    croak 'expected eight fields in R line' if @fields != 8 || $fields[0] ne 'R';
    my ( undef, $precision, $name, $id, $args, $status, $result, $field ) = @fields;
    croak 'unknown precision'      if $precision ne 'f64' && $precision ne 'f32';
    croak "unknown function $name" if !exists $functions{$name};
    croak 'invalid argument bits'  if $args   !~ /\A[0-9a-f]{16}(?:,[0-9a-f]{16})*\z/xms;
    croak 'invalid status'         if $status !~ /\A[0-9]+\z/xms;
    return {
        precision => $precision,
        name      => $name,
        id        => $id,
        args      => [ map { number($_) } split /,/xms, $args ],
        status    => 0 + $status,
        result    => $result,
        field     => $field eq '-' ? q{} : $field
    };
}

sub read_results {
    my $file = $ENV{RICEMATH_HT_CONV_RESULTS};
    croak 'RICEMATH_HT_CONV_RESULTS must name the native fixture results file' if !$file;
    my ( @rows, $end );
    for my $line ( read_lines($file) ) {
        croak 'record after END' if defined $end;
        if ( $line =~ /\AEND[ ]([0-9]+)\s*\z/xms ) { $end = 0 + $1; }
        else                                       { push @rows, decode_line($line); }
    }
    croak 'missing END' if !defined $end;
    return ( \@rows, $end );
}

sub compare_call {
    my ($row) = @_;
    my $entry = $functions{ $row->{name} };
    my @args  = @{ $row->{args} };
    for my $position ( @{ $entry->{integers} } ) {
        croak 'noninteger C argument' if int( $args[$position] ) != $args[$position];
        $args[$position] = int $args[$position];
    }
    my $result;
    my $ok    = eval { $result = $entry->{ $row->{precision} }->(@args); 1 };
    my $error = $@;
    if ( !$ok ) {
        croak "unexpected exception: $error"
            if !ref $error || !$error->isa('Math::RiceMath::HtConv::Error');
        croak "status: " . $error->status . " != $row->{status}"
            if $error->status != $row->{status};
        croak "detail field: " . $error->field . " != $row->{field}"
            if $error->field ne $row->{field};
        croak 'error has result bits' if $row->{result} ne '-';
        return;
    }
    croak "success instead of status $row->{status}" if $row->{status} != 0;
    my $value = $result->{value};
    croak 'non-f32 result'
        if $row->{precision} eq 'f32'
        && bits($value) ne bits( unpack 'f<', pack 'f<', $value );
    my $actual = join q{,}, map { bits($_) } $value, $result->{out_of_range};
    croak "result bits: $actual != $row->{result}" if $actual ne $row->{result};
    croak 'success detail field is not empty'      if length $row->{field};
    return;
}

# Additional fixtures use several headers. Only their input columns feed the Rust reference.
sub extra_inputs {
    my ($root) = @_;
    my @records;
    for my $file ( sort glob File::Spec->catfile( $root, 'tests', 'data', '*.tsv' ) ) {
        my ( @columns, $line_number );
        for my $line ( read_lines($file) ) {
            $line_number++;
            next if $line =~ /\A\#/xms;
            chomp $line;
            my @values = split /\t/xms, $line;
            if ( $values[0] eq 'function' ) { @columns = @values; next; }
            my $name  = $values[0];
            my $entry = $functions{$name} or croak "unknown fixture function $name";
            my %values;
            @values{@columns} = @values if @columns;
            my @args;

            for my $i ( 0 .. $#{ $entry->{args} } ) {
                my $arg = $entry->{args}[$i];
                my $value
                    = @columns
                    ? ( $values{$arg} // $values{ 'a' . ( $i + 1 ) } )
                    : $values[ $i + ( $file =~ /liquid_metal/xms ? 2 : 1 ) ];
                $value = $values{variant} eq 'assisting' ? 1 : 0 if $arg eq 'assisting';
                croak "missing $arg in $file:$line_number" if !defined $value || $value eq '-';
                push @args, bits( 0 + $value );
            }
            my $type = $file =~ /_f32[.]tsv\z/xms ? 'f32' : 'f64';
            push @records, join "\t", 'R', $type, $name, "$file:$line_number", join q{,}, @args;
        }
    }
    return \@records;
}

sub extra_results {
    my $root    = abs_path( File::Spec->catdir( dirname(__FILE__), '..', '..', '..' ) );
    my $records = extra_inputs($root);
    my $dir     = tempdir( CLEANUP => 1 );
    my $input   = File::Spec->catfile( $dir, 'inputs.tsv' );
    open my $in, '>', $input or croak "Cannot open $input: $!";
    print {$in} join "\n", @{$records};
    close $in or croak "Cannot close $input: $!";
    my $source         = File::Spec->catfile( $dir, 'reference.rs' );
    my $program_source = q{};
    $program_source .= "use ricemath_ht_conv::{Error, Estimate};\n";

    for my $type (qw(f64 f32)) {
        $program_source
            .= "fn call_$type(name: &str, a: &[f64]) -> (Result<Estimate<$type>, Error>, Vec<&'static str>) { match name {\n";
        for my $name ( function_names() ) {
            next if $functions{$name}{group} ne 'extra';
            my $entry = $functions{$name};
            my @args = map { $entry->{args}[$_] eq 'assisting' ? "a[$_] != 0.0" : "a[$_] as $type" }
                0 .. $#{ $entry->{args} };
            my $call
                = "ricemath_ht_conv::$entry->{module}::${name}::<$type>("
                . join( q{,}, @args ) . ')';
            $call .= '.map(|value| Estimate { value, out_of_range: None })'
                if $name =~ /\A(?:rectangular_hydraulic_diameter|unheated_start_)/xms;
            my $names = join q{,}, map {qq{"$_"}} @{ $entry->{args} };
            $program_source .= qq{"$name" => ($call, vec![$names]),\n};
        }
        $program_source .= "_ => panic!(\"unknown function\") } }\n";
    }
    $program_source .= <<'RUST';
fn main() {
    let text = std::fs::read_to_string(std::env::args().nth(1).unwrap()).unwrap();
    for line in text.lines() {
        let c: Vec<_> = line.split('\t').collect();
        let a: Vec<_> = c[4].split(',').map(|s| f64::from_bits(u64::from_str_radix(s,16).unwrap())).collect();
        let (result, names) = if c[1] == "f32" {
            let (r,n) = call_f32(c[2], &a);
            (r.map(|e| Estimate {value: f64::from(e.value), out_of_range:e.out_of_range}),n)
        } else { call_f64(c[2], &a) };
        let (code, bits, field) = match result {
            Ok(e) => {
                let range: f64 = match e.out_of_range {
                    None => 0.0, Some("re")=>1.0, Some("pr")=>2.0, Some("ra")=>3.0,
                    Some("re_c")=>4.0, Some("viscosity_ratio")=>5.0, Some("h_over_l")=>6.0,
                    Some("st_over_sl")=>7.0, Some("pe")=>8.0, Some("gz")=>9.0, _=>255.0
                };
                (0,format!("{:016x},{:016x}",e.value.to_bits(),range.to_bits()),"-")
            },
            Err(Error::InvalidInput {name,..}) => (257 + 256*names.iter().position(|n| *n==name).unwrap(),"-".into(),name),
            Err(Error::NoValue {..}) => (2,"-".into(),"-"),
            Err(e) => panic!("unexpected error {e}"),
        };
        println!("{line}\t{code}\t{bits}\t{field}");
    }
}
RUST
    write_text( $source, $program_source );
    my $manifest = File::Spec->catfile( $dir, 'Cargo.toml' );
    write_text( $manifest,
        qq{[workspace]\n[package]\nname = "perl-fixture-reference"\nversion = "0.0.0"\nedition = "2024"\n[[bin]]\nname = "reference"\npath = "reference.rs"\n[dependencies]\nricemath-ht-conv = { path = "$root" }\n}
    );
    open my $out, '-|', 'nice', '-n', '10', 'cargo', 'run', '--offline', '--quiet', '-j', '2',
        '--manifest-path', $manifest, '--', $input
        or croak 'Cannot run Rust reference';
    my @rows = map { decode_line($_) } <$out>;
    close $out or croak 'Rust reference execution failed';
    croak 'Rust reference row count' if @rows != @{$records};
    return \@rows;
}
1;

=head1 NAME

Replay - Compare Perl fixture calls with native Rust result bits and errors

=head1 DESCRIPTION

Reads R records and an END count from RICEMATH_HT_CONV_RESULTS. Additional
fixture inputs are evaluated by a temporary Rust program against the core.
No fixture reference value comes from the Perl binding or its C exports.

=cut

__DATA__
concentric_cylinders_conductivity_ratio annulus ra pr diameter_ratio native
concentric_spheres_conductivity_ratio annulus ra pr diameter_ratio native
churchill_bernstein_cylinder_nusselt cylinder_sphere re pr native
zukauskas_cylinder_nusselt cylinder_sphere re pr pr_wall native
whitaker_sphere_nusselt cylinder_sphere re pr viscosity_ratio native
hollands_horizontal_enclosure_nusselt enclosure ra native
globe_dropkin_horizontal_enclosure_nusselt enclosure ra pr native
catton_vertical_enclosure_nusselt enclosure ra pr h_over_l native
macgregor_emery_vertical_enclosure_nusselt enclosure ra pr h_over_l native
flat_plate_laminar_local_nusselt flat_plate re pr native
flat_plate_laminar_average_nusselt flat_plate re pr native
flat_plate_turbulent_local_nusselt flat_plate re pr native
flat_plate_mixed_average_nusselt flat_plate re pr re_c native
churchill_ozoe_flat_plate_local_nusselt flat_plate re pr native
horizontal_plate_upper_hot_nusselt horizontal_plate ra native
horizontal_plate_lower_hot_nusselt horizontal_plate ra native
sieder_tate_turbulent_nusselt internal_classic re pr viscosity_ratio native
colburn_nusselt internal_classic re pr native
petukhov_nusselt internal_classic re pr fd native
fand_cylinder_nusselt cylinder_sphere re pr extra
perkins_leppert_cylinder_nusselt cylinder_sphere re pr viscosity_ratio extra
sanitjai_goldstein_cylinder_nusselt cylinder_sphere re pr extra
flat_plate_laminar_heat_flux_local_nusselt flat_plate re pr extra
flat_plate_turbulent_heat_flux_local_nusselt flat_plate re pr extra
churchill_ozoe_heat_flux_local_nusselt flat_plate re pr extra
unheated_start_laminar_factor flat_plate xi_over_x extra
unheated_start_turbulent_factor flat_plate xi_over_x extra
seban_shimazaki_nusselt internal_classic pe extra
skupinski_nusselt internal_classic pe extra
lyon_nusselt internal_classic pe extra
hausen_nusselt internal_laminar re pr d_over_l native
sieder_tate_laminar_nusselt internal_laminar re pr d_over_l viscosity_ratio native
vdi_laminar_mean_nusselt_t internal_laminar re pr d_over_l extra
shah_entry_mean_nusselt_t internal_laminar re pr d_over_l extra
shah_london_rectangular_nusselt_t internal_laminar aspect extra
shah_london_rectangular_nusselt_h1 internal_laminar aspect extra
rectangular_hydraulic_diameter internal_laminar width height extra
dittus_boelter_nusselt internal_turbulent re pr heat_flow native
gnielinski_nusselt internal_turbulent re pr fd native
petukhov_friction_factor internal_turbulent re native
haaland_friction_factor internal_turbulent re rel_roughness extra
swamee_jain_friction_factor internal_turbulent re rel_roughness extra
colebrook_friction_factor internal_turbulent re rel_roughness extra
churchill_chu_vertical_plate_nusselt natural_external ra pr native
churchill_chu_vertical_plate_laminar_nusselt natural_external ra pr native
churchill_chu_horizontal_cylinder_nusselt natural_external ra pr native
churchill_sphere_natural_nusselt natural_external ra pr native
mixed_convection_nusselt natural_external nu_forced nu_natural exponent assisting extra
richardson_number natural_external gr re extra
popiel_churchill_vertical_cylinder_nusselt natural_external ra pr l_over_d extra
kuehn_goldstein_horizontal_cylinder_nusselt natural_external ra pr extra
zukauskas_tube_bank_nusselt tube_bank layout re pr pr_wall st_over_sl native
zukauskas_row_correction tube_bank layout rows native
tube_bank_max_velocity_ratio tube_bank layout st_over_d sl_over_d native
