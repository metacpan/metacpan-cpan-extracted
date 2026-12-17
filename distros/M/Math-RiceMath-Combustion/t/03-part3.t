package main;
use 5.020;
use strict;
use warnings;
use autodie;
use English qw(-no_match_vars);
use Test2::V0;
use Math::RiceMath::Combustion ();
use FFI::Platypus;
use File::Temp     qw(tempdir);
use JSON::PP       qw(decode_json);
use File::Basename qw(dirname);
use FindBin        qw($Bin);

# Given a tree outside a git clone, skip the Rust callback and fixture checks.
plan( skip_all => 'repository checkout required' ) if !-e "$Bin/../../.git";

# Expected hex results come from one native Rust core run produced by the gate.
# Given two distinct valid inputs per precision, compare their exact bits (f32 via pack).
my $dir = tempdir( CLEANUP => 1 );
open my $source, '>', "$dir/species.rs";
print {$source} <DATA>;
close $source;
open my $build, '-|', 'nice', '-n', '10', 'cargo', 'build', '--offline', '--locked', '-j', '2',
    '--message-format=json';
my @build_rows = <$build>;
close $build;
my %libs;

for my $line (@build_rows) {
    my $item = decode_json($line);
    next if $item->{reason} ne 'compiler-artifact';
    ( $libs{ $item->{target}{name} } ) = grep {/\.rlib$/xms} @{ $item->{filenames} };
}
my $library = $libs{ricemath_combustion};
my @command = qw(nice -n 10 rustc --edition=2021 --crate-type=cdylib);
push @command, "$dir/species.rs", "--extern=ricemath_combustion=$library";
push @command, map { '-Ldependency=' . dirname($_) } ( $library, $libs{libm} );
is( system( @command, '-o', "$dir/species.so" ), 0, 'Rust callbacks built' );
my $oracle = FFI::Platypus->new( api => 2, lib => ["$dir/species.so"] );
my %evals;

for my $p (qw(f32 f64)) {
    my $type = $p eq 'f32' ? 'float' : 'double';
    $evals{$p}
        = $oracle->function( $p eq 'f32' ? 'eval32' : 'eval64', [ 'sint32', ($type) x 18 ], $type );
}
sub take { my ( $values, $n ) = @_; return splice @{$values}, 0, $n; }
sub listed { my ($values) = @_; return [ take( $values, shift @{$values} ) ]; }

sub decode {
    my ( $keys, $values, $precision, $name ) = @_;
    my @args;
    my %slices = map { $_ => 1 } qw(formula valence fuel oxidizer nu conc molar_mass n work b);
    for my $key ( @{$keys} ) {
        my $value;
        if ( $key eq 'thermo' || $key eq 'system' ) {
            my @thermo;
            for ( 1 .. shift @{$values} ) {
                my @s        = take( $values, 17 );
                my $evaluate = sub { return $evals{$precision}->call( $_[1], $_[2], @s ); };
                push @thermo, { t_low => $s[0], t_high => $s[2], 'eval' => $evaluate };
            }
            $value
                = $key eq 'thermo'
                ? \@thermo
                : {
                thermo  => \@thermo,
                formula => listed($values),
                b       => listed($values)
                };
        }
        elsif ( $key eq 'options' ) {
            $value = { tol => shift @{$values}, max_iter => shift @{$values} };
        }
        elsif ( $slices{$key} && $name ne 'arrhenius_rate' ) {
            my $final
                = $key eq 'b'
                || $key eq 'work'
                || ( $key eq 'oxidizer' && $name eq 'stoichiometric_ratio' )
                || ( $key eq 'nu'       && $name eq 'rate_of_progress' );
            $value = $final ? [ take( $values, scalar @{$values} ) ] : listed($values);
        }
        else { $value = shift @{$values}; }
        push @args, $value;
    }
    return @args;
}
open my $rows, '<', $ENV{RICEMATH_COMBUSTION_RESULTS} // 'target/perl/fixture_results.tsv';
my @rows = <$rows>;
close $rows;
my %wanted = map { $_ => 1 }
    qw(element_totals stoichiometric_ratio equivalence_ratio reaction_h_r reaction_ln_kp reaction_s_r reaction_cp_r reaction_ln_kc arrhenius_rate reverse_rate_constant rate_of_progress frozen_gamma frozen_sound_speed rocket_frozen characteristic_velocity thrust_coefficient exhaust_velocity area_ratio_from_mach pressure_ratio_from_mach mach_from_area_ratio normal_shock mach_from_shock_pressure_ratio rocket_shifting);
my %table = map { ( split /\s+/xms )[0] => [ split /\s+/xms ] }
    grep { $wanted{ ( split /\s+/xms )[0] } } @Math::RiceMath::Combustion::FUNCTIONS;
my ( %seen, %errors );

