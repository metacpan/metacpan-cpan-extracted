use strict;
use warnings;
use Test::More 0.96;
use Math::SegmentedEnvelope qw(env perc asr);

{ package My::Envelope; our @ISA = 'Math::SegmentedEnvelope'; }

sub near {
    my ($got, $want, $name, $eps) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    ok(abs($got - $want) <= ($eps || 1e-9), $name) or diag "got $got, want $want";
}

sub ramp { my $curve = shift; env([[0, 1], [1], [$curve]], @_) }

subtest 'area follows the curve' => sub {
    near(ramp(1)->area,  1 / 2, 'curve 1');
    near(ramp(2)->area,  1 / 3, 'curve 2');
    near(ramp(-3)->area, 3 / 4, 'curve -3');
    near(ramp(0)->area,  1,     'curve 0');
    near(env([[1, 3, -1], [2, 0.5], [2, -2]])->area, 2 * (1 + 2 / 3) + 0.5 * (3 - 4 * 2 / 3), 'several segments');
    near(env([[0, 5, 1, 1], [0, 0, 2], [1, 1, 1]])->area, 2, 'zero-length segments add nothing');
};

subtest 'area follows the morpher' => sub {
    near(ramp(2, is_morph => 1)->area, 3 / 8, 'default sine, curve 2', 1e-6);
    near(ramp(1, morpher_formula => 't^3')->area,  1 / 4, 'formula', 1e-6);
    near(ramp(-1, morpher_formula => 't^3')->area, 3 / 4, 'formula, negative curve', 1e-6);
    near(ramp(1, is_morph => 1, morpher => sub { $_[0]**3 })->area, 1 / 4, 'Perl callback', 1e-6);
    for my $name (qw(bounce_out elastic_inout back_in circ_in welch)) {
        for my $curve (1.5, -2) {
            my $e = ramp($curve, morpher_formula => $name);
            my ($sum, $n) = (0, 20_000);
            $sum += $e->at(($_ + 0.5) / $n) for 0 .. $n - 1;
            near($e->area, $sum / $n, "$name, curve $curve", 1e-4);
        }
    }
};

subtest 'integrate accumulates the same area' => sub {
    my $e = env([[0, 1, 0], [1, 2], [2, -3]]);
    my @levels = $e->integrate->levels;
    near($levels[0], 0, 'starts at 0');
    near($levels[1], 1 / 3, 'first segment');
    near($levels[2], $e->area, 'ends at area');
    near($levels[2], 1 / 3 + 2 / 4, 'total');
    near((ramp(1, morpher_formula => 't^3')->integrate->levels)[1], 1 / 4, 'morphed', 1e-6);
};

subtest 'min_value and max_value reach the breakpoints' => sub {
    is(ramp(1)->max_value, 1, 'end point');
    is(perc(0.0001, 1)->max_value, 1, 'short attack');
    is(env([[2, -1, 2], [1, 1e-5], [3, 3]])->min_value, -1, 'short release');
    near(ramp(1, morpher_formula => 'back_out')->max_value, 1.1, 'overshooting morpher', 1e-3);
    near(ramp(1, morpher_formula => 'welch')->max_value, 1, 'morpher peaking mid-segment', 1e-5);
    is(env([[0, 1, 5, 1, 0], [1, 0, 0, 1], [1, 1, 1, 1]])->max_value, 1, 'level between zero-length segments');
    is(env([[5, 0, 1], [0, 1], [1, 1]])->max_value, 5, 'start level of a zero-length first segment');
    is(env([[1, 1, 1, 0], [0.1, 0.5, 0], [1, 1, 1]], is_hold => 1)->min_value, 0, 'held level after a zero-length last segment');
    is(env([[3, 4], [0], [1]])->max_value, env([[3, 4], [0], [1]])->at(0), 'zero duration');
};

subtest 'normalize hits the requested range' => sub {
    is_deeply([ramp(1)->normalize->levels], [0, 1], 'already normalized');
    is_deeply([env([[2, 6, 4], [1, 1], [1, 2]])->normalize(-1, 1)->levels], [-1, 1, 0], 'to [-1, 1]');
    is_deeply([asr(0, 1, 0)->normalize->levels], [0, 1, 1, 0], 'gate with zero-length attack and release');
};

