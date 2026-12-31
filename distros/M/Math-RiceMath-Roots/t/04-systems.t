package main;
use strict;
use warnings;
use Carp qw(croak);
use if !$^C, 'Test2::V0';
## no critic (Modules::ProhibitConditionalUseStatements) -- Syntax checks run without optional test dependencies.
my $loaded = eval { require Math::RiceMath::Roots; 1; };
if ( !$loaded ) {
    my $error = $@;
    croak $error if $ENV{RICEMATH_ROOTS_LIB} || "$error" !~ /LibraryNotFound/x;
    plan( skip_all => 'native library is not installed' );
}
plan( skip_all => 'repository checkout required for the reference data' )
    if !-r 'tests/systems_data/systems.tsv';
Math::RiceMath::Roots->import(
    qw(solve_system solve_system_f32 solve_system_with_jacobian solve_system_with_jacobian_f32
        system_work_len system_default_options system_default_options_f32)
);
## no critic (ErrorHandling::RequireCheckingReturnValueOfEval, References::ProhibitDoubleSigils) -- Exception tests inspect the saved error directly.

# The reference data come from tests/systems_data/systems.tsv (read in place).
sub column {
    my ( $name, $col ) = @_;
    open my $file, '<', 'tests/systems_data/systems.tsv' or croak "systems.tsv: $!";
    while ( my $line = <$file> ) {
        chomp $line;
        my @c = split /\t/x, $line, -1;
        next if $c[0] ne $name;
        close $file or croak $!;
        return [ grep {length} split /;/x, $c[$col] ];
    }
    croak "no case $name";
}

sub rosen { my ($x) = @_; return [ 10 * ( $x->[1] - $x->[0]**2 ), 1 - $x->[0] ]; }
sub rosen_jac { my ($x) = @_; return [ -20 * $x->[0], 10, -1, 0 ]; }

is( system_work_len(2), 30, 'work length' );
is( system_work_len(0), 0,  'work length outside range' );
ok( system_default_options()->{max_evals} > 0,     'default options' );
ok( system_default_options_f32()->{max_evals} > 0, 'default float options' );
my ( $x0, $root ) = ( column( 'rosenbrock', 2 ), column( 'rosenbrock', 4 ) );
for my $r ( solve_system( \&rosen, $x0 ), solve_system_with_jacobian( \&rosen, \&rosen_jac, $x0 ) )
{
    ok( abs( $r->{x}[$_] - $root->[$_] ) < 1e-9, "rosenbrock root $_" ) for 0, 1;
}
my $jr = solve_system_with_jacobian( \&rosen, \&rosen_jac, $x0 );
ok( $jr->{jacobian_evaluations} > 0, 'Jacobian was used' );
my $circle = sub { my ($x) = @_; return [ $x->[0]**2 + $x->[1]**2 - 4, $x->[0] * $x->[1] - 1 ]; };
my $ref    = column( 'circle_hyperbola', 4 );
my $r32    = solve_system_f32( $circle, column( 'circle_hyperbola', 2 ) );
ok( abs( $r32->{x}[$_] - $ref->[$_] ) < 1e-3, "float circle root $_" ) for 0, 1;
my $j32 = solve_system_with_jacobian_f32(
    $circle,
    sub { my ($x) = @_; return [ 2 * $x->[0], 2 * $x->[1], $x->[1], $x->[0] ]; },
    column( 'circle_hyperbola', 2 )
);
ok( abs( $j32->{x}[$_] - $ref->[$_] ) < 1e-3, "float Jacobian circle root $_" ) for 0, 1;

eval {
    solve_system( sub { return; }, [ 1, 1 ] );
};
isa_ok( $@, ['Math::RiceMath::Roots::Error::InvalidInput'], 'refused point' );
eval { solve_system( \&rosen, [] ) };
isa_ok( $@, ['Math::RiceMath::Roots::Error::InvalidInput'], 'n = 0' );
eval {
    solve_system( sub { die "boom\n" }, [ 1, 1 ] );
};
is( $@, "boom\n", 'callback exception kept' );

# The example of docs/perl.md prints the documented output.
open my $doc, '<', 'docs/perl.md' or croak "perl.md: $!";
my $text = do { local $/ = undef; <$doc> };
close $doc or croak $!;
my $start   = qr/use[ ]Math::RiceMath::Roots[ ]qw\(solve_system\);/x;
my $opening = qr/```perl\n($start.*?)```\s*/sx;
my $marker  = qr/<!--[ ]systems[ ]example[ ]output[ ]-->\s*```text\n(.*?)```/sx;
my ( $code, $want ) = $text =~ /$opening$marker/x;
ok( defined $code, 'document has the systems example' );
open my $pipe, '-|', $^X, '-Iperl/lib', '-e', $code or croak $!;
my $got = do { local $/ = undef; <$pipe> };
close $pipe or croak $!;
is( $got, $want, 'documented output' );
done_testing();
1;
