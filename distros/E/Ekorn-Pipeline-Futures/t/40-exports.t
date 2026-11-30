use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

# Both stages are exported by default, can be named one by one, and an
# empty list imports neither (Ekorn-Pipeline's 2026-0064, D12).

package Default {
    use Ekorn::Pipeline::Futures;
}

package Named {
    use Ekorn::Pipeline::Futures qw(in_futures_as_ready);
}

package Neither {
    use Ekorn::Pipeline::Futures ();
}

package main;

for my $name (qw(in_futures in_futures_as_ready)) {
    ok(Default->can($name),  "$name, by default");
    ok(!Neither->can($name), "$name, not with an empty list");
    is(
        Default->can($name), \&{ "Ekorn::Pipeline::Futures::$name" },
        "$name, the stage's own sub",
    );
}
ok(Named->can('in_futures_as_ready'), 'a stage named on its own');
ok(!Named->can('in_futures'),         'and not the other');

done_testing;
