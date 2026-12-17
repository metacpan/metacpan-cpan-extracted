package Replay;
use 5.020;
use strict;
use warnings;
use autodie;
use Carp           qw(croak);
use English        qw(-no_match_vars);
use File::Temp     qw(tempdir);
use File::Basename qw(dirname);
use JSON::PP       qw(decode_json);
use FFI::Platypus;
use Math::RiceMath::Combustion ();

# Public sub, argument layout, result layout, and zero-based integer argument positions.
my %integers = (
    equilibrium_work_len => [ 0, 1 ],
    solve_dense          => [0],
    mach_from_area_ratio => [2]
);
my %table;
for my $row (@Math::RiceMath::Combustion::FUNCTIONS) {
    my ( $name, $result, @keys ) = split /\s+/xms, $row;
    $table{$name} = {
        keys     => \@keys,
        result   => $result,
        integers => $integers{$name} // [],
        calls    => [ map { Math::RiceMath::Combustion->can( $name . $_ ) } ( '', '_f32' ) ]
    };
}
my %fields = (
    Equilibrium => [qw(t n_total iterations)],
    Detonation  => [qw(mach p_ratio rho_ratio t_ratio)],
    Shock       => [qw(mach p_ratio rho_ratio t_ratio p0_ratio)],
    Rocket => [qw(t_chamber t_throat pt_pc t_exit velocity_exit area_ratio cstar cf isp_vacuum)],
);
my %slices = map { $_ => 1 }
    qw(a b n work reactants products formula valence fuel oxidizer nu conc molar_mass);
my %final = (
    solve_dense          => 'b',
    element_totals       => 'b',
    stoichiometric_ratio => 'oxidizer',
    rate_of_progress     => 'nu',
    flame_temperature_hp => 'products',
    flame_temperature_uv => 'products'
);

sub function_names { return keys %table; }
sub bits_of        { my ($value) = @_; return sprintf '%016x', unpack 'Q<', pack 'd<', $value; }

sub slots_of {
    my ($text) = @_;
    return ()                 if $text eq '-';
    croak 'invalid hex slots' if $text !~ /\A[0-9a-f]{16}(?:,[0-9a-f]{16})*\z/xms;
    return map { unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $_ } split /,/xms, $text;
}
sub single { my ($value) = @_; return unpack 'f<', pack 'L<', unpack 'L<', pack 'f<', $value; }

sub read_lines {
    my ($path) = @_;
    open my $file, '<', $path;
    my @lines = <$file>;
    close $file;
    my ( @records, $end );
    for my $line (@lines) {
        chomp $line;
        next                     if $line eq '';
        croak 'record after END' if defined $end;
        if ( $line =~ /\AEND[ ]([0-9]+)\z/xms ) { $end = 0 + $1; next; }
        my @parts = split /\t/xms, $line, -1;
        croak "bad replay line: $line"      if @parts != 8 || shift @parts ne 'R';
        croak 'unknown precision'           if $parts[0] ne 'f64' && $parts[0] ne 'f32';
        croak "unknown function: $parts[1]" if !exists $table{ $parts[1] };
        push @records, \@parts;
    }
    croak 'missing END' if !defined $end;
    return ( \@records, $end );
}

sub new {
    my ($class) = @_;

    # Match the existing binding tests: caller-supplied thermo evaluates the Rust species.
    my $dir = tempdir( CLEANUP => 1 );
    open my $source, '>', "$dir/species.rs";
    print {$source} <DATA>;
    close $source;
    open my $build, '-|', 'nice', '-n', '10', 'cargo', 'build', '--offline', '--locked', '-j', '2',
        '--message-format=json';
    my %libs;
    while ( my $line = <$build> ) {
        my $item = decode_json($line);
        next if $item->{reason} ne 'compiler-artifact';
        ( $libs{ $item->{target}{name} } ) = grep {/\.rlib$/xms} @{ $item->{filenames} };
    }
    close $build;
    my $library = $libs{ricemath_combustion};
    my @command = qw(nice -n 10 rustc --edition=2021 --crate-type=cdylib);
    push @command, "$dir/species.rs", "--extern=ricemath_combustion=$library";
    push @command, map { '-Ldependency=' . dirname($_) } ( $library, $libs{libm} );
    croak 'cannot build species callbacks' if system( @command, '-o', "$dir/species.so" ) != 0;
    my $oracle = FFI::Platypus->new( api => 2, lib => ["$dir/species.so"] );
    my %evals;

    for my $precision (qw(f64 f32)) {
        my $type = $precision eq 'f32' ? 'float' : 'double';
        $evals{$precision} = $oracle->function( $precision eq 'f32' ? 'eval32' : 'eval64',
            [ 'sint32', ($type) x 18 ], $type );
    }
    return bless { dir => $dir, oracle => $oracle, evals => \%evals }, $class;
}

