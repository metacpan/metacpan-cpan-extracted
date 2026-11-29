#!/usr/bin/env perl
# Chandra::ContextMenu on the shared menu model (0.32), without a window: its
# items are menu items, a click goes through the shared dispatch, and what the
# page is given is JSON. t/110_contextmenu_live.t draws it in a page.
use strict;
use warnings;
use utf8;
use Test::More;
use Cpanel::JSON::XS ();

use Chandra::App;
use Chandra::ContextMenu;

binmode Test::More->builder->$_, ':encoding(UTF-8)' for qw(output failure_output todo_output);

package MockCM;
our @evals;
sub new { bless {}, shift }
sub eval { push @evals, $_[1]; 1 }
sub bind { 1 }

package main;

my $json = Cpanel::JSON::XS->new->utf8;

# the items a page was last shown, decoded
sub shown {
    my ($js) = @_;
    $js =~ /^window\.__chandraCtxShow\(([-\d.]+),([-\d.]+),(.*)\);$/s or return;
    return { x => $1, y => $2, items => Cpanel::JSON::XS->new->decode($3) };
}

# --- items are menu items; _actions is _handlers ---
{
    my $cm = Chandra::ContextMenu->new(items => [
        { label => 'Cut', action => sub { 'cut' }, shortcut => 'Ctrl+X' },
        { separator => 1 },
        { label => 'Wrap', checkable => 1 },
    ]);
    my $items = $cm->items;
    is($items->[0]{type}, 'normal', 'an item has a type');
    is(ref $items->[0]{handler}, 'CODE', 'its action is its handler');
    is($items->[0]{shortcut}, 'Ctrl+X', 'a shortcut hint is kept');
    is($items->[0]{id}, 1, 'and it has an id');
    ok($items->[1]{separator}, 'a separator');
    is($items->[2]{type}, 'checkbox', 'checkable => 1 is a checkbox');
    is($cm->{_actions}, $cm->{_handlers}, '_actions and _handlers are one hash');
    is($cm->{_handlers}{1}->(), 'cut', 'with the handlers by id');
}

