use strict;
use warnings;
use Test::More 0.96;
use Math::SegmentedEnvelope qw(env adsr perc from_samples);

{ package My::Envelope; our @ISA = 'Math::SegmentedEnvelope'; }

sub near {
    my ($got, $want, $name, $eps) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    ok(abs($got - $want) <= ($eps || 1e-9), $name) or diag "got $got, want $want";
}

sub same_until {
    my ($got, $want, $end, $name, $eps) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ($worst, $at) = (0, 0);
    for my $t (map { $_ / 200 * $end } 0 .. 200) {
        my $diff = abs($got->at($t) - $want->at($t));
        ($worst, $at) = ($diff, $t) if $diff > $worst;
    }
    ok($worst <= ($eps || 1e-9), $name) or diag "off by $worst at $at";
}

subtest 'release_at while sustaining' => sub {
    my $e = adsr(0.1, 0.2, 0.5, 0.3, sustain_time => 1);
    my $before = $e->def;
    for my $held (0.5, 1.3, 4) {
        my $r = $e->release_at($held);
        near($r->duration, $held + 0.3, "held for $held: duration");
        same_until($r, $e, $held < 1.3 ? $held : 1.3, "held for $held: unchanged before release");
        near($r->at($held), 0.5, "held for $held: still sustaining");
        near($r->at($held + 0.1), $e->at(1.3 + 0.1), "held for $held: release curve");
        near($r->at($held + 0.3), 0, "held for $held: ends silent");
        is($r->segments, 4, "held for $held: no extra segments");
    }
    is_deeply($e->def, $before, 'original untouched');
};

subtest 'release_at in the middle of a segment' => sub {
    my $e = adsr(0.1, 0.2, 0.5, 0.3, attack_curve => 3, decay_curve => 2, sustain_time => 1);
    for my $held (0.05, 0.1, 0.2) {
        my $r = $e->release_at($held);
        same_until($r, $e, $held, "at $held: exact before release");
        near($r->duration, $held + 0.3, "at $held: duration");
        near($r->at($held + 0.15) / $e->at($held), 0.25, "at $held: release starts from the current level");
    }
    is(adsr(0.1, 0.2, 0.5, 0.3)->release_at(0)->at(0.1), 0, 'released at once');
};

subtest 'release_at where the cut curve has to be approximated' => sub {
    my $down = adsr(0.1, 0.2, 0.5, 0.3, decay_curve => -2);
    my $r = $down->release_at(0.2);
    same_until($r, $down, 0.2, 'negative curve', 1e-3);
    near($r->at(0.35) / $down->at(0.2), 0.25, 'release keeps its own curve', 1e-9);
    cmp_ok($down->release_at(0.2, segments => 4)->segments, '<', $r->segments, 'segments option');

    my $morphed = adsr(0.1, 0.2, 0.5, 0.3, morpher_formula => 'smoothstep');
    $r = $morphed->release_at(0.05);
    same_until($r, $morphed, 0.05, 'morpher', 1e-3);
    ok(!$r->is_morph, 'morpher is baked in');
    my $held = $morphed->release_at(0.4);
    ok($held->is_morph, 'but kept when no curve is cut');
    same_until($held, $morphed, 0.4, 'and exact');
};

subtest 'release_at on other shapes' => sub {
    my $p = perc(0.01, 0.5);
    near($p->release_at(0.2)->at(0.2), 1, 'perc holds its peak');
    near($p->release_at(0.2)->duration, 0.7, 'then decays');
    my $two = env([[0, 1, 0.5, 0], [1, 1, 1], [1, 1, 1]]);
    is_deeply($two->release_at(3, release => 2)->def, [[0, 1, 1, 0.5, 0], [1, 2, 1, 1], [1, 1, 1, 1]], 'multi-segment release');
    ok(My::Envelope->new([[0, 1, 0], [1, 1], [1, 1]], is_hold => 1)->release_at(0.5)->is_hold, 'flags kept');
    is(ref(My::Envelope->new([[0, 1, 0], [1, 1], [1, 1]])->release_at(0.5)), 'My::Envelope', 'class kept');
    ok(!eval { $two->release_at(1, release => $_); 1 }, "release => $_ rejected") for 0, 4;
    ok(!eval { $two->release_at; 1 }, 'time is required');
};

