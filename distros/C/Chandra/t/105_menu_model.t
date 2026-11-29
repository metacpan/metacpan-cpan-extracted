#!/usr/bin/env perl
# The menu model (include/chandra/chandra_menu.h) that Chandra::Menu,
# Chandra::Tray and Chandra::ContextMenu share: items normalised into one form,
# ids from their owner, the C tree the native menus are built from, finding an
# item, and JSON.
use strict;
use warnings;
use utf8;
use Test::More;
use Cpanel::JSON::XS ();

use Chandra;

binmode Test::More->builder->$_, ':encoding(UTF-8)' for qw(output failure_output todo_output);

my $mac = $^O eq 'darwin';
sub normalize { Chandra::_xs_test_menu_normalize(@_) }
sub assign    { Chandra::_xs_test_menu_assign_ids(@_) }
sub build     { Chandra::_xs_test_menu_build(@_) }
sub find      { Chandra::_xs_test_menu_find(@_) }
sub to_json   { Chandra::_xs_test_menu_json(@_) }

# warnings a block gives
sub warnings_of (&) {
    my @w;
    local $SIG{__WARN__} = sub { push @w, $_[0] };
    $_[0]->();
    return \@w;
}

my $code = sub { 'handled' };

# ============================================================ normalising
{
    my $n = normalize([ { label => 'Open', handler => $code, accel => 'mod+o', name => 'open', icon => 'x' } ]);
    is_deeply($n, [ { type => 'normal', label => 'Open', handler => $code, accel => ($mac ? 'meta+o' : 'ctrl+o'),
                      disabled => 0, checked => 0, name => 'open', icon => 'x' } ],
        'a plain item: its label, handler and canonical accelerator, not disabled, not checked, and what else it had');
}

{
    my $src = [ { label => 'Cut', action => $code, accelerator => 'Ctrl+X', disabled => 1, checkable => 1, checked => 1 } ];
    my $before = Cpanel::JSON::XS->new->canonical->allow_unknown->encode($src);
    my $n = normalize($src);
    is_deeply($n, [ { type => 'checkbox', label => 'Cut', handler => $code, accel => 'ctrl+x', disabled => 1, checked => 1 } ],
        'the aliases fold in: action, accelerator, checkable; disabled is kept');
    is(Cpanel::JSON::XS->new->canonical->allow_unknown->encode($src), $before, 'the caller\'s item is left as it was');
}

is_deeply(normalize([ { separator => 1, label => 'gone', handler => $code } ]), [ { type => 'separator', separator => 1 } ],
    'a separator is its type and the separator flag alone');
is_deeply(normalize([ { type => 'separator' } ]), [ { type => 'separator', separator => 1 } ], 'so is type => separator');
is(normalize([ { label => 'x', separator => 0 } ])->[0]{type}, 'normal', 'separator => 0 is no separator');
is(normalize([ { label => 'x', checkable => 0 } ])->[0]{type}, 'normal', 'checkable => 0 is no checkbox');
is(normalize([ { label => 'x', type => 'radio' } ])->[0]{type}, 'radio', 'an explicit type');
is(normalize([ { label => 'x', type => 'checkbox', submenu => [ { label => 'y' } ] } ])->[0]{submenu}, undef,
    'an explicit type other than submenu keeps no submenu');
is_deeply(normalize([ { label => 'x', type => 'submenu' } ])->[0]{submenu}, [], 'type => submenu with none has an empty one');
is_deeply(normalize([ { label => 'More', items => [ { label => 'a' } ] } ])->[0]{submenu},
    [ { type => 'normal', label => 'a', disabled => 0, checked => 0 } ], 'items is the submenu');
is(normalize([ { label => 'More', submenu => [ { separator => 1 } ] } ])->[0]{type}, 'submenu', 'a submenu makes the type');
is(normalize([ { label => 'x', enabled => 0, disabled => 0 } ])->[0]{disabled}, 1, 'enabled wins over disabled');
is(normalize([ { label => 'x', enabled => 1 } ])->[0]{disabled}, 0, 'enabled => 1');
ok(!exists normalize([ { label => 'x', enabled => 1 } ])->[0]{enabled}, 'and is folded into disabled');
is(normalize([ { label => 'x', disabled => 0 } ])->[0]{disabled}, 0, 'disabled => 0');
is(normalize([ { label => 'x' } ])->[0]{disabled}, 0, 'and not disabled by default');
is(normalize([ { label => 'x', checked => undef } ])->[0]{checked}, 0, 'checked => undef');
is(normalize([ { label => 'x', checked => 0 } ])->[0]{checked}, 0, 'checked => 0');
is(normalize([ {} ])->[0]{label}, '', 'no label is an empty one');
is(normalize([ { label => undef } ])->[0]{label}, '', 'and so is an undefined one');

