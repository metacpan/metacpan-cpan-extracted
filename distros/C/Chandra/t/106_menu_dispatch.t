#!/usr/bin/env perl
# Dispatch (include/chandra/chandra_menu.h): what a click on a menu item does,
# shared by Chandra::Menu, Chandra::Tray and Chandra::ContextMenu. The owner is
# a hash with _items (canonical items), _handlers (by id) and, optionally,
# _on_activate.
use strict;
use warnings;
use Test::More;
use B ();

use Chandra;
use Chandra::Error;

sub normalize { Chandra::_xs_test_menu_normalize(@_) }
sub dispatch  { [ Chandra::_xs_test_menu_dispatch(@_) ] }   # [ ran, changed ]

sub owner_of {
    my ($items, %more) = @_;
    my $owner = { _items => normalize($items), %more };
    Chandra::_xs_test_menu_assign_ids($owner, $owner->{_items});
    return $owner;
}

sub warnings_of (&) {
    my @w;
    local $SIG{__WARN__} = sub { push @w, $_[0] };
    $_[0]->();
    return \@w;
}

my @calls;
sub recorder { my $name = shift; sub { push @calls, [ $name, @_ ] } }

# --- a handler runs with its item and the owner ---
{
    @calls = ();
    my $owner = owner_of([ { label => 'Open', handler => recorder('open') }, { label => 'Quiet' } ]);
    is_deeply(dispatch($owner, 1), [ 1, 0 ], 'a click on an item with a handler runs it');
    is(scalar @calls, 1, 'once');
    is($calls[0][1], $owner->{_items}[0], 'with the item itself');
    is($calls[0][2], $owner, 'and the owner');
    is_deeply(dispatch($owner, 2), [ 0, 0 ], 'an item without a handler runs nothing');
    is_deeply(dispatch($owner, 99), [ 0, 0 ], 'an id no item has does nothing');
    is_deeply(dispatch($owner, 0), [ 0, 0 ], 'nor does 0');
}

# --- a disabled item does nothing ---
{
    @calls = ();
    my $owner = owner_of([ { label => 'Off', disabled => 1, type => 'checkbox', handler => recorder('off') } ]);
    is_deeply(dispatch($owner, 1), [ 0, 0 ], 'a disabled item neither runs nor changes');
    is(scalar @calls, 0, 'its handler does not run');
    is($owner->{_items}[0]{checked}, 0, 'and its state stays');
}

# --- checkboxes ---
{
    @calls = ();
    my $owner = owner_of([ { label => 'Wrap', type => 'checkbox', handler => recorder('wrap') } ]);
    my $item = $owner->{_items}[0];
    is_deeply(dispatch($owner, 1), [ 1, 1 ], 'a checkbox runs and changes');
    is($item->{checked}, 1, 'it is checked');
    is($calls[0][1]{checked}, 1, 'before its handler runs');
    dispatch($owner, 1);
    is($item->{checked}, 0, 'a second click unchecks it');
    dispatch($owner, 1, 0, 1);
    dispatch($owner, 1, 0, 1);
    is($item->{checked}, 1, 'a state given (as a context menu knows it) is set, not toggled');
    dispatch($owner, 1, 0, 0);
    is($item->{checked}, 0, 'unchecked as given');
}

# --- radio items: a named group across the menu, an unnamed one per list ---
{
    my $owner = owner_of([
        { label => 'Light', type => 'radio', group => 'theme', checked => 1 },
        { label => 'Size S', type => 'radio', checked => 1 },
        { label => 'Size L', type => 'radio' },
        { label => 'More', submenu => [
            { label => 'Dark', type => 'radio', group => 'theme' },
            { label => 'Near', type => 'radio', checked => 1 },
            { label => 'Other group', type => 'radio', group => 'mode', checked => 1 },
        ] },
        { label => 'Plain', handler => sub { } },
    ]);
    my ($light, $s, $l, $more) = @{ $owner->{_items} };
    my ($dark, $near, $other) = @{ $more->{submenu} };

    is_deeply(dispatch($owner, $dark->{id}), [ 0, 1 ], 'a radio item without a handler changes, and nothing runs');
    is($dark->{checked}, 1, 'it is checked');
    is($light->{checked}, 0, 'the rest of its named group, in another list, is not');
    is($other->{checked}, 1, 'another group is left alone');
    is($near->{checked}, 1, 'and so are the unnamed radios of its list');
    is($s->{checked}, 1, 'and of another list');

    dispatch($owner, $l->{id});
    is($l->{checked}, 1, 'an unnamed radio item is checked');
    is($s->{checked}, 0, 'its unnamed neighbour is not');
    is($near->{checked}, 1, 'a radio item of another list keeps its state');
    is($dark->{checked}, 1, 'and so does a named one');

    is_deeply(dispatch($owner, $l->{id}), [ 0, 1 ], 'a checked radio item clicked again stays checked');
    is($l->{checked}, 1, 'it is still checked');
    is_deeply(dispatch($owner, $owner->{_items}[4]{id}), [ 1, 0 ], 'a plain item changes nothing');
}

# --- the list an unnamed radio item is in, found below junk and other submenus ---
{
    my $owner = owner_of([
        { label => 'Other', submenu => [ { label => 'x' } ] },
        { label => 'Deep', submenu => [
            { label => 'Inner', submenu => [ { label => 'y' } ] },
            { label => 'P', type => 'radio', checked => 1 },
            { label => 'Q', type => 'radio' },
        ] },
        { label => 'Named', type => 'radio', group => 'g', checked => 1 },
    ]);
    splice @{ $owner->{_items} }, 0, 0, 'junk';
    splice @{ $owner->{_items}[2]{submenu} }, 0, 0, 'junk';
    my ($p, $q) = @{ $owner->{_items}[2]{submenu} }[2, 3];
    dispatch($owner, $q->{id});
    is($q->{checked} . $p->{checked}, '10', 'an unnamed radio item two submenus down, past junk, takes the check from its neighbour');
    dispatch($owner, $owner->{_items}[3]{id});
    is($owner->{_items}[3]{checked}, 1, 'a named group is found past junk too');
}

