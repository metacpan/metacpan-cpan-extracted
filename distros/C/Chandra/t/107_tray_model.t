#!/usr/bin/env perl
# Chandra::Tray on the shared menu model (0.32), without a window: its items
# are canonical menu items, a click goes through the shared dispatch, and
# submenus, checkboxes and radio items work. t/108_tray_live.t shows it.
use strict;
use warnings;
use Test::More;
use Cpanel::JSON::XS ();
use Scalar::Util qw(weaken);

use Chandra::Tray;

sub warnings_of (&) {
    my @w;
    local $SIG{__WARN__} = sub { push @w, $_[0] };
    $_[0]->();
    return \@w;
}

# --- items are menu items ---
{
    my $tray = Chandra::Tray->new;
    $tray->add_item('Open', sub { 1 })
         ->add_separator
         ->add_item({ label => 'Wrap', type => 'checkbox', checked => 1, name => 'wrap' })
         ->add_submenu('Theme', [ { label => 'Light', type => 'radio', group => 'theme' } ]);
    my $items = $tray->items;
    is($items->[0]{type}, 'normal', 'an item has a type');
    is($items->[0]{disabled}, 0, 'and is not disabled');
    ok($items->[1]{separator}, 'a separator has its flag');
    is($items->[1]{type}, 'separator', 'and its type');
    is($items->[2]{type}, 'checkbox', 'add_item takes an item hash');
    is($items->[2]{name}, 'wrap', 'with what else it has');
    is($items->[3]{type}, 'submenu', 'a submenu');
    is($items->[3]{submenu}[0]{type}, 'radio', 'with its items');
    is_deeply([ map { $_->{id} } @$items ], [ 1, undef, 2, 3 ], 'ids in order, none for a separator');
    is($items->[3]{submenu}[0]{id}, 4, 'a submenu item has an id too');
}

# --- a click: handlers get the item and the tray; submenus, checkboxes and radios work ---
{
    my $tray = Chandra::Tray->new;
    my @got;
    $tray->add_item('Open', sub { push @got, [ 'open', @_ ] });
    $tray->add_item({ label => 'Wrap', type => 'checkbox', handler => sub { push @got, [ 'wrap', $_[0]{checked} ] } });
    $tray->add_submenu('Theme', [
        { label => 'Light', type => 'radio', group => 'theme', checked => 1, handler => sub { push @got, ['light'] } },
        { label => 'Dark',  type => 'radio', group => 'theme', handler => sub { push @got, ['dark'] } },
    ]);
    my $click = $tray->_make_dispatch_callback;
    $click->(1);
    is($got[0][0], 'open', 'a handler runs');
    is($got[0][1]{label}, 'Open', 'with its item');
    is($got[0][2], $tray, 'and the tray');
    $click->(2);
    is_deeply($got[1], [ 'wrap', 1 ], 'a checkbox is checked before its handler runs');
    $click->(2);
    is_deeply($got[2], [ 'wrap', 0 ], 'and unchecked on the next click');
    my ($light, $dark) = @{ $tray->items->[2]{submenu} };
    $click->($dark->{id});
    is_deeply($got[3], ['dark'], 'an item in a submenu runs its handler (0.31 could not reach it)');
    is($dark->{checked} . $light->{checked}, '10', 'and a radio item takes the check from its group');
}

# --- a handler that dies does not take the tray down ---
{
    my $tray = Chandra::Tray->new;
    my @ran;
    $tray->add_item('Boom', sub { die "tray boom\n" });
    $tray->add_item('Fine', sub { push @ran, 'fine' });
    my $w = warnings_of { $tray->_make_dispatch_callback->(1) };
    like($w->[0], qr/^Chandra::Tray: the handler of item 1 died: tray boom/, 'it is reported');
    $tray->_make_dispatch_callback->(2);
    is_deeply(\@ran, ['fine'], 'and the next click works');
}

# --- on_click: the icon itself, read when it is clicked ---
{
    my $tray = Chandra::Tray->new;
    my $click = $tray->_make_dispatch_callback;
    my @got;
    $click->(-1);
    is(scalar @got, 0, 'without on_click a click on the icon does nothing');
    $tray->on_click(sub { push @got, $_[0] });
    $click->(-1);
    is_deeply(\@got, [ $tray ], 'on_click set after the code was made runs, with the tray (0.31 read it once)');
    $tray->on_click('not code');
    $click->(-1);
    is(scalar @got, 1, 'on_click that is not code is none');
    $tray->on_click(sub { die "click boom\n" });
    my $w = warnings_of { $click->(-1) };
    like($w->[0], qr/^Chandra::Tray: the handler of the icon died: click boom/, 'and one that dies is reported');
}

# --- the click code: without an id, and after its tray has gone ---
{
    my @got;
    my $tray = Chandra::Tray->new;
    $tray->add_item('A', sub { push @got, 'a' });
    my $click = $tray->_make_dispatch_callback;
    $click->();
    is(scalar @got, 0, 'called without an id it does nothing');
    my $gone = do {
        my $t = Chandra::Tray->new;
        $t->add_item('B', sub { push @got, 'b' });
        $t->on_click(sub { push @got, 'icon' });
        $t->_make_dispatch_callback;
    };
    $gone->(1);
    $gone->(-1);
    is(scalar @got, 0, 'and once its tray has gone, neither an item nor the icon does anything');
}