subtest 'simplify' => sub {
    my @wave = map { sin($_ / 50) * exp(-$_ / 400) } 0 .. 1023;
    my $e = from_samples(\@wave, 1);
    for my $tol (0.05, 0.001) {
        my $s = $e->simplify($tol);
        cmp_ok($s->segments, '<', $e->segments / 5, "$tol: fewer segments (" . $s->segments . ')');
        same_until($s, $e, 1, "$tol: stays within tolerance", $tol + 1e-9);
        near($s->duration, 1, "$tol: duration");
        is($s->level(0), $e->level(0), "$tol: first level");
        is($s->level(-1), $e->level(-1), "$tol: last level");
    }
    is(env([[0, 1, 2, 3], [1, 1, 1], [1, 1, 1]])->simplify(0)->segments, 1, 'collinear points');
    is($e->simplify->segments, $e->simplify(0.001)->segments, 'default tolerance');

    my $mixed = env([[0, 1, 2, 5, 5, 0], [1, 1, 1, 0, 1], [1, 1, 3, 1, 1]]);
    is_deeply($mixed->simplify->def, [[0, 2, 5, 5, 0], [2, 1, 0, 1], [1, 3, 1, 1]], 'curves and jumps are kept');
    my $morphed = env([[0, 1, 2], [1, 1], [1, 1]], is_morph => 1);
    is($morphed->simplify->segments, 2, 'morphed segments are kept');
    ok(!eval { $e->simplify(-1); 1 }, 'negative tolerance rejected');

    my @noise = map { $_ % 2 ? 0.9 : -0.9 } 1 .. 40_000;
    my $start = time;
    same_until(from_samples([0, @noise], 1)->simplify(1), from_samples([0, @noise], 1), 1, 'noise within tolerance', 1 + 1e-9);
    cmp_ok(time - $start, '<', 20, 'worst case stays fast');
};

subtest 'to_css' => sub {
    is(env([[0, 0.5, 1], [1, 3], [1, 1]])->to_css, 'linear(0 0%, 0.5 25%, 1 100%)', 'straight segments');
    is(env([[0, 1, 0, 1], [1, 0, 1], [1, 1, 1]])->to_css, 'linear(0 0%, 1 50%, 0 50%, 1 100%)', 'jump');
    my $e = env([[0, 1], [1], [1]], morpher_formula => 'bounce_out');
    my @stops = map { [split] } split /, /, ($e->to_css =~ /^linear\((.*)\)$/)[0];
    my ($worst, $prev) = (0, undef);
    for my $stop (@stops) {
        my ($y, $x) = ($stop->[0], $stop->[1] =~ /^(.*)%$/);
        $x /= 100;
        if ($prev) {
            for my $k (0 .. 4) {
                my $t = $prev->[0] + ($x - $prev->[0]) * $k / 4;
                my $diff = abs($prev->[1] + ($y - $prev->[1]) * $k / 4 - $e->at($t));
                $worst = $diff if $diff > $worst;
            }
        }
        $prev = [$x, $y];
    }
    cmp_ok($worst, '<', 0.02, 'bounce_out follows the curve');
    cmp_ok(length $e->to_css(tolerance => 0.05), '<', length $e->to_css, 'tolerance option');
    is(env([[0, 1], [0], [1]])->to_css, 'linear(0 0%, 1 0%)', 'zero duration');
    my $wraps_to_two = 1_431_655_766;
    ok(!eval { env([[0, 1, 0, 1], [1, 1, 1], [2, 2, 2]])->to_css(samples => $wraps_to_two); 1 }, 'too many samples rejected');
};

subtest 'to_supercollider curvature' => sub {
    my $e = env([[0, 1, 0, 1, 0], [1, 1, 1, 1], [1, 2, -3, -1]]);
    my ($curves) = $e->to_supercollider =~ /\[([^\]]*)\]\);$/;
    my @c = split /, /, $curves;
    is($c[0], 0, 'linear is 0');
    is($c[3], 0, 'also for -1');
    my $sc = sub { my ($u, $c) = @_; (1 - exp($u * $c)) / (1 - exp($c)) };
    near($sc->(0.5, $c[1]), 0.25, 'curve 2 agrees at the middle', 1e-3);
    near($sc->(0.5, $c[2]), 1 - 0.125, 'curve -3 agrees at the middle', 1e-3);
    like(env([[0, 1], [1], [0]])->to_supercollider, qr/\[\\step\]/, 'curve 0 jumps');
};

done_testing;