# --- what the page is given is JSON, escaped whatever the items hold ---
{
    my @labels = (q{Don't save}, q{Say "hi"}, q{back\slash}, q{</script><b>x</b>}, "line\x{2028}sep", "caf\x{e9} \x{1F600}");
    my $cm = Chandra::ContextMenu->new(items => [ map { { label => $_ } } @labels ]);
    $cm->attach(q{a[title='x']});
    $cm->attach(q{li[data-k="v"]});
    my $js = $cm->js_code;
    ok($js !~ /[^\x00-\x7f]/, 'the script is ASCII: anything beyond it is escaped');
    my ($items) = $js =~ /^var items=(.*);$/m;
    is_deeply([ map { $_->{label} } @{ Cpanel::JSON::XS->new->decode($items) } ], \@labels,
        'quotes, a backslash, markup, a line separator and emoji come back as they were (0.31 broke the script on a quote)');
    my ($sels) = $js =~ /^(?:.*)var sels=(.*);$/m;
    is_deeply([ sort @{ Cpanel::JSON::XS->new->decode($sels) } ], [ q{a[title='x']}, q{li[data-k="v"]} ],
        'and so do selectors with quotes');
}

# --- $app->context_menu registers each action once ---
{
    my $app = Chandra::App->new(title => 'cm');
    $app->context_menu('#ed', [ { label => 'A', action => sub { } }, { label => 'B', action => sub { } } ]);
    my $cm = $app->context_menu_instance;
    is(scalar(keys %{ $cm->{_handlers} }), 2, 'two actions, two handlers (0.31 registered them twice)');
    $app->context_menu('#ed', [ { label => 'C', action => sub { } } ]);
    is(scalar(keys %{ $cm->{_handlers} }), 1, 'items given again replace them, handlers too');
    is($cm->items->[0]{label}, 'C', 'with the new items');
}

# --- a dynamic menu: its items live with the popup, which the next right-click replaces ---
{
    @MockCM::evals = ();
    my @ran;
    my $n = 0;
    my $cm = Chandra::ContextMenu->new(app => MockCM->new, items => [ { label => 'Static', action => sub { push @ran, 'static' } } ]);
    $cm->attach('.row', sub {
        my $k = ++$n;
        return [ map { my $i = $_; { label => "Row $k/$i", action => sub { push @ran, "row $k/$i" } } } 1 .. 3 ];
    });
    $cm->_dispatch('{"type":"contextmenu","x":1,"y":2,"target":{"sel":".row"}}');
    my $first = shown($MockCM::evals[-1]);
    is(scalar @{ $first->{items} }, 3, 'the dynamic items are shown');
    my @ids = map { $_->{id} } @{ $first->{items} };
    ok(!(grep { $_ == 1 } @ids), 'with ids of their own, none a static item\'s');
    $cm->_dispatch(qq({"type":"action","id":$ids[1]}));
    is_deeply(\@ran, ['row 1/2'], 'a click on one runs its action');
    $cm->_dispatch('{"type":"action","id":1}');
    is_deeply(\@ran, [ 'row 1/2', 'static' ], 'and a static item still runs');

    $cm->_dispatch('{"type":"contextmenu","target":{"sel":".row"}}') for 1 .. 1000;
    is(scalar(keys %{ $cm->{_popup}{_handlers} }), 3, 'after a thousand right-clicks the popup holds three handlers');
    is(scalar(keys %{ $cm->{_handlers} }), 1, 'and the menu its one (0.31 kept every one it ever showed)');
    @ran = ();
    $cm->_dispatch(qq({"type":"action","id":$ids[1]}));
    is(scalar @ran, 0, 'an item of an earlier popup runs nothing');
}

# --- checkbox and radio items, in submenus too ---
{
    my @got;
    my $cm = Chandra::ContextMenu->new(items => [
        { label => 'View', submenu => [
            { label => 'Grid', checkable => 1, action => sub { push @got, [ 'grid', @_ ] } },
            { label => 'Small', type => 'radio', group => 'size', checked => 1 },
            { label => 'Large', type => 'radio', group => 'size', action => sub { push @got, [ 'large', @_ ] } },
        ] },
    ]);
    my ($grid, $small, $large) = @{ $cm->items->[0]{submenu} };
    $cm->_dispatch(qq({"type":"action","id":$grid->{id}}));
    is($grid->{checked}, 1, 'a checkbox in a submenu is checked (0.31 wrote the state to the top level only)');
    is_deeply($got[0], [ 'grid', 1 ], 'and its action gets the state');
    $cm->_dispatch(qq({"type":"action","id":$grid->{id},"chk":true}));
    is($grid->{checked}, 1, 'a state the page sends is taken, not toggled');
    $cm->_dispatch(qq({"type":"action","id":$large->{id}}));
    is($large->{checked} . $small->{checked}, '10', 'a radio item takes the check from its group');
    is_deeply($got[-1], [ 'large', 1 ], 'and its action gets its state');
}

# --- set_item and remove_item, by label, name, id or path; the page sees the change ---
{
    @MockCM::evals = ();
    my $cm = Chandra::ContextMenu->new(app => MockCM->new, items => [
        { label => 'Open', action => sub { } },
        { label => '2024', action => sub { } },
        { label => 'More', submenu => [ { label => 'Deep', name => 'deep', action => sub { } }, { label => 'Other' } ] },
    ]);
    $cm->inject;
    $cm->set_item('More/Deep', label => 'Deeper');
    $cm->set_item('2024', disabled => 1);
    $cm->_dispatch('{"type":"contextmenu","x":3,"y":4}');
    my $page = shown($MockCM::evals[-1]);
    is($page->{items}[2]{submenu}[0]{label}, 'Deeper', 'a change after the menu was injected reaches the page (0.31 kept the items it injected)');
    is($page->{items}[1]{disabled}, 1, 'a label that is a number is a label, when no id is that number');
    my $deep_id = $cm->items->[2]{submenu}[0]{id};
    ok($cm->{_handlers}{$deep_id}, 'the item in the submenu has its handler');
    $cm->remove_item('deep');
    is(scalar @{ $cm->items->[2]{submenu} }, 1, 'remove_item takes an item out of a submenu, by name');
    ok(!exists $cm->{_handlers}{$deep_id}, 'with its handler');
    $cm->remove_item('More');
    is(scalar @{ $cm->items }, 2, 'and a submenu with its items');
    push @{ $cm->{_items} }, undef;
    $#{ $cm->{_items} } = 4;
    $cm->{_items}[4] = Chandra::ContextMenu->new(items => [ { label => 'Tail' } ])->items->[0];
    $cm->remove_item('Open');
    is_deeply([ map { ref $_ ? $_->{label} : undef } @{ $cm->items } ], [ '2024', undef, undef, 'Tail' ],
        'holes in the list are kept as they were, as undef');
    delete $cm->{_handlers};
    $cm->remove_item('Tail');
    is(scalar @{ $cm->items }, 3, 'and an item goes even when the handlers were taken away');
}

# --- show_at shows the menu's items there ---
{
    @MockCM::evals = ();
    my $cm = Chandra::ContextMenu->new(app => MockCM->new, items => [ { label => 'Here' } ]);
    $cm->show_at(12.5, 30);
    my $page = shown($MockCM::evals[-1]);
    is_deeply([ $page->{x}, $page->{y}, $page->{items}[0]{label} ], [ 12.5, 30, 'Here' ], 'show_at shows the items where asked (0.31 only stored the place)');
}

# --- an accelerator is shown as this platform writes it ---
{
    my $cm = Chandra::ContextMenu->new(items => [ { label => 'Save', accel => 'mod+s' }, { label => 'Both', accel => 'mod+b', shortcut => 'B!' } ]);
    my ($items) = $cm->js_code =~ /^var items=(.*);$/m;
    my $got = Cpanel::JSON::XS->new->decode($items);
    is($got->[0]{accel_display}, $^O eq 'darwin' ? "\x{2318}S" : 'Ctrl+S', 'the page is given the accelerator as a hint');
    is($got->[1]{shortcut}, 'B!', 'and a shortcut given with it stays, the hint the page shows first');
}

# --- a menu whose parts were taken away or broken ---
{
    @MockCM::evals = ();
    my $cm = Chandra::ContextMenu->new(app => MockCM->new, items => [
        { label => 'Group', submenu => [ 'junk', { separator => 1 }, { label => 'In', action => sub { } } ] },
        { label => 'Bad', accel => 'mod+s' },
    ]);
    $cm->{_items}[1]{accel} = 'not an accelerator';
    my ($items) = $cm->js_code =~ /^var items=(.*);$/m;
    ok(!exists Cpanel::JSON::XS->new->decode($items)->[1]{accel_display}, 'an accelerator that does not parse has no hint');
    push @{ $cm->items->[0]{submenu} }, 'junk pushed in';
    $cm->remove_item('Group');
    is(scalar @{ $cm->items }, 1, 'a submenu with junk and a separator in it is removed');

    $cm->attach_global('not code');
    ok(!exists $cm->{_global_dynamic}, 'attach_global with something that is not code is static');
    $cm->{_handlers} = 'broken';
    $cm->{_actions} = 'broken';
    my $app = Chandra::App->new(title => 'broken');
    $app->{_contextmenu} = $cm;
    $app->context_menu('.x', [ { label => 'New', action => sub { } } ]);
    is(ref $cm->{_handlers}, 'HASH', 'items given to a menu whose handlers were broken get a new hash');

    my $sparse = Chandra::ContextMenu->new(items => [ { label => 'S', action => sub { } } ]);
    $sparse->{_popup} = { _items => 'broken' };
    $sparse->{_items} = 'broken';
    $sparse->_dispatch('{"type":"action","id":1}');
    pass('a click when the items and the popup\'s were broken does nothing');

    for my $key (qw(_enabled _global _injected _dispatch_bound)) {
        my $m = Chandra::ContextMenu->new(app => MockCM->new);
        delete $m->{$key};
        $m->is_enabled;
        $m->js_code;
        $m->_dispatch('{"type":"contextmenu"}');
        $m->inject;
    }
    pass('and without _enabled, _global, _injected or _dispatch_bound each is taken as not set');
}

# --- a dynamic callback that dies leaves $@ empty ---
{
    my $cm = Chandra::ContextMenu->new(app => MockCM->new);
    $cm->attach_global(sub { die "no items\n" });
    my @warned;
    local $SIG{__WARN__} = sub { push @warned, @_ };
    $cm->_dispatch('{"type":"contextmenu"}');
    like($warned[0], qr/ContextMenu dynamic callback error: no items/, 'it is reported');
    is($@, '', 'and $@ is left empty');
}

done_testing;