# roles
{
    my $n = normalize([ { role => 'copy' }, { role => 'copy', label => 'Copy It', accel => 'ctrl+shift+c' },
                        { role => 'copy', accel => '' }, { role => 'copy', accel => undef }, { role => 'about' } ]);
    is($n->[0]{label}, 'Copy', 'a role gives its label');
    is($n->[0]{accel}, $mac ? 'meta+c' : 'ctrl+c', 'and its accelerator');
    is($n->[0]{role}, 'copy', 'and keeps its name');
    is($n->[1]{label}, 'Copy It', 'a label of the item\'s own wins');
    is($n->[1]{accel}, 'ctrl+shift+c', 'and an accelerator');
    ok(!exists $n->[2]{accel}, 'accel => "" takes the role\'s away');
    ok(!exists $n->[3]{accel}, 'and so does accel => undef');
    ok(!exists $n->[4]{accel}, 'a role without an accelerator gives none');
}
ok(!exists normalize([ { role => 'copy', accelerator => undef } ])->[0]{accel}, 'accelerator => undef takes the role\'s away too');
{
    my @sparse;
    $sparse[2] = { label => 'after a gap' };
    my $n;
    my $w = warnings_of { $n = normalize(\@sparse) };
    is(scalar @$n, 1, 'the gaps of a sparse list are skipped');
    is(scalar @$w, 2, 'each as an item that is not a hash');
}
is(normalize([ { role => 'togglefullscreen' } ])->[0]{accel}, $mac ? 'ctrl+meta+f' : 'f11',
    'a role\'s accelerator is the platform\'s');

# what is ignored, and said so
{
    my $n;
    my $w = warnings_of {
        $n = normalize([
            'not a hash',
            { label => 'T', type => 'bogus' },
            { label => 'R', role => 'bogus' },
            { label => 'H', handler => 'not code' },
            { label => 'A', action => [] },
            { label => 'K', accel => 'ctrl+k ctrl+c' },
            { label => 'P', accelerator => 'ctrl++' },
            { label => 'I', id => 'abc' },
            { label => 'Z', id => 0 },
            { label => 'S', submenu => 'not an array' },
            { type => 'bogus' },
        ]);
    };
    is(scalar @$n, 10, 'an item that is not a hash is skipped');
    my @want = (
        qr/^Chandra::Menu: a menu item is a hash reference; this one is skipped/,
        qr/an unknown type is ignored \(item "T"\)/,
        qr/an unknown role is ignored \(item "R"\)/,
        qr/a handler that is not a code reference is ignored \(item "H"\)/,
        qr/a handler that is not a code reference is ignored \(item "A"\)/,
        qr/the accelerator "ctrl\+k ctrl\+c" is ignored: a menu takes one key combination/,
        qr/the accelerator "ctrl\+\+" is ignored: the '\+' key is written "plus"/,
        qr/an id that is not a positive number is ignored \(item "I"\)/,
        qr/an id that is not a positive number is ignored \(item "Z"\)/,
        qr/a submenu that is not an array reference is empty \(item "S"\)/,
        qr/^Chandra::Menu: an unknown type is ignored at /,
    );
    is(scalar @$w, scalar @want, 'one warning for each') or diag(join '', @$w);
    like($w->[$_], $want[$_], "warning $_") for 0 .. $#want;
    is($n->[0]{type}, 'normal', 'an unknown type falls back to what the item has');
    ok(!exists $n->[1]{role}, 'an unknown role is dropped');
    ok(!exists $n->[2]{handler} && !exists $n->[3]{handler}, 'and a handler that is not code');
    ok(!exists $n->[4]{accel} && !exists $n->[5]{accel}, 'and an accelerator that is not one');
    ok(!exists $n->[6]{id} && !exists $n->[7]{id}, 'and an id that is not a positive number');
    is_deeply($n->[8]{submenu}, [], 'and a submenu that is not a list');
}
{
    my $n;
    my $w = warnings_of { $n = normalize('not an array') };
    is_deeply($n, [], 'items that are not a list give none');
    like($w->[0], qr/^Chandra::Menu: menu items are an array reference/, 'and say so');
    $w = warnings_of { $n = normalize({ label => 'a hash, not a list' }) };
    is_deeply($n, [], 'nor does a hash reference');
    $w = warnings_of { $n = normalize([ [ 'a list, not an item' ] ]) };
    is_deeply($n, [], 'an item that is a list is skipped');
    $w = warnings_of { $n = normalize([ { label => 'S', submenu => { not => 'a list' } } ]) };
    is_deeply($n->[0]{submenu}, [], 'a submenu that is a hash is empty');
    like($w->[0], qr/a submenu that is not an array reference is empty/, 'and said so');
}