sub take {
    my ( $values, $count ) = @_;
    croak 'short argument record' if $count > @{$values};
    return splice @{$values}, 0, $count;
}
sub listed { my ($values) = @_; return [ take( $values, shift @{$values} ) ]; }

sub thermo {
    my ( $self, $values, $precision ) = @_;
    my @thermo;
    for ( 1 .. shift @{$values} ) {
        my @species  = take( $values, 17 );
        my $evaluate = sub { return $self->{evals}{$precision}->call( $_[1], $_[2], @species ); };
        push @thermo, { t_low => $species[0], t_high => $species[2], 'eval' => $evaluate };
    }
    return \@thermo;
}

sub decode {
    my ( $self, $name, $values, $precision ) = @_;
    my @args;
    my %arguments;
    for my $key ( @{ $table{$name}{keys} } ) {
        my $value;
        if ( $key eq 'thermo' || $key eq 'system' ) {
            my $thermo = $self->thermo( $values, $precision );
            $value
                = $key eq 'thermo'
                ? $thermo
                : { thermo => $thermo, formula => listed($values), b => listed($values) };
        }
        elsif ( $key eq 'options' ) {
            $value = { tol => shift @{$values}, max_iter => int shift @{$values} };
        }
        elsif ($slices{$key}
            && $name ne 'arrhenius_rate'
            && !( $name eq 'solve_dense' && $key eq 'n' ) )
        {
            my $final_slice = $key eq 'work' || ( $final{$name} // '' ) eq $key;
            $value = $final_slice ? [ take( $values, scalar @{$values} ) ] : listed($values);
        }
        else { $value = shift @{$values}; }
        $arguments{$key} = $value;
        push @args, $value;
    }
    croak 'extra argument slots' if @{$values};
    $args[$_] = int $args[$_] for @{ $table{$name}{integers} };
    return ( \@args, \%arguments );
}

sub values_of {
    my ( $name, $arguments, $value ) = @_;
    return ( @{ $arguments->{a} }, @{ $arguments->{b} } ) if $name eq 'solve_dense';
    return @{ $arguments->{b} }                           if $name eq 'element_totals';
    my $result = $table{$name}{result};
    my @out    = $result eq 'scalar' ? ($value) : map { $value->{$_} } @{ $fields{$result} };
    push @out, @{ $arguments->{n} }, @{ $arguments->{work} }
        if $result eq 'Equilibrium' || $name eq 'rocket_shifting';
    return @out;
}

sub compare {
    my ( $self, $row ) = @_;
    my ( $precision, $name, $label, $input, $expected, $status, $detail ) = @{$row};
    my @slots = slots_of($input);
    my ( $args, $arguments ) = $self->decode( $name, \@slots, $precision );
    my $call = $table{$name}{calls}[ $precision eq 'f32' ? 1 : 0 ];
    my ( $value, $error );
    {
        local $EVAL_ERROR = q{};
        eval { $value = $call->( @{$args} ); 1; } or $error = $EVAL_ERROR;
    }
    my ( $have_status, $have_detail, $have_bits ) = ( 0, '-', '-' );
    if ($error) {
        croak $error if !ref $error || !$error->isa('Math::RiceMath::Combustion::Error');
        $have_status = $error->status & 255;
        $have_detail = $error->field || '-';
    }
    else {
        my @out = values_of( $name, $arguments, $value );
        @out = map { single($_) } @out if $precision eq 'f32' && $name ne 'equilibrium_work_len';
        $have_bits = join( ',', map { bits_of($_) } @out ) || '-';
    }
    my @differences;
    my $at = "$precision $name $label";
    push @differences, "$at: status $have_status, native $status" if $have_status != $status;
    push @differences, "$at: detail $have_detail, native $detail" if $have_detail ne $detail;
    push @differences, "$at: bits $have_bits, native $expected"   if $have_bits ne $expected;
    return @differences;
}
1;

=head1 NAME

Replay - Exact-bit fixture replay through the public Perl binding

=head1 DESCRIPTION

Reads the native fixture results and decodes positional arguments for both precisions.
Species callbacks use the Rust species implementation, as in the other binding tests.

=cut

__DATA__
use ricemath_combustion::{Nasa7, Thermo};
macro_rules! export { ($name:ident, $t:ty) => { #[no_mangle] pub extern "C" fn $name(k:i32,t:$t,lo:$t,mid:$t,hi:$t,
a:$t,b:$t,c:$t,d:$t,e:$t,f:$t,g:$t,h:$t,i:$t,j:$t,l:$t,m:$t,n:$t,o:$t)->$t {
let s=Nasa7::new(lo,mid,hi,[a,b,c,d,e,f,g],[h,i,j,l,m,n,o]).unwrap();
match k {0=>s.cp_r(t),1=>s.h_rt(t),2=>s.s_r(t),_=>s.g_rt(t)}.unwrap()
}}; } export!(eval64,f64); export!(eval32,f32);
