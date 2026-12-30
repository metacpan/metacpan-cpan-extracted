use strict;
use warnings;
use Test::More 0.96;
use Math::SegmentedEnvelope qw(env spline);

sub shape { env([[0, 1], [1], [1]], @_) }

my $long = join '+', ('t/500') x 500;

# every backend has to agree with the documented tinyexpr semantics
my @cases = (
    ['1/2*t'                => sub { $_[0] / 2 }],
    ['3/2-t'                => sub { 1.5 - $_[0] }],
    ['7%4*t'                => sub { 3 * $_[0] }],
    ['t^2'                  => sub { $_[0]**2 }],
    ['-t^2'                 => sub { $_[0]**2 }],
    ['2^3^2/64*t'           => sub { $_[0] }],
    ['log(t+1)'             => sub { log($_[0] + 1) / log(10) }],
    ['log10(t+1)'           => sub { log($_[0] + 1) / log(10) }],
    ['ln(t+1)'              => sub { log($_[0] + 1) }],
    ['abs(t-1)'             => sub { 1 - $_[0] }],
    ['fac(3)/6*t'           => sub { $_[0] }],
    ['ncr(5,2)/10*t'        => sub { $_[0] }],
    ['npr(4,2)/12*t'        => sub { $_[0] }],
    ['sin(pi*t/2)^2'        => sub { sin(atan2(1, 1) * 2 * $_[0])**2 }],
    ['e^t/e'                => sub { exp($_[0] - 1) }],
    ['pow(t,1/2)'           => sub { sqrt $_[0] }],
    ['1e-3+.5*t'            => sub { 0.001 + $_[0] / 2 }],
    ['(5,t)'                => sub { $_[0] }],
    ['atan2(sin(t),cos(t))' => sub { $_[0] }],
    ['1-(1-pow(t,2)*(1-atan2(0,1)))*exp(0*t)' => sub { $_[0]**2 }],
    [$long                  => sub { $_[0] }],
);

for my $case (@cases) {
    my ($formula, $want) = @$case;
    my $e = shape(morpher_formula => $formula);
    my $backend = $e->morpher_jit_backend;
    my $label = length($formula) > 40 ? substr($formula, 0, 40) . '...' : $formula;
    for my $t (0.25, 0.5, 0.9) {
        my $got = $e->at($t);
        ok(abs($got - $want->($t)) < 1e-9, "$label at $t ($backend)")
            or diag "got $got, want " . $want->($t);
    }
}

subtest 'NaN reaching a combinatoric function is just NaN' => sub {
    for my $formula ('fac(0/0)', 'ncr(0/0,1)', 'ncr(1,0/0)', 'npr(0/0,1)') {
        my $got = shape(morpher_formula => $formula)->at(0.5);
        ok($got != $got, $formula) or diag "got $got";
    }
};

subtest 'copies outlive the envelope that compiled the formula' => sub {
    my $e = shape(morpher_formula => 't^3');
    my %copy = (clone => $e->clone, static => $e->static, clamp => $e->clamp(0, 1));
    $e->morpher_formula('1-t');
    is($copy{clone}->at(0.5), 1 / 8, 'clone unaffected by a new formula');
    undef $e;
    is($copy{static}->(0.5), 1 / 8, 'static');
    is($copy{clamp}->at(0.5), 1 / 8, 'clamp');
    is($copy{clone}->morpher_jit_backend, shape(morpher_formula => 't^3')->morpher_jit_backend, 'same backend');
};

subtest 'explicit is_morph wins over the implied one' => sub {
    for my $args (
        [is_morph => 0, morpher_formula => 't*t*t'],
        [morpher_formula => 't*t*t', is_morph => 0],
    ) {
        ok(!shape(@$args)->is_morph, "new: @$args");
        ok(!spline([0, 1], [0, 1], @$args)->is_morph, "spline: @$args");
    }
    ok(shape(morpher_formula => 't*t*t')->is_morph, 'formula alone enables morphing');
};

subtest 'disabled morphing survives transforms and serialization' => sub {
    my $e = shape(morpher_formula => 't*t*t');
    $e->is_morph(0);
    my %lost;
    for (1 .. 50) {
        $lost{scale}++     if $e->scale(1)->is_morph;
        $lost{from_hash}++ if Math::SegmentedEnvelope->from_hash($e->to_hash)->is_morph;
    }
    is_deeply(\%lost, {}, 'is_morph stays off');
};

done_testing;
