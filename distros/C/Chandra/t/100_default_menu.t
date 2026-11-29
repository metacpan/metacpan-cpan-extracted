#!/usr/bin/env perl
# The menu bar a Chandra app gets on macOS when it declares none
# (include/webview-default-menu.h). It is data, so it is checked here on every
# platform; t/101_cocoa_menu_live.t checks the NSMenu built from it on a Mac.
#
# Without the Edit menu there were no key equivalents for the standard editing
# commands, so Cmd+C, Cmd+V, Cmd+X, Cmd+A and Cmd+Z did nothing in the webview.
use strict;
use warnings;
use Test::More;

use Chandra;

my $menus = Chandra::_xs_test_default_menu();
is(ref $menus, 'ARRAY', 'the default menu is a list of menus');
is_deeply([ map { $_->{role} } @$menus ], [qw(app edit window)], 'the application, Edit and Window menus, in that order');
is_deeply([ map { $_->{title} } @$menus ], [ undef, 'Edit', 'Window' ], 'the application menu takes the app name, the others their own');

my %by_role = map { $_->{role} => $_ } @$menus;

# action => [ key, modifiers ] for each item that must be there
my %want = (
    app => {
        'orderFrontStandardAboutPanel:' => [ '',  [] ],
        'hide:'                         => [ 'h', ['command'] ],
        'hideOtherApplications:'        => [ 'h', [ 'command', 'option' ] ],
        'unhideAllApplications:'        => [ '',  [] ],
        'terminate:'                    => [ 'q', ['command'] ],
    },
    edit => {
        'undo:'             => [ 'z', ['command'] ],
        'redo:'             => [ 'Z', ['command'] ],   # upper case: Shift+Cmd+Z
        'cut:'              => [ 'x', ['command'] ],
        'copy:'             => [ 'c', ['command'] ],
        'paste:'            => [ 'v', ['command'] ],
        'pasteAsPlainText:' => [ 'V', [ 'command', 'option' ] ],
        'delete:'           => [ '',  [] ],
        'selectAll:'        => [ 'a', ['command'] ],
    },
    window => {
        'performMiniaturize:' => [ 'm', ['command'] ],
        'performZoom:'        => [ '',  [] ],
        'performClose:'       => [ 'w', ['command'] ],
        'arrangeInFront:'     => [ '',  [] ],
    },
);

for my $role (qw(app edit window)) {
    my @items = grep { !$_->{separator} } @{ $by_role{$role}{items} };
    my %got = map { $_->{action} => [ $_->{key}, ($_->{key} eq '' ? [] : $_->{mods}) ] } @items;
    is_deeply(\%got, $want{$role}, "the $role menu: each action with its key equivalent");
    is(scalar(@items), scalar(keys %got), "the $role menu: no action twice");
    ok(!(grep { $_->{title} eq '' } @items), "the $role menu: every item has a title");
}

# the application menu's titles carry the app name
my %app_title = map { $_->{action} => $_->{title} } grep { !$_->{separator} } @{ $by_role{app}{items} };
is($app_title{'terminate:'}, 'Quit %s', 'Quit names the app');
is($app_title{'hide:'}, 'Hide %s', 'Hide names the app');
is($app_title{'orderFrontStandardAboutPanel:'}, 'About %s', 'About names the app');

# separators only between items
for my $menu (@$menus) {
    my @sep = map { $_->{separator} ? 1 : 0 } @{ $menu->{items} };
    ok(!$sep[0] && !$sep[-1], "the $menu->{role} menu neither starts nor ends with a separator");
    ok(!(grep { $sep[$_] && $sep[$_ + 1] } 0 .. $#sep - 1), "the $menu->{role} menu has no two separators together");
}

# one item per key equivalent across the menu bar
my %combo;
for my $menu (@$menus) {
    for my $it (grep { !$_->{separator} && $_->{key} ne '' } @{ $menu->{items} }) {
        push @{ $combo{ join '+', @{ $it->{mods} }, $it->{key} } }, $it->{action};
    }
}
my @clash = grep { @{ $combo{$_} } > 1 } sort keys %combo;
ok(!@clash, 'no two items share a key equivalent') or diag("shared: @clash");

# selectors are action methods
my @bad = grep { $_->{action} !~ /\A[a-zA-Z]+:\z/ } grep { !$_->{separator} } map { @{ $_->{items} } } @$menus;
ok(!@bad, 'every action is a one-argument selector');

# the modifier names come from NSEventModifierFlags
is_deeply(Chandra::_xs_test_default_menu_mods(0), [], 'no modifiers');
is_deeply(Chandra::_xs_test_default_menu_mods((1 << 17) | (1 << 18) | (1 << 19) | (1 << 20)),
    [qw(command option control shift)], 'shift, control, option and command, in a fixed order');
is_deeply(Chandra::_xs_test_default_menu_mods(1 << 20), ['command'], 'command alone');

done_testing;
