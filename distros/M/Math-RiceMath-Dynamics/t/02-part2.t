#<<<
package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use Carp                     qw(croak);
use FindBin                  qw($Bin);
use Math::RiceMath::Dynamics ();
plan( skip_all => 'repository checkout or RICEMATH_DYNAMICS_RESULTS required' )
    if !-e "$Bin/../../.git" && !defined $ENV{RICEMATH_DYNAMICS_RESULTS};
# Given the public API, when loaded, then every requested precision is exported.
my @names = qw(free_response central_difference rayleigh_coefficients rayleigh_ratio
    zeta_from_decay zeta_from_half_power rayleigh_damping_matrix modal_damping_matrix
    modal_damping_ratios harmonic_response resonance_peak modes_work_len modes newmark
    newmark_bilinear newmark_mdof_work_len newmark_mdof piecewise_exact piecewise_peak
    energy_history input_energy_spectrum);
is([sort @Math::RiceMath::Dynamics::EXPORT_OK],
    [sort map {($_, "${_}_f32")} (@names, qw(participation srss cqc_correlation cqc
        modal_time_history modal_force_frf modal_ground_frf step_response
        rectangular_pulse_response ramp_step_response half_sine_pulse_response
        triangular_pulse_response response_spectrum response_spectrum_total
        ductility_demand yield_strength_for_ductility constant_ductility_spectrum))], 'complete export table');
