use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

# The three stages are exported by default, can be named one by one,
# and an empty list imports none (Ekorn-Pipeline's 2026-0064, D12).

package Default {
    use Ekorn::Pipeline::Workers;
}

package Named {
    use Ekorn::Pipeline::Workers qw(once_per);
}

package Neither {
    use Ekorn::Pipeline::Workers ();
}

package main;

for my $name (qw(in_workers in_workers_as_ready once_per)) {
    ok(Default->can($name),  "$name, by default");
    ok(!Neither->can($name), "$name, not with an empty list");
    is(
        Default->can($name), \&{ "Ekorn::Pipeline::Workers::$name" },
        "$name, the stage's own sub",
    );
}
ok(Named->can('once_per'),             'a stage named on its own');
ok(!Named->can('in_workers'),          'and not the others');
ok(!Named->can('in_workers_as_ready'), 'nor the third');

done_testing;