subtest 'exports include the end point' => sub {
    my ($data) = ramp(1)->to_glsl(samples => 5) =~ /float\[5\]\(([^)]*)\)/;
    is($data, '0.00000, 0.25000, 0.50000, 0.75000, 1.00000', 'to_glsl');
    my ($points) = ramp(1)->to_svg(width => 120, height => 120, samples => 3) =~ /polyline points="([^"]*)"/;
    is($points, '10.0,110.0 60.0,60.0 110.0,10.0', 'to_svg');
};

subtest 'resampling never wraps the last level' => sub {
    my %bad;
    for my $dur (map { $_ / 100 } 1 .. 100) {
        my $e = env([[0, 1], [$dur], [1]]);
        for my $n (1 .. 20) {
            $bad{resample}++ if abs($e->resample($n)->level(-1) - 1) > 1e-9;
            $bad{trim}++     if abs($e->trim(0, $dur, segments => $n)->level(-1) - 1) > 1e-9;
            $bad{add}++      if abs($e->add($e, segments => $n)->level(-1) - 2) > 1e-9;
        }
    }
    is_deeply(\%bad, {}, 'last level is the end level');
};

subtest 'rounding past the end is still the end' => sub {
    # ten times 0.1 is just under 1 in double precision, exactly 1 on x87
    my $e = env([[0 .. 10], [(0.1) x 10], [(1) x 10]]);
    near($e->at(1), 10, 'at');
    near($e->static->(1), 10, 'static');
    is($e->segment_at(1), 9, 'segment_at');
    near($e->trim(0, 1)->level(-1), 10, 'trim');
    near($e->at(1.001), 0.01, 'a real overshoot still wraps');
};

subtest 'zero-length segments' => sub {
    my $e = perc(0, 0.5);
    my $fresh = $e->at(0);
    $e->at(0.3);
    is($e->at(0), $fresh, 'at(0) does not depend on the previous call');
    my @table = $e->table(4, 2);
    is_deeply([@table[0, 1]], [@table[2, 3]], 'every table cycle is the same');

    my $step = env([[0, 1, 5, 6], [1, 0, 1], [1, 1, 1]]);
    is($step->at(1), 1, 'jump approached from the left');
    $step->at(1.5);
    is($step->at(1), 1, 'jump approached from the right');

    my $gate = asr(0.1, 0.5, 0, is_hold => 1);
    is($gate->at(5), 0, 'is_hold settles on the final level');
    is($gate->static->(5), 0, 'static too');
    is($gate->at($gate->duration), 1, 'but not before the end has passed');
};

subtest 'undershooting morphers keep their sign' => sub {
    my $s = 1.70158;
    my $e = ramp(1, morpher_formula => 'back_in');
    my $want = 0.4**2 * (($s + 1) * 0.4 - $s);
    cmp_ok($want, '<', 0, 'back_in dips below zero');
    near($e->at(0.4), $want, 'at');
    near($e->reverse->at(0.6), $want, 'reverse mirrors it');
    near(ramp(1, morpher_formula => 'back_inout')->at(0.2) + ramp(1, morpher_formula => 'back_inout')->at(0.8), 1, 'back_inout is symmetric');
};

subtest 'morpher callback may grow the Perl stack' => sub {
    my $cb = sub {
        my $t = $_[0];
        my ($sum, $n) = (0, 5000);
        $sum += $_ for map { $t } 1 .. $n;
        return $sum / $n;
    };
    my $new = sub { ramp(1, is_morph => 1, morpher => $cb) };
    near($new->()->max_value, 1, 'max_value');
    near($new->()->area, 0.5, 'area');
    my @table = $new->()->table(4);
    is(scalar @table, 4, 'table size');
    near($table[$_], $_ / 4, "table value $_") for 0 .. 3;
};

