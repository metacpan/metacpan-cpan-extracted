use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib", $FindBin::Bin;
use Test::More;
use Spec04Support;
use Praxo::Contract04::Delegation ();

my $f = fixture('contract-0.4.0/delegation.json');
my $traces = 0;
for my $c (@{ $f->{cases} }) {
    my $root = { %{ clone($f->{root}) }, %{ $c->{root} // {} } };
    my $m = Praxo::Contract04::Delegation->new($root);
    my %handles = (root => $m->root);
    for my $step (@{ $c->{steps} }) {
        my $s = clone($step);
        my $op = delete $s->{op};
        delete $s->{expect};
        my $actual;
        if ($op eq 'launch') {
            my $parent = delete $s->{parent};
            my $r = $m->launch($handles{$parent}, $s);
            $actual = $r->{outcome};
            $handles{$s->{id}} = $r->{handle} if $r->{handle};
        } elsif ($op eq 'reserve') {
            $actual = $m->reserve($handles{$s->{id}}, @$s{qw(unit tool reservation)})->{outcome};
        } elsif ($op eq 'dispatch' || $op eq 'release') {
            $actual = $m->$op($s->{reservation});
        } elsif ($op eq 'cancel') {
            $actual = $m->cancel($handles{$s->{id}});
        } elsif ($op eq 'call') {
            $actual = $m->call($handles{$s->{id}}, @$s{qw(unit tool)});
        } else { die "unknown trace operation $op" }
        is($actual, $step->{expect}, "$c->{id} $op");
    }
    is_deeply($m->snapshot, $c->{expect}, "$c->{id} ledger and effects");
    $traces++;
}
is($traces, 17, '17 native manager traces');
for my $value (undef, -1, 1.5, 1.0, JSON::PP::true, 2147483648, '2') {
    my $root = clone($f->{root});
    $root->{limits}{childRuns} = $value;
    my $m = eval { Praxo::Contract04::Delegation->new($root) };
    ok(!$m, 'invalid budget rejected');
}
for my $mutation (sub { delete $_[0]{limits} }, sub { delete $_[0]{limits}{toolCalls} },
    sub { $_[0]{limits}{other} = 1 }, sub { $_[0]{maxDepth} = JSON::PP::true }) {
    my $root = clone($f->{root});
    $mutation->($root);
    ok(!eval { Praxo::Contract04::Delegation->new($root) }, 'invalid trusted root rejected');
}
my $m = Praxo::Contract04::Delegation->new($f->{root});
is($m->reserve($m->root, 'modelCalls', undef, 'once')->{outcome}, 'reserved', 'reserve once');
is($m->release('once'), 'released', 'release once');
is($m->reserve($m->root, 'modelCalls', undef, 'once')->{outcome}, 'reservation-denied', 'reservation IDs never reused');
is($m->launch('root', {tools => []})->{outcome}, 'parent-denied', 'JSON parent string not trusted');
my $external = Praxo::Contract04::Delegation->new($f->{root})->root;
is($m->launch($external, {tools => []})->{outcome}, 'parent-denied', 'foreign manager handle denied');
{
    my $guarded = Praxo::Contract04::Delegation->new($f->{root}, [sub {
        Praxo::Models::decision(allowed => $_[0]{kind} ne 'tool.invoke'
            || ($_[0]{arguments}{value} // '') eq 'original');
    }]);
    is($guarded->call($guarded->root, 'toolCalls', 'read', {value => 'blocked'}),
        'policy-denied', 'direct native manager call enforces host policy');
    my $args = {value => 'original'};
    is($guarded->reserve($guarded->root, 'toolCalls', 'read', 'immutable', $args)->{outcome},
        'reserved', 'authorized reservation');
    $args->{value} = 'blocked';
    is($guarded->dispatch('immutable'), 'dispatched', 'reservation arguments privately snapshotted');
}
done_testing;