# --- raw items, as an owner may have them ---
{
    my $owner = { _items => [ { id => 1, type => 'checkbox' }, { id => 2, label => 'no flags' } ], _handlers => { 2 => sub { } } };
    is_deeply(dispatch($owner, 1), [ 0, 1 ], 'a checkbox without a checked flag is unchecked');
    is($owner->{_items}[0]{checked}, 1, 'and a click checks it');
    is_deeply(dispatch($owner, 2), [ 1, 0 ], 'an item without a disabled flag is enabled');
}

# --- the owner's _on_activate when an item has no handler ---
{
    @calls = ();
    my $owner = owner_of([ { label => 'Own', handler => recorder('own') }, { label => 'None' } ],
                         _on_activate => recorder('fallback'));
    dispatch($owner, 2);
    is($calls[0][0], 'fallback', 'an item without a handler runs _on_activate');
    is($calls[0][1]{label}, 'None', 'with the item');
    is($calls[0][2], $owner, 'and the owner');
    dispatch($owner, 1);
    is($calls[1][0], 'own', 'an item with a handler runs its own');
    $owner->{_on_activate} = 'not code';
    is_deeply(dispatch($owner, 2), [ 0, 0 ], '_on_activate that is not code is none');
    $owner->{_handlers} = 'not a hash';
    $owner->{_on_activate} = recorder('again');
    dispatch($owner, 1);
    is($calls[-1][0], 'again', '_handlers that is not a hash: only _on_activate is left');
    $owner->{_handlers} = { 1 => 'not code' };
    dispatch($owner, 1);
    is($calls[-1][0], 'again', 'and so with a handler that is not code');
}

# --- the arguments a context menu's handlers take ---
{
    @calls = ();
    my $owner = owner_of([
        { label => 'Show grid', checkable => 1, handler => recorder('grid') },
        { label => 'Pick', type => 'radio', handler => recorder('pick') },
        { label => 'Cut', handler => recorder('cut') },
    ]);
    dispatch($owner, 1, 1);
    dispatch($owner, 2, 1);
    dispatch($owner, 3, 1);
    is_deeply(\@calls, [ [ 'grid', 1 ], [ 'pick', 1 ], [ 'cut' ] ],
        'a checkbox or radio handler gets its state, any other nothing');
}

# --- a handler that dies ---
{
    my @errors;
    Chandra::Error->on_error(sub { push @errors, $_[0] });
    my $owner = owner_of([ { label => 'Boom', handler => sub { die "boom\n" } }, { label => 'Fine', handler => recorder('fine') } ]);
    my $w = warnings_of { is_deeply(dispatch($owner, 1), [ 1, 0 ], 'a handler that dies has still run') };
    like($w->[0], qr/^Chandra::Menu: the handler of item 1 died: boom/, 'it is reported as a warning');
    is(scalar @errors, 1, 'and to the Chandra::Error handlers');
    is($errors[0]{message}, 'boom', 'with its message');
    is($errors[0]{context}, 'Chandra::Menu item 1', 'and where it was');
    is($@, '', 'and $@ is left empty: the error was dealt with');
    @calls = ();
    dispatch($owner, 2);
    is(scalar @calls, 1, 'the next click works');
    Chandra::Error->clear_handlers;
}

# --- a handler that changes the menu while it runs ---
{
    my $owner;
    $owner = owner_of([
        { label => 'Self', handler => sub { $owner->{_handlers}{1} = sub { }; @{ $owner->{_items} } = () } },
    ]);
    is_deeply(dispatch($owner, 1), [ 1, 0 ], 'a handler that replaces itself and empties the menu runs safely');
    is_deeply(dispatch($owner, 1), [ 0, 0 ], 'and then there is nothing to click');
}

# --- owners that are not ---
{
    is_deeply(dispatch('not an owner', 1), [ 0, 0 ], 'an owner that is not a hash reference');
    is_deeply(dispatch([], 1), [ 0, 0 ], 'an array reference');
    is_deeply(dispatch({}, 1), [ 0, 0 ], 'an owner without _items');
    is_deeply(dispatch({ _items => 'not a list' }, 1), [ 0, 0 ], 'or with _items that is not a list');
}

# --- the dispatching code a menu gives its native side ---
{
    @calls = ();
    my $owner = bless owner_of([ { label => 'A', handler => recorder('a') } ]), 'Some::Owner';
    my $refs = B::svref_2object($owner)->REFCNT;
    my $cb = Chandra::_xs_test_menu_closure($owner);
    is(ref $cb, 'CODE', 'a code reference');
    is(B::svref_2object($owner)->REFCNT, $refs, 'it holds its owner weakly: no reference more');
    $cb->(1);
    is(scalar @calls, 1, 'called with an id it dispatches');
    is($calls[0][2], $owner, 'for its owner');
    $cb->();
    is(scalar @calls, 1, 'without an id it does nothing');
}
{
    # an owner nothing else holds: it goes when its last reference does
    @calls = ();
    my $cb = do {
        my $owner = bless { _items => normalize([ { label => 'B', handler => recorder('b') } ]) }, 'Some::Owner';
        Chandra::_xs_test_menu_assign_ids($owner, $owner->{_items});
        Chandra::_xs_test_menu_closure($owner);
    };
    $cb->(1);
    is(scalar @calls, 0, 'once the owner is gone it does nothing');
}

done_testing;