subtest 'random envelopes differ between processes' => sub {
    local $ENV{PERL_RAND_SEED};
    delete $ENV{PERL_RAND_SEED};
    my $inc = join ' ', map { qq("-I$_") } grep { !ref } @INC;
    my %seen;
    $seen{qx("$^X" $inc -MMath::SegmentedEnvelope=env -e "print join q( ), env()->levels")}++ for 1 .. 3;
    is(scalar keys %seen, 3, 'seeded without an explicit srand') or diag explain \%seen;

    SKIP: {
        skip 'PERL_RAND_SEED needs perl 5.38', 1 if $] < 5.038;
        $ENV{PERL_RAND_SEED} = 5;
        my %fixed;
        $fixed{qx("$^X" $inc -MMath::SegmentedEnvelope=env -e "print join q( ), env()->levels")}++ for 1, 2;
        is(scalar keys %fixed, 1, 'PERL_RAND_SEED is honoured') or diag explain \%fixed;
    }
};

subtest 'level transforms keep the morpher' => sub {
    my %args = (clamp => [0, 1], quantize => [100], smooth => [1]);
    my %morphers = (
        formula  => [morpher_formula => 't^3'],
        builtin  => [morpher_formula => 'cubic_in'],
        callback => [is_morph => 1, morpher => sub { $_[0]**3 }],
    );
    for my $kind (sort keys %morphers) {
        my $e = ramp(1, @{$morphers{$kind}});
        near($e->$_(@{$args{$_}})->at(0.5), 1 / 8, "$_, $kind") for sort keys %args;
        near($e->lerp(ramp(1), 0.5)->at(0.5), 1 / 8, "lerp, $kind");
    }
};

subtest 'resampled results are not morphed twice' => sub {
    my $e = ramp(1, morpher_formula => 't^3');
    for my $case (
        ['add',      $e->add($e, segments => 4),      2 * (0.25**3 + 0.5**3) / 2],
        ['multiply', $e->multiply($e, segments => 4), (0.25**6 + 0.5**6) / 2],
        ['blend',    $e->blend($e, 0.5, segments => 4), (0.25**3 + 0.5**3) / 2],
    ) {
        my ($name, $got, $want) = @$case;
        ok(!$got->is_morph, "$name result has morphing off");
        near($got->at(0.375), $want, "$name is linear between samples");
    }
    ok($e->add($e, is_morph => 1)->is_morph, 'unless asked for');
    ok($e->add(ramp(1), is_hold => 1)->is_hold, 'other options still apply');
};

subtest 'subclass is preserved' => sub {
    my $e = My::Envelope->new([[0, 1, 0], [0.5, 0.5], [1, 1]]);
    my %args = (
        clone => [], quantize => [4], trim => [0, 0.5], lerp => [$e, 0.5], resample => [4],
        clamp => [0, 1], smooth => [1], derivative => [], integrate => [], scale => [2], add => [$e],
    );
    is(ref $e->$_(@{$args{$_}}), 'My::Envelope', $_) for sort keys %args;
    is(ref(My::Envelope->from_samples([0, 1], 1)), 'My::Envelope', 'from_samples as class method');
    is(ref($e->from_samples([0, 1], 1)), 'My::Envelope', 'from_samples as instance method');
    is(ref(Math::SegmentedEnvelope::from_samples([0, 1], 1)), 'Math::SegmentedEnvelope', 'from_samples as function');
};

subtest 'clone keeps border_level' => sub {
    is_deeply(env(border_level => [0.25, 0.75])->clone->border_level, [0.25, 0.75], 'border_level');
};

subtest 'a dying morpher leaves the envelope usable' => sub {
    my $die = 1;
    my $e = ramp(1, is_morph => 1, morpher => sub { die "boom\n" if $die; $_[0] });
    for my $call ([area => ()], [integrate => ()], [max_value => ()], [resample => 4], [trim => 0, 1], [packed_table => "f64", 8]) {
        my ($method, @args) = @$call;
        ok(!eval { $e->$method(@args); 1 }, "$method propagates the exception");
        is($@, "boom\n", "$method error text");
    }
    $die = 0;
    near($e->at(0.5), 0.5, 'still evaluates');
};

done_testing;