sub replay {
    my ($line) = @_;
    chomp $line;
    my ( $tag, $precision, $name, $label, $input, $expected, $kind, $field ) = split /\t/xms, $line;
    return if $tag ne 'R' || !exists $table{$name};
    my $full = $name . ( $precision eq 'f32' ? '_f32' : '' );
    return if !$kind && ( $seen{$full}{$input} || scalar keys %{ $seen{$full} // {} } >= 2 );
    return if $kind  && $errors{$full}{$kind}{$field}++;
    my @values = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $input;
    my @keys   = @{ $table{$name} };
    splice @keys, 0, 2;
    my @args = decode( \@keys, \@values, $precision, $name );
    is( scalar @values, 0, "$full consumes its encoded inputs" );
    my $call = Math::RiceMath::Combustion->can($full);

    if ($kind) {
        my $error = dies { $call->(@args); };
        my $class = 'Math::RiceMath::Combustion::Error::'
            . $Math::RiceMath::Combustion::Error::KINDS[$kind];
        isa_ok( $error, $class );
        my $want = $field eq '-' ? '' : $field;
        is( [ $error->kind, $error->field ], [ $kind, $want ],                "$full detail" );
        is( $error->position,                int( $error->status / 256 ) - 1, "$full position" );
        return;
    }
    my $value = $call->(@args);
    my @fields
        = $name eq 'normal_shock'
        ? qw(mach p_ratio rho_ratio t_ratio p0_ratio)
        : qw(t_chamber t_throat pt_pc t_exit velocity_exit area_ratio cstar cf isp_vacuum);
    my @out = ref $value ? map { $value->{$_} } @fields : ($value);
    @out = @{ $args[2] } if $name eq 'element_totals';
    push @out, @{ $args[6] }, @{ $args[7] } if $name eq 'rocket_shifting';
    @out = map { unpack 'f', pack 'f', $_ } @out
        if $precision eq 'f32' && $name ne 'equilibrium_work_len';
    is( join( ',', map { unpack 'H*', pack 'd>', $_ } @out ), $expected, "$full Rust bits" );
    $seen{$full}{$input} = 1;
    return;
}
replay($_) for @rows;
for my $name ( keys %wanted ) {
    for my $suffix ( '', '_f32' ) {
        my $full = $name . $suffix;
        is( scalar keys %{ $seen{$full} // {} }, 2, "$full two distinct inputs" );
    }
}
open my $pod, '<', 'perl/lib/Math/RiceMath/Combustion.pm';
my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$pod> };
close $pod;
like( $text, qr/^\s{4}[^\n]*\b\Q$_\E\b/xms, "$_ POD" ) for @Math::RiceMath::Combustion::EXPORT_OK;

# Given invalid inputs for each module, the C detail survives the exception mapping.
my @bad = (
    [ 'element_totals', [ [1], [1], [ 0, 0 ] ], 769, 'n', 'invalid moles or formula dimensions' ],
    [ 'frozen_gamma',   [ [],  [],  300 ], 769, 'n', 'the sum must be finite and greater than 0' ],
    [ 'area_ratio_from_mach', [ 1, 2 ], 257, 'gamma', 'must be finite and above the lower bound' ],
    [   'rocket_shifting',
        [   { thermo => [], formula => [], b => [] },
            [], 1, 1, 2, { tol => 1e-8, max_iter => 200 },
            [], []
        ],
        257, 'thermo',
        'must hold at least one species'
    ],
);
for my $row (@bad) {
    my ( $name, $args, $status, $field, $reason ) = @{$row};
    for my $suffix ( '', '_f32' ) {
        my $full  = $name . $suffix;
        my $error = dies { Math::RiceMath::Combustion->can($full)->( @{$args} ); };
        isa_ok( $error, 'Math::RiceMath::Combustion::Error::InvalidInput' );
        is( [   map { $error->$_ }
                    qw(status kind kind_name position field reason expected found index expected_value found_value)
            ],
            [ $status, 1, 'invalid_input', int( $status / 256 ) - 1, $field, $reason, (undef) x 5 ],
            "$full complete C detail"
        );
    }
}
done_testing();
1;
__DATA__
use ricemath_combustion::{Nasa7, Thermo};
macro_rules! export { ($name:ident, $t:ty) => { #[no_mangle] pub extern "C" fn $name(k:i32,t:$t,lo:$t,mid:$t,hi:$t,
a:$t,b:$t,c:$t,d:$t,e:$t,f:$t,g:$t,h:$t,i:$t,j:$t,l:$t,m:$t,n:$t,o:$t)->$t {
let s=Nasa7::new(lo,mid,hi,[a,b,c,d,e,f,g],[h,i,j,l,m,n,o]).unwrap();
match k {0=>s.cp_r(t),1=>s.h_rt(t),2=>s.s_r(t),_=>s.g_rt(t)}.unwrap()
}}; } export!(eval64,f64); export!(eval32,f32);