# ============================================================ ids
{
    my $items = normalize([
        { label => 'New', handler => $code },
        { separator => 1 },
        { label => 'Recent', submenu => [ { label => 'a', handler => $code }, { label => 'b' } ] },
        { label => 'Quit' },
    ]);
    my %owner;
    assign(\%owner, $items);
    is_deeply([ map { $_->{id} } @$items ], [ 1, undef, 2, 5 ], 'ids in order, depth first, none for a separator');
    is_deeply([ map { $_->{id} } @{ $items->[2]{submenu} } ], [ 3, 4 ], 'the submenu\'s items among them');
    is($owner{_next_id}, 6, 'the owner\'s next id');
    is_deeply([ sort keys %{ $owner{_handlers} } ], [ 1, 3 ], 'the handlers filed under their ids');
    is($owner{_handlers}{3}, $code, 'as they are');

    assign(\%owner, $items);
    is_deeply([ map { $_->{id} } @$items ], [ 1, undef, 2, 5 ], 'assigning again changes nothing');
    is($owner{_next_id}, 6, 'and takes no new ids');

    push @$items, @{ normalize([ { label => 'Later' } ]) };
    assign(\%owner, $items);
    is($items->[-1]{id}, 6, 'a new item gets the next id');
}
{
    my $items = normalize([ { label => 'a' }, { label => 'b', id => 40 }, { label => 'c', submenu => [ { label => 'd', id => 70 } ] } ]);
    my %owner = (_next_id => 3);
    assign(\%owner, $items);
    is($items->[0]{id}, 71, 'new ids start above every id in use');
    is($items->[1]{id}, 40, 'an id the item has is kept');
    is($owner{_next_id}, 73, 'and the next id follows');
}
{
    my $items = normalize([ { label => 'a', id => 5 }, { label => 'b', id => 5 } ]);
    my %owner;
    my $w = warnings_of { assign(\%owner, $items) };
    is($items->[0]{id}, 5, 'the first of two items with one id keeps it');
    is($items->[1]{id}, 6, 'the second gets a new one');
    like($w->[0], qr/an id used twice is replaced \(item "b"\)/, 'and it is said');
}
{
    my %owner = (_next_id => 0, _handlers => 'not a hash');
    my $items = [ 'junk', undef, { label => 'raw, no type', handler => $code }, @{ normalize([ { label => 'x' } ]) } ];
    assign(\%owner, $items);
    is($items->[2]{id}, 1, 'a next id that is not positive starts again at 1; what is not an item is skipped');
    is(ref $owner{_handlers}, 'HASH', '_handlers that is not a hash is replaced');
    is($owner{_handlers}{1}, $code, 'and gets the handlers');
    my %fresh = (_next_id => undef);
    assign(\%fresh, normalize([ { label => 'y' } ]));
    is($fresh{_next_id}, 2, 'an undefined next id starts at 1');
}

