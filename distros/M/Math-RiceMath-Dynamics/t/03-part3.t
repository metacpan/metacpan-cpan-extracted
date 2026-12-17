#<<<
package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use FindBin qw($Bin);
use Math::RiceMath::Dynamics ();
plan( skip_all => 'repository checkout or RICEMATH_DYNAMICS_RESULTS required' )
    if !-e "$Bin/../../.git" && !defined $ENV{RICEMATH_DYNAMICS_RESULTS};
my @names = qw(participation srss cqc_correlation cqc modal_time_history modal_force_frf
    modal_ground_frf step_response rectangular_pulse_response ramp_step_response
    half_sine_pulse_response triangular_pulse_response response_spectrum
    response_spectrum_total ductility_demand yield_strength_for_ductility constant_ductility_spectrum);
for my $name (@names) {
    for my $suffix (q{}, '_f32') {
        ok((scalar grep {$_ eq "$name$suffix"} @Math::RiceMath::Dynamics::EXPORT_OK),
            "$name$suffix is exportable");
    }
}
my @recipes = map { [split /;/xms, $_, -1] } split /\n/xms, <<'RECIPES';
n m:nn phi:n iota:n;m n phi iota;gamma effective_mass;;
r:rest;r;;;
beta zeta;beta zeta;;;
zeta n r:n omega:n;r omega zeta;;;
zeta dt n dof omega2:n phi:nn gamma:n ag:rest;basis zeta ag dt dof work out;;work:ag3 out:ag;out
zeta w n omega2:n phi:nn force:n;omega2 phi n zeta force w out;;out:n2;out
zeta w n omega2:n phi:nn gamma:n;basis zeta w out;;out:n2;out
sys t;sys t;u v;;
sys td t;sys td t;u v;;
sys tr t;sys tr t;u v;;
sys td t;sys td t;u v;;
sys td t;sys td t;u v;;
dt zeta np periods:np ag:rest;ag dt zeta periods out;;out:periods3;out
dt zeta np periods:np ag:rest;ag dt zeta periods work out;;work:ag3 out:periods2;out
sys yield_force hardening dt ag:rest;sys yield_force hardening dt ag work;;work:ag4;
sys mu hardening dt ag:rest;sys mu hardening dt ag work;;work:ag4;
dt zeta mu hardening np periods:np ag:rest;ag dt zeta mu hardening periods work out;;work:ag4 out:periods3;out
RECIPES
sub size_of {
    my ($shape, $v, $a) = @_;
    my $n = $v->{n} // 0;
    my %sizes = (n=>$n, nn=>$n*$n, n2=>2*$n, np=>$v->{np}, rest=>scalar @{$a});
    return $sizes{$shape} if exists $sizes{$shape};
    my ($key, $factor) = $shape =~ /([a-z]+)([0-9])?/xms;
    return ($factor // 1) * @{$v->{$key}};
}
sub adapt {
    my ($id, $a) = @_;
    my ($read, $public, $fields, $outputs, $returned) = @{$recipes[$id-21]};
    my %v;
    for my $token (split /[ ]/xms, $read) {
        my ($key, $shape) = split /:/xms, $token;
        if ($key eq 'sys') { $v{$key} = {omega=>shift @{$a}, zeta=>shift @{$a}} }
        else { $v{$key} = $shape ? [splice @{$a}, 0, size_of($shape, \%v, $a)] : shift @{$a} }
    }
    for my $token (split /[ ]/xms, $outputs) {
        my ($key, $shape) = split /:/xms, $token;
        $v{$key} = [(0) x size_of($shape, \%v, $a)];
    }
    $v{basis} = {map {$_=>$v{$_}} qw(omega2 phi n gamma)};
    return ([@v{split /[ ]/xms, $public}], [@v{split /[ ]/xms, $returned}],
        [split /[ ]/xms, $fields]);
}
# Given direct Rust results from one run of wasm/examples/fixture_results.rs,
# when each function runs for two distinct valid inputs, then both precisions match bits.
my $path = $ENV{RICEMATH_DYNAMICS_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
my (%seen, %inputs);
sub check_row {
    my ($line) = @_;
    chomp $line;
    my ($tag, $precision, $id, $label, $input, $expected, $status) = split /\t/xms, $line;
    return if $tag ne 'R' || $id < 21 || $status || ($seen{"$id:$precision"} // 0) >= 2;
    return if $inputs{"$id:$precision:$input"}++;
    my @a = map {unpack 'd>', pack 'H*', $_} split /,/xms, $input;
    my ($args, $out, $fields) = adapt($id, \@a);
    my $name = $names[$id-21] . ($precision eq 'f32' ? '_f32' : q{});
    my $function = Math::RiceMath::Dynamics->can($name);
    ok($function, "$name exists");
    return if !$function;
    my $value = $function->(@{$args});
    my @got = @{$out} ? map {@{$_}} @{$out} : @{$fields} ? @{$value}{@{$fields}} : ($value);
    my @want = map {unpack 'd>', pack 'H*', $_} split /,/xms, $expected;
    my $pack = $precision eq 'f32' ? 'f*' : 'd*';
    is(pack($pack, @got), pack($pack, @want), "$name Rust bits: $label");
    ++$seen{"$id:$precision"};
    return;
}
open my $results, '<', $path or croak "Cannot open Rust results $path: $!";
while (my $line = <$results>) {check_row($line)}
close $results or croak "Cannot close $path: $!";
# A separate direct Rust core run supplies a second total-spectrum input;
# the gate emitter currently has only one distinct successful input for it.
for my $line (split /\n/xms, <<'TOTAL_RESULTS') {check_row($line)}
R	f64	34	second_total	3fc999999999999a,3fb999999999999a,4000000000000000,3fe0000000000000,4000000000000000,0000000000000000,3ff0000000000000,bfe0000000000000,0000000000000000	3fb8c4f58755ed68,3ff20d42a66d517e,3fb7c510db6d3920,3fd6f89559a18ac4	0
R	f32	34	second_total	3fc999999999999a,3fb999999999999a,4000000000000000,3fe0000000000000,4000000000000000,0000000000000000,3ff0000000000000,bfe0000000000000,0000000000000000	3fb8c4f580000000,3ff20d4240000000,3fb7c51180000000,3fd6f895c0000000	0
TOTAL_RESULTS
for my $id (21 .. 37) {
    for my $precision (qw(f64 f32)) {
        is($seen{"$id:$precision"}, 2, "$names[$id-21] $precision has two valid inputs");
    }
}
# Given invalid modal, pulse and spectrum arguments, when called, then C details survive.
for my $suffix (q{}, '_f32') {
    my @cases = (
        ['cqc_correlation', [0, 0.05], 257, 'beta', 0, 'must be finite and greater than 0'],
        ['step_response', [{omega=>2,zeta=>0.05}, -1], 513, 't', 1, 'must be finite and not negative'],
        ['response_spectrum', [[0,1], 0, 0.05, [1], [(0) x 3]], 769, 'dt', 2,
            'must be finite and greater than 0'],
    );
    for my $case (@cases) {
        my ($name, $args, $status, $field, $position, $reason) = @{$case};
        my $f = Math::RiceMath::Dynamics->can("$name$suffix");
        next if !$f;
        my $e = dies {$f->(@{$args})};
        isa_ok($e, ['Math::RiceMath::Dynamics::Error::InvalidInput']);
        is([map {$e->$_} qw(status kind kind_name field position reason expected found index expected_value found_value)],
            [$status, 1, 'invalid_input', $field, $position, $reason, (undef) x 5], "$name$suffix C detail");
    }
}
# Given mismatched or short buffers, when called, then errors preserve the output.
for my $suffix (q{}, '_f32') {
    my $frf = Math::RiceMath::Dynamics->can("modal_ground_frf$suffix");
    my $basis = {omega2=>[4], phi=>[1], n=>1, gamma=>[1]};
    my @out = (17);
    my $short = dies {$frf->($basis, 0.05, 1, \@out)};
    isa_ok($short, ['Math::RiceMath::Dynamics::Error::InvalidInput']);
    is([$short->field, $short->expected, $short->found], ['out',2,1], 'FRF short output');
    is(\@out, [17], 'short output preserved');
    @out = (0,0,91);
    $frf->($basis, 0.05, 1, \@out);
    is($out[2], 91, 'FRF output tail preserved');
    my $cqc = Math::RiceMath::Dynamics->can("cqc$suffix");
    my $mismatch = dies {$cqc->([1,2], [2], 0.05)};
    isa_ok($mismatch, ['Math::RiceMath::Dynamics::Error::InvalidInput']);
    is($mismatch->field, 'omega', 'CQC independent slice lengths reach core');
    my $pulse = Math::RiceMath::Dynamics->can("step_response$suffix");
    my $null = dies {$pulse->(undef, 0)};
    isa_ok($null, ['Math::RiceMath::Dynamics::Error::NullPointer']);
    is([$null->status, $null->field], [261,'sys'], 'pulse null system detail');
}
# Given a later overflowing period, when a spectrum fails, then earlier C rows survive.
for my $suffix (q{}, '_f32') {
    my $spectrum = Math::RiceMath::Dynamics->can("response_spectrum$suffix");
    my @first = (0) x 3;
    $spectrum->([0,1,0], 0.1, 0.05, [1], \@first);
    my @partial = (17) x 7;
    my $tiny = $suffix ? 1e-40 : 1e-310;
    my $error = dies {$spectrum->([0,1,0], 0.1, 0.05, [1,$tiny], \@partial)};
    isa_ok($error, ['Math::RiceMath::Dynamics::Error::InvalidInput']);
    is($error->field, 'omega', 'computed frequency overflow reaches C detail');
    is(\@partial, [@first, (17) x 4], 'earlier row copied; later row and tail preserved');
}
# Given all exports, when their POD is inspected, then every name has a signature.
open my $pod, '<', "$Bin/../lib/Math/RiceMath/Dynamics.pm" or croak "Cannot open POD: $!";
my $text = do {local $/ = undef; <$pod>};
close $pod or croak "Cannot close POD: $!";
for my $name (@Math::RiceMath::Dynamics::EXPORT_OK) {
    (my $base = $name) =~ s/_f32\z//xms;
    like($text, qr/C<\Q$base\E\(/xms, "$name has POD (including documented f32 twin)");
}
done_testing;
1;
#>>>