# --- a tray whose flags were taken away ---
{
    my $tray = Chandra::Tray->new(app => bless({ _started => 1 }, 'Some::App'));
    delete $tray->{_active};
    is($tray->is_active, 0, 'without _active it is not active');
    $tray->_sync;
    $tray->remove;
    $tray->show;
    pass('and sync, remove and show take it as not shown');
}

# --- update_item reaches submenus, by id, name, label or path ---
{
    my $tray = Chandra::Tray->new;
    $tray->add_item('Open', sub { 'open' });
    $tray->add_submenu('Theme', [ { label => 'Light', name => 'light' }, { label => 'Dark' } ]);
    my $dark = $tray->items->[1]{submenu}[1];
    $tray->update_item('Theme/Dark', label => 'Black');
    is($dark->{label}, 'Black', 'by a path of labels, the same item changed in place');
    $tray->update_item('light', disabled => 1);
    is($tray->items->[1]{submenu}[0]{disabled}, 1, 'by name');
    $tray->update_item('Black', enabled => 0);
    is($dark->{disabled}, 1, 'enabled => 0 disables');
    $tray->update_item('Open', checkable => 1, checked => 1);
    is($tray->items->[0]{type}, 'checkbox', 'an item can become a checkbox');
    is($tray->items->[0]{id}, 1, 'keeping its id');
    my $w;
    $tray->update_item('Open', checkable => 0, type => 'radio');
    is($tray->items->[0]{type}, 'radio', 'a type given with it wins');
    $tray->update_item('Open', type => 'checkbox');
    is($tray->items->[0]{type}, 'checkbox', 'and a type alone is taken');
    $tray->update_item('Theme', items => [ { label => 'Via items' } ]);
    is($tray->items->[1]{type}, 'submenu', 'items => [...] keeps a submenu one');
    is($tray->items->[1]{submenu}[0]{label}, 'Via items', 'and replaces the submenu it had');
    $tray->update_item('Via items', separator => 1);
    is($tray->items->[1]{submenu}[0]{type}, 'separator', 'and separator => 1 makes a separator');
    $tray->update_item('Open', action => sub { 'by action' }, accelerator => 'ctrl+o');
    is($tray->{_handlers}{1}->(), 'by action', 'action replaces the handler');
    is($tray->items->[0]{accel}, 'ctrl+o', 'accelerator the accelerator');
    $w = warnings_of { $tray->update_item('Open', action => 'not code') };
    like($w->[0], qr/a handler that is not a code reference is ignored \(item "Open"\)/, 'an action that is not code is refused');
    $w = warnings_of { $tray->update_item('Open', handler => 'not code') };
    like($w->[0], qr/a handler that is not a code reference is ignored/, 'a handler that is not code is refused');
    is($tray->{_handlers}{1}->(), 'by action', 'and the item keeps its own');
    $tray->update_item('Open', handler => sub { 'new' });
    is($tray->{_handlers}{1}->(), 'new', 'a code handler replaces it');
    $tray->update_item('Theme', submenu => [ { label => 'Only', handler => sub { 1 } } ]);
    is($tray->items->[1]{type}, 'submenu', 'submenu => [...] keeps it one');
    is($tray->items->[1]{submenu}[0]{label}, 'Only', 'a submenu can be replaced');
    ok($tray->items->[1]{submenu}[0]{id} > 3, 'its new item gets a new id');
}

# --- the JSON of a tray with a submenu ---
{
    my $tray = Chandra::Tray->new;
    $tray->add_submenu('More', [ { label => 'In', handler => sub { 1 } } ]);
    my $got = Cpanel::JSON::XS::decode_json($tray->_menu_json);
    is($got->[0]{submenu}[0]{label}, 'In', '_menu_json nests a submenu');
    is($got->[0]{submenu}[0]{has_handler}, 1, 'and says which items have a handler');
}

# --- odds and ends ---
{
    my $tray = Chandra::Tray->new(icon => undef);
    ok(!defined $tray->{icon}, 'an icon given as undef is kept as given');
    $tray->set_icon('a.png')->set_icon;
    is($tray->{icon}, '', 'set_icon without a path clears it');
    $tray->set_tooltip;
    is($tray->{tooltip}, '', 'and set_tooltip without text');
    $tray->_sync;
    pass('a tray that is not shown has nothing to sync');
}

# --- a tray that goes away while shown takes its icon with it ---
{
    my $tray = Chandra::Tray->new;
    $tray->{_active} = 1;
    my $weak = $tray;
    weaken($weak);
    undef $tray;
    ok(!defined $weak, 'a shown tray with no window goes away quietly');

    my $app = bless { _started => 1 }, 'Some::App';
    my $held = Chandra::Tray->new(app => $app);
    $held->{_active} = 1;
    undef $held;
    pass('and so does one whose app has no window');
}

done_testing;
