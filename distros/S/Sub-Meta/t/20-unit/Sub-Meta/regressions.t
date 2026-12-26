use Test2::V0;
use Sub::Meta;
use Sub::Meta::Library;
use Sub::Meta::Test qw(test_is_same_interface test_error_message);

subtest 'nested method parameters' => sub {
    my $params = { args => [] };
    is(Sub::Meta->new(is_method => 1, parameters => $params)->nshift, 1);
    is $params, { args => [] };
    is(Sub::Meta->new(is_method => 1, parameters => { nshift => 0 })->nshift, 0);
};

is(Sub::Meta->new(subname => '0', args => [])->display, 'sub 0() => *', 'zero is a name');

for my $key (qw(subname name type)) {
    subtest "empty and missing $key" => sub {
        my ($empty, $missing) = map {
            $key eq 'subname' ? Sub::Meta->new(subname => $_)
                              : Sub::Meta->new(args => [{ $key => $_ }])
        } ('', undef);
        for my $pair ([$empty, $missing], [$missing, $empty]) {
            test_is_same_interface($pair->[0], relax_pass => $key => $pair->[1]);
            test_error_message($pair->[0], relax_pass => $pair->[1], qr/./);
        }
    };
}

subtest 'relaxed slurpy type' => sub {
    my $meta = Sub::Meta->new(slurpy => {});
    test_is_same_interface($meta, relax_pass => 'typed' => { slurpy => 'Int' });
    test_error_message($meta, relax_pass => { slurpy => 'Int' }, qr/invalid slurpy/);
};

subtest 'inline literals' => sub {
    my $value = q{a'b"@x$y} . '\\\\' . '\n';
    my $meta = Sub::Meta->new(
        subname => $value, args => [{ name => $value, type => $value }],
        returns => { scalar => $value, list => [$value] },
    );
    test_is_same_interface($meta, pass => 'literal match' => $meta);
    test_error_message($meta, pass => $meta, '');
};

subtest 'empty prototype' => sub {
    my $code = sub {};
    my $source = Sub::Meta->new(prototype => '', subname => 'f', attribute => []);
    is $source->prototype, '';
    ok $source->has_prototype;
    Sub::Meta->new(sub => $code)->apply_meta($source);
    is prototype($code), '';
    my $nullary = sub () {};
    ok(Sub::Meta->new(sub => $nullary)->has_prototype);
};

subtest 'apply without attributes' => sub {
    my $code = sub {}; # Sub::Meta holds a weak reference
    my $target = Sub::Meta->new(sub => $code);
    ok lives { $target->apply_meta(Sub::Meta->new(subname => 'f')) };
    is $target->subname, 'f';
};

subtest 'remove a replaced sub' => sub {
    my $old = Sub::Util::set_subname('Replacement::f', sub { 1 });
    my $new = Sub::Util::set_subname('Replacement::f', sub { 2 });
    my $meta = Sub::Meta->new(sub => $new);
    Sub::Meta::Library->register($old, Sub::Meta->new(sub => $old));
    Sub::Meta::Library->register($new, $meta);
    Sub::Meta::Library->remove($old);
    is(Sub::Meta::Library->get_by_stash_subname('Replacement', 'f'), $meta);
    Sub::Meta::Library->remove($new);
};

{
    package Local::NoFallback;
    use overload q{""} => sub { 'T' }, q{eq} => sub { "$_[0]" eq "$_[1]" }, fallback => 0;
}

{
    my $type = bless {}, 'Local::NoFallback';
    for my $spec ([ args => [$type] ], [ returns => $type ], [ returns => [$type] ]) {
        my $meta = Sub::Meta->new(@$spec);
        for my $method (qw(is_same_interface_inlined is_relaxed_same_interface_inlined)) {
            my $src = eval { $meta->$method('$_[0]') };
            ok defined $src, "$method of a type without overload fallback: $spec->[0]" or diag $@;
        }
    }
}

done_testing;