# ============================================================ the C tree
{
    my $label = qq{Say "hi" \\ it's <b>&amp;</b> caf\x{e9} \x{1F600} \x{2318}};
    my $items = normalize([
        { label => $label, accel => 'mod+shift+s', role => 'copy' },
        { separator => 1 },
        { label => 'Off', disabled => 1, checkable => 1, checked => 1 },
        { label => 'Theme', submenu => [
            { label => 'Light', type => 'radio', group => 'theme' },
            { label => 'Dark',  type => 'radio', group => 'theme', checked => 1 },
            { separator => 1 },
            { label => 'Size S', type => 'radio' },
            { label => 'Size L', type => 'radio' },
            { label => 'Deeper', submenu => [ { label => 'System', type => 'radio', group => 'theme' },
                                              { label => 'Alone', type => 'radio' } ] },
        ] },
        { label => 'Top radio', type => 'radio' },
        { label => 'Empty', submenu => [] },
    ]);
    assign({}, $items);
    my $c = build($items);
    is(scalar @$c, 6, 'six items at the top');
    is($c->[0]{label}, $label, 'a label with quotes, a backslash, markup and non-ASCII arrives whole');
    is($c->[0]{kind}, 'normal', 'its kind');
    is($c->[0]{id}, 1, 'its id');
    is($c->[0]{role}, 'copy', 'its role');
    is($c->[0]{accel_key}, 's', 'its accelerator\'s key');
    is($c->[0]{accel_mods}, ($mac ? 8 : 1) | 2, 'and modifiers');
    is_deeply($c->[1], { kind => 'separator', separator => 1 }, 'a separator');
    is($c->[2]{kind}, 'checkbox', 'a checkbox');
    is($c->[2]{disabled}, 1, 'disabled');
    is($c->[2]{checked}, 1, 'and checked');
    is($c->[2]{accel_key}, undef, 'without an accelerator');
    is($c->[2]{role}, undef, 'or a role');
    is($c->[0]{disabled} + $c->[0]{checked}, 0, 'an item neither disabled nor checked');
    my $theme = $c->[3]{submenu};
    is($c->[3]{kind}, 'submenu', 'a submenu');
    is(scalar @$theme, 6, 'with its items');
    my ($light, $dark, undef, $s, $l, $deeper) = @$theme;
    ok($light->{radio_group} && $light->{radio_group} == $dark->{radio_group}, 'a named group is one group');
    is($deeper->{submenu}[0]{radio_group}, $light->{radio_group}, 'across submenus');
    ok($s->{radio_group} && $s->{radio_group} == $l->{radio_group}, 'radio items without a group share their submenu\'s');
    isnt($s->{radio_group}, $light->{radio_group}, 'apart from the named group');
    isnt($deeper->{submenu}[1]{radio_group}, $s->{radio_group}, 'and from another submenu\'s');
    isnt($c->[4]{radio_group}, $s->{radio_group}, 'and the top level\'s');
    is($c->[2]{radio_group}, 0, 'an item that is not a radio has no group');
    is_deeply($c->[5]{submenu}, [], 'an empty submenu');
}
{
    my $many = normalize([ map { { label => "Item $_" } } 1 .. 500 ]);
    assign({}, $many);
    my $c = build($many);
    is(scalar @$c, 500, 'five hundred items, no limit');
    is($c->[499]{label}, 'Item 500', 'the last one whole');
    is(scalar @{ build([]) }, 0, 'and none');
    my $raw = build([ 'junk', { label => 'raw' }, { type => 'radio', label => 'r' } ]);
    is(scalar @$raw, 2, 'what is not an item is left out');
    is($raw->[0]{kind}, 'normal', 'an item without a type is a normal one');
    is($raw->[0]{id}, 0, 'and one without an id has 0');
    is_deeply(build([ { type => 'normal', label => 'x', accel => 'not valid' } ])->[0]{accel_key}, undef,
        'an accelerator that does not parse is left out');
    is(build([ { type => 'bogus', label => 'x' } ])->[0]{kind}, 'normal', 'a type that is not one is a normal item');
    is(build([ { type => 'normal' } ])->[0]{label}, '', 'an item without a label has an empty one');
    ok(!exists build([ { type => 'submenu', label => 'no list' } ])->[0]{submenu}, 'a submenu item without its list has no submenu');
    my @sparse;
    $sparse[1] = { type => 'normal', label => 'x' };
    is(scalar @{ build(\@sparse) }, 1, 'the gaps of a sparse list are left out');
}

# ============================================================ finding
{
    my $items = normalize([
        { label => 'File', submenu => [ { label => 'Save', name => 'save' }, { label => 'Save As' } ] },
        { separator => 1 },
        { label => 'Edit', submenu => [ { label => 'Save' } ] },
        { label => 'Plain' },
        { label => 'Slash/In/Label' },
    ]);
    assign({}, $items);
    is(find($items, 2), $items->[0]{submenu}[0], 'by id, in a submenu');
    is(find($items, '2')->{label}, 'Save', 'by an id given as a string');
    is(find($items, 99), undef, 'an id nothing has');
    is(find($items, 'save'), $items->[0]{submenu}[0], 'by name');
    is(find($items, 'Save As'), $items->[0]{submenu}[1], 'by a label anywhere');
    is(find($items, 'Save'), $items->[0]{submenu}[0], 'the first of two with that label');
    is(find($items, 'Edit/Save'), $items->[2]{submenu}[0], 'by a path of labels');
    is(find($items, 'Plain/Save'), undef, 'a path through an item without a submenu');
    is(find($items, 'File/Nope'), undef, 'a path to nothing');
    is(find($items, 'Nope/Save'), undef, 'a path from nothing');
    is(find($items, 'Nothing'), undef, 'a label nothing has');
    is(find($items, ''), undef, 'an empty key');
    is(find($items, 'Slash/In/Label'), undef, 'a label with slashes is a path');
    is(find([ 'junk', { type => 'normal' } ], 'x'), undef, 'what is not an item, or has no label, is passed over');
    is(find([ 'junk', { type => 'normal' }, { label => 'A', submenu => [ { label => 'B' } ] } ], 'A/B')->{label}, 'B',
        'a path passes over them too');
    is(find($items, '-1'), undef, 'a key with a sign is not an id');
}

# ============================================================ JSON
{
    my $items = normalize([
        { label => "caf\x{e9}", handler => $code, icon => bless({}, 'Some::Object'), extra => sub { 1 } },
        { separator => 1 },
        { label => 'Sub', submenu => [ { label => 'in', handler => $code } ] },
    ]);
    assign({}, $items);
    my $json = to_json($items);
    my $back = Cpanel::JSON::XS->new->utf8->decode($json);
    is($back->[0]{label}, "caf\x{e9}", 'UTF-8 JSON');
    is($back->[0]{has_handler}, 1, 'a handler is has_handler');
    ok(!exists $back->[0]{handler}, 'not the code');
    ok(exists $back->[0]{icon} && exists $back->[0]{extra}, 'an object and code among the rest do not stop it');
    is($back->[2]{submenu}[0]{has_handler}, 1, 'in submenus too');
    like($json, qr/^\[\{"checked":0,"disabled":0,"extra":null,/, 'with its keys in order');
    is(to_json([ 'junk' ]), '[]', 'what is not an item is left out');
    is(to_json([ { label => 'x', submenu => 'not a list' } ]), '[{"label":"x","submenu":"not a list"}]',
        'a submenu that is not a list is copied as it is');
}

# ============================================================ roles
{
    my $roles = Chandra::_xs_test_menu_roles();
    my %by = map { $_->{name} => $_ } @$roles;
    is(scalar(keys %by), scalar @$roles, 'every role has its own name');
    for my $r (@$roles) {
        ok(length $r->{label}, "role $r->{name} has a label");
        for my $which (qw(accel_mac accel_other)) {
            next if $r->{$which} eq '';
            ok(Chandra::_xs_test_accel($r->{$which}, $which eq 'accel_mac')->{ok}, "role $r->{name}: $which $r->{$which} is an accelerator");
        }
        is($r->{accel}, $mac ? $r->{accel_mac} : $r->{accel_other}, "role $r->{name}: the platform's accelerator");
    }

    # the default macOS menu bar (t/100_default_menu.t) agrees with the roles
    my %by_selector = map { defined $_->{selector} ? ($_->{selector} => $_) : () } @$roles;
    for my $menu (@{ Chandra::_xs_test_default_menu() }) {
        for my $item (grep { !$_->{separator} } @{ $menu->{items} }) {
            my $role = $by_selector{ $item->{action} };
            ok($role, "the default menu's $item->{action} is a role") or next;
            my $key = $item->{key};
            my @mods = @{ $item->{mods} };
            # an upper-case key equivalent implies Shift
            push @mods, 'shift' if $key ne lc $key;
            my $want = $key eq '' ? '' : Chandra::_xs_test_accel(join('+', (map { $_ eq 'command' ? 'meta' : $_ eq 'option' ? 'alt' : $_ } @mods), lc $key), 1)->{canonical};
            my $got  = $role->{accel_mac} eq '' ? '' : Chandra::_xs_test_accel($role->{accel_mac}, 1)->{canonical};
            is($got, $want, "and has its key equivalent ($item->{action})");
        }
    }
}

done_testing;
