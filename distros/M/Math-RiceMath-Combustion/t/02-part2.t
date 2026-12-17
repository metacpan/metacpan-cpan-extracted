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

# Exact hex results below are read from one run of the Rust core, not oracle tolerances.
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
        elsif ( $key =~ /^(?:a|b|n|work|reactants|products)$/xms
            && !( $key eq 'n' && $name eq 'solve_dense' ) )
        {
            my $final
                = $key eq 'b'
                || $key eq 'work'
                || ( $key eq 'products' && $name =~ /^flame_temperature_(?:hp|uv)$/xms );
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
    qw(solve_dense equilibrium_work_len equilibrium_tp mixture_cp_r mixture_h_r mixture_s_r temperature_from_enthalpy temperature_from_entropy equilibrium_hp equilibrium_sp mixture_u_r flame_temperature_hp flame_temperature_uv explosion_pressure_ratio flame_temperature_hp_loss preheat_temperature_hp cj_detonation);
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
    my @out
        = ref $value
        ? map { $value->{$_} }
        ( $name eq 'cj_detonation' ? qw(mach p_ratio rho_ratio t_ratio) : qw(t n_total iterations) )
        : ($value);
    @out = ( @{ $args[1] }, @{ $args[2] } ) if $name eq 'solve_dense';
    push @out, @{ $args[4] }, @{ $args[5] } if $name =~ /^equilibrium_(?:tp|hp|sp)$/xms;
    @out = map { unpack 'f', pack 'f', $_ } @out
        if $precision eq 'f32' && $name ne 'equilibrium_work_len';
    is( join( ',', map { unpack 'H*', pack 'd>', $_ } @out ), $expected, "$full Rust bits" );
    $seen{$full}{$input} = 1;
    return;
}
replay($_) for @rows;
for my $full ( map { ( $_, $_ . '_f32' ) } sort keys %wanted ) {
    is( scalar keys %{ $seen{$full} // {} }, 2, "$full two distinct inputs" );
}
open my $pod, '<', 'perl/lib/Math/RiceMath/Combustion.pm';
my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$pod> };
close $pod;
like( $text, qr/^\s{4}[^\n]*\b\Q$_\E\b/xms, "$_ POD" )
    for @Math::RiceMath::Combustion::EXPORT_OK;
my $error  = dies { Math::RiceMath::Combustion::solve_dense( 2, [1], [ 1, 2 ] ); };
my @detail = map { $error->$_ } qw(status field expected found index);
is( \@detail, [ 513, 'a', (undef) x 3 ], 'C shape detail and unset numbers' );
done_testing();
1;
__DATA__
use ricemath_combustion::{Nasa7, Thermo};
macro_rules! export { ($name:ident, $t:ty) => { #[no_mangle] pub extern "C" fn $name(k:i32,t:$t,lo:$t,mid:$t,hi:$t,
a:$t,b:$t,c:$t,d:$t,e:$t,f:$t,g:$t,h:$t,i:$t,j:$t,l:$t,m:$t,n:$t,o:$t)->$t {
let s=Nasa7::new(lo,mid,hi,[a,b,c,d,e,f,g],[h,i,j,l,m,n,o]).unwrap();
match k {0=>s.cp_r(t),1=>s.h_rt(t),2=>s.s_r(t),_=>s.g_rt(t)}.unwrap()
}}; } export!(eval64,f64); export!(eval32,f32);