is(length ${Math::RiceMath::Dynamics::FFI::System->new}, 16, 'double system ABI');
is(length ${Math::RiceMath::Dynamics::FFI::System32->new}, 8, 'float system ABI');
is(length ${Math::RiceMath::Dynamics::FFI::Detail->new}, 208, 'detail ABI');
# Given no library at the override, when called, then the loader names both paths.
{
    local $ENV{RICEMATH_DYNAMICS_LIB} = "$Bin/missing-library";
    my $error = dies { Math::RiceMath::Dynamics::rayleigh_ratio( 1, 1, 2 ) };
    isa_ok( $error, ['Math::RiceMath::Dynamics::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_DYNAMICS_LIB.*missing-library/xms, 'loader names the variable and path' );
}
my @recipes = map { [ split /;/xms, $_, -1 ] } split /\n/xms, <<'RECIPES';
sys u0 v0 t;sys u0 v0 t;u v a;;
sys dt init:pair p:rest;sys dt p init out;;out:p3;out
omega_i omega_j zeta_i zeta_j;omega_i omega_j zeta_i zeta_j;a0 a1;;
a0 a1 omega;a0 a1 omega;;;
u_first u_last cycles;u_first u_last cycles;;;
f1 f2;f1 f2;;;
a0 a1 n m:nn k:nn;a0 a1 m k n c;;c:nn;c
n m:nn phi:nn omega2:n zeta:n;m phi omega2 zeta n work c;;work:nn c:nn;c
n c:nn phi:nn omega2:n;c phi omega2 n zeta;;zeta:n;zeta
zeta r;zeta r;rd phase rv ra tr;;
zeta;zeta;r_peak rd_peak;;
n;n;;;
n k:nn m:nn;k m n omega2 phi work;;omega2:n phi:nn work:modes;omega2 phi
sys gamma beta dt init:pair p:rest;sys gamma beta dt p init out;;out:p3;out
sys yield_force hardening dt p:rest;sys yield_force hardening dt p out;;out:p4;out
n;n;;;
n dt m:nn c:nn k:nn u0:n v0:n p:rest;matrices n dt p init work out;;work:mdof out:p3;out
sys dt init:pair p:rest;sys dt p init out;;out:p3;out
sys dt p:rest;sys dt p;;;
sys dt ag:rest;sys dt ag out;;out:ag4;out
dt zeta np periods:np ag:rest;ag dt zeta periods out;;out:periods2;out
RECIPES
sub size_of {
    my ( $shape, $v, $a ) = @_; my $n     = $v->{n} // 0; my %sizes = (pair=>2, n=>$n, nn=>$n*$n, modes=>3*$n*$n,
        mdof=>2*$n*$n+2*$n, np=>$v->{np}, rest=>scalar @{$a});
    return $sizes{$shape} if exists $sizes{$shape};
    my ( $key, $factor ) = $shape =~ /([a-z]+)([0-9])/xms;
    return $factor * @{ $v->{$key} };
}
sub adapt {
    my ( $id, $a ) = @_; my ( $read, $public, $fields, $outputs, $returned ) = @{ $recipes[$id] };
    my %v;
    for my $token ( split /[ ]/xms, $read ) {
        my ( $key, $shape ) = split /:/xms, $token;
        if ( $key eq 'sys' ) { $v{$key} = { omega => shift @{$a}, zeta => shift @{$a} } }
        else { $v{$key} = $shape ? [ splice @{$a}, 0, size_of( $shape, \%v, $a ) ] : shift @{$a} }
    }
    for my $token ( split /[ ]/xms, $outputs ) {
        my ( $key, $shape ) = split /:/xms, $token;
        $v{$key} = [ (0) x size_of( $shape, \%v, $a ) ];
    }
    if ( $id == 16 ) {
        $v{matrices} = { map { $_ => $v{$_} } qw(m c k) };
        $v{init}     = [ @v{qw(u0 v0)} ];
    }
    return ([@v{split /[ ]/xms, $public}], [@v{split /[ ]/xms, $returned}],
        [split /[ ]/xms, $fields]);
}
# Given direct Rust results from one gate run, when both precisions run, then bits agree.
# This stream is made by wasm/examples/fixture_results.rs, calling the Rust core.
my $path = $ENV{RICEMATH_DYNAMICS_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
my (%seen, %inputs);
sub check_row {
    my ($line) = @_;
    chomp $line;
    my ( $tag, $precision, $id, $label, $input, $expected, $status ) = split /\t/xms, $line;
    return if $tag ne 'R' || $id > 20 || $status || ( $seen{"$id:$precision"} // 0 ) >= 2;
    return if $inputs{"$id:$precision:$input"}++;
    my @a = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $input;
    my ( $args, $out, $fields ) = adapt( $id, \@a ); my $function
        = Math::RiceMath::Dynamics->can( $names[$id] . ( $precision eq 'f32' ? '_f32' : q{} ) );
    my $value = $function->( @{$args} );
    my @got   = @{$out} ? map { @{$_} } @{$out} : @{$fields} ? @{$value}{ @{$fields} } : ($value);
    my @want  = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $expected;
    my $pack  = $precision eq 'f32' ? 'f*' : 'd*';
    is( pack( $pack, @got ), pack( $pack, @want ), "$names[$id] $precision Rust bits: $label" );
    ++$seen{"$id:$precision"};
    return;
}
sub replay {
    open my $results, '<', $path or croak "Cannot open Rust results $path: $!";
    while ( my $line = <$results> ) { check_row($line) }
    close $results or croak "Cannot close $path: $!";
    return;
}
replay();
# Work counts at n=1: independently evaluated by the Rust helpers in a native run.
for my $id (0 .. 20) {
    for my $precision (qw(f64 f32)) {
        if ($id == 11 || $id == 15) {
            my $f = Math::RiceMath::Dynamics->can($names[$id] . ($precision eq 'f32' ? '_f32' : q{}));
            is($f->(1), $id == 11 ? 3 : 4, "$names[$id] second input"); ++$seen{"$id:$precision"};
        }
        is($seen{"$id:$precision"}, 2, "$names[$id] $precision has two valid inputs");
    }
}
# Given invalid inputs in each module, when called, then C classes and details survive.
sub errors {
    my @cases = split /\n/xms, <<'ERRORS';
0;0,0,1,0,0;InvalidInput;257;omega;0
1;2,0,2,0,0,0;Unstable;2;;
3;1,1,0;InvalidInput;769;omega;2
9;-1,1;InvalidInput;257;zeta;0
12;1,1,-1;NotPositiveDefinite;3;;
13;2,0,0.5,0.25,0,0,0,0;InvalidInput;1025;dt;3
18;2,0,0,0;InvalidInput;513;dt;1
ERRORS
    for my $case (@cases) {
        my ( $id, $input, $kind, $status, $field, $position ) = split /;/xms, $case, -1;
        my ($args) = adapt( $id, [ split /,/xms, $input ] );
        for my $suffix ( q{}, '_f32' ) {
            my $f = Math::RiceMath::Dynamics->can("$names[$id]$suffix");
            my $e = dies { $f->( @{$args} ) };
            isa_ok( $e, ["Math::RiceMath::Dynamics::Error::$kind"] );
            is( [ $e->status,  $e->field, $e->position ],
                [ $status + 0, $field,    length($position) ? $position + 0 : undef ],
                "$names[$id] C detail"
            );
            is( $e->expected_value, 1, 'unstable limit' )     if $id == 1;
            is( $e->index,          0, 'nonpositive column' ) if $id == 12;
            is($e->kind, $status % 256, 'C kind');
            is($e->kind_name, lc($kind =~ s/([a-z])([A-Z])/$1_$2/gxmsr), 'C kind name');
            is($e->reason, $id == 1 || $id == 12 ? q{} : $id == 9
                ? 'must be finite and not negative' : 'must be finite and greater than 0', 'C reason');
            ok(length("$e"), 'error stringifies');
        }
    }
    return;
}
errors();
my $short = dies { Math::RiceMath::Dynamics::rayleigh_damping_matrix(1,1,[1],[1],1,[]) };
is([$short->expected, $short->found, $short->index], [1,0,undef], 'short buffer presence bits');
# Given a later success, when it runs, then the previous error retains its details.
my @tail = (0, 91); Math::RiceMath::Dynamics::rayleigh_damping_matrix(1,1,[1],[1],1,\@tail);
is(\@tail, [2,91], 'output tail preserved');
is([$short->expected, $short->found], [1,0], 'error survives next call');
my $null = dies { Math::RiceMath::Dynamics::free_response(undef,1,0,0) };
isa_ok($null, ['Math::RiceMath::Dynamics::Error::NullPointer']);
is([$null->status, $null->kind_name, $null->field], [261,'null_pointer','sys'], 'null detail');
open my $pod, '<', "$Bin/../lib/Math/RiceMath/Dynamics.pm" or croak "Cannot open POD: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod or croak "Cannot close POD: $!";
for my $name (@Math::RiceMath::Dynamics::EXPORT_OK) {
    ( my $base = $name ) =~ s/_f32\z//xms;
    like( $text, qr/C<\Q$base\E\(/xms, "$name has POD (including documented f32 twin)" );
}
done_testing;
1;
#>>>
