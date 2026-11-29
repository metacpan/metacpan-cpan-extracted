#!/usr/bin/env perl
# Chandra::Menu and $app->menu (0.32) without a window: building the menu,
# the standard menus on macOS and elsewhere, finding, changing and removing
# items, what a choice runs, and which menu is the app's.
#
# t/115_menu_live.t shows the menu on a live window.
use strict;
use warnings;
use Test::More;
use Scalar::Util qw(isweak weaken);
use Chandra::App;
use Chandra::Menu;

my $mac = $^O eq 'darwin';
# the modifier the page edits text with here, and the one it does not
my ($mod, $other_mod) = $mac ? qw(meta ctrl) : qw(ctrl meta);

sub warnings_of(&) {
    my ($code) = @_;
    my @w;
    local $SIG{__WARN__} = sub { push @w, $_[0] };
    $code->();
    return \@w;
}

# the menus of a list, as text: "File: New, -, Quit"
sub shape {
    my ($items) = @_;
    return [ map {
        $_->{separator} ? '-'
          : $_->{submenu} ? "$_->{label}: " . join(', ', map { $_->{separator} ? '-' : $_->{submenu} ? "$_->{label} >" : $_->{label} } @{ $_->{submenu} })
          : $_->{label}
    } @$items ];
}
sub roles { [ map { $_->{separator} ? '-' : $_->{role} // $_->{label} } @{ $_[0]{submenu} } ] }

# ============================================================ $app->menu
{
    my $app = Chandra::App->new(title => 'Menu test');
    my $menu = $app->menu;
    isa_ok($menu, 'Chandra::Menu', '$app->menu');
    is($app->menu, $menu, 'made once');
    ok(isweak($menu->{app}), 'the menu holds its app weakly');
    is($app->{_menu}, $menu, 'and the app holds its menu');
    is($menu->{_wanted}, 1, 'the app\'s menu is to be shown when it runs');
    is($menu->is_installed, 0, 'not installed while the app is not running');
    is_deeply($menu->items, [], 'it starts empty');

    my $other = $app->menu([ { label => 'File', submenu => [ { label => 'Open' } ] } ]);
    isnt($other, $menu, '$app->menu(\@items) makes another menu');
    is($app->menu, $other, 'which is the app\'s now');
    is($menu->{_wanted}, 0, 'the one before is not shown any more');
    is_deeply(shape($other->items), [ 'File: Open' ], 'with the items given');

    my $mine = Chandra::Menu->new(items => [ { label => 'Mine', submenu => [] } ]);
    is($app->menu($mine), $mine, '$app->menu($menu) installs that menu');
    ok(isweak($mine->{app}) && $mine->{app} == $app, 'a menu made without an app becomes this one\'s');
    is($other->{_wanted}, 0, 'the menu before goes');

    my $app2 = Chandra::App->new(title => 'Another');
    my $theirs = Chandra::Menu->new(app => $app2);
    eval { $app->menu($theirs) };
    like($@, qr/belongs to another app/, 'another app\'s menu is refused');
    eval { $app->menu('junk') };
    like($@, qr/takes a list of items, a Chandra::Menu or undef/, 'and what is not a menu');
    eval { $app->menu(bless {}, 'Not::A::Menu') };
    like($@, qr/takes a list of items, a Chandra::Menu or undef/, 'an object that is not one either');

    is($app->menu(undef), undef, '$app->menu(undef) takes the menu away');
    ok(!exists $app->{_menu}, 'the app has none');
    is($mine->{_wanted}, 0, 'and it is not shown');
    isnt($app->menu, $mine, 'the next $app->menu is a new one');

    # the app holds its menu; the menu does not hold the app
    # (Devel::Cover keeps the apps its XS methods were called with)
    SKIP: {
        skip 'Devel::Cover holds the app', 1 if $INC{'Devel/Cover.pm'};
        my $gone = $app->menu;
        weaken($gone);
        undef $app;
        ok(!defined $gone, 'the menu goes with its app');
    }
}

# ============================================================ new
{
    eval { Chandra::Menu->new('app') };
    like($@, qr/takes key => value pairs/, 'new takes pairs');
    eval { Chandra::Menu->new(app => 'not an app') };
    like($@, qr/app is a Chandra::App/, 'app is an app');
    my $w = warnings_of { Chandra::Menu->new(bogus => 1, app => undef) };
    like($w->[0], qr/^Chandra::Menu: new ignores bogus/, 'an unknown argument is warned about');
    my $menu = Chandra::Menu->new(items => [ { label => 'A', submenu => [ { label => 'B' } ] } ], on_activate => 'not code');
    is($menu->{_on_activate}, undef, 'an on_activate that is not code is not kept');
    is($menu->find('A/B')->{id}, 2, 'items get their ids');
    $w = warnings_of { Chandra::Menu->new(items => 'not a list') };
    like($w->[0], qr/menu items are an array reference/, 'items that are not a list are warned about');
    my $m = Chandra::Menu->new;
    $w = warnings_of { $m->install };
    like($w->[0], qr/^Chandra::Menu: a menu is installed in an app/, 'a menu without an app cannot be installed');
    is($m->{_wanted}, 0, 'and is not');
}

# ============================================================ the standard menus
{
    my $std = sub { my ($which, $on_mac, %opts) = @_; Chandra::Menu::_xs_test_standard($which, $on_mac, undef, \%opts) };
    is($std->('app', 0), undef, 'outside macOS there is no application menu');
    is_deeply(roles($std->('app', 1)), [qw(about - hide hideothers unhide - quit)], 'the application menu');
    is($std->('app', 1)->{label}, 'Application', 'titled Application without an app');
    is_deeply(roles($std->('file', 0)), ['quit'], 'File is Quit outside macOS');
    is_deeply(roles($std->('file', 1)), ['close'], 'and Close Window on macOS');
    is_deeply(roles($std->('edit', 0)), [qw(undo redo - cut copy paste delete - selectall)], 'Edit');
    is_deeply(roles($std->('edit', 1)), [qw(undo redo - cut copy paste pasteandmatchstyle delete - selectall)], 'Edit on macOS');
    is_deeply(roles($std->('view', 0)), [qw(reload forcereload - resetzoom zoomin zoomout - togglefullscreen)], 'View');
    is_deeply(roles($std->('window', 0)), [qw(minimize zoom close)], 'Window');
    is_deeply(roles($std->('window', 1)), [qw(minimize zoom - front)], 'Window on macOS');
    is_deeply(roles($std->('help', 0)), [], 'Help is empty');
    is_deeply(roles($std->('help', 0, about => 1)), ['about'], 'with About when asked, outside macOS');
    is_deeply(roles($std->('help', 1, about => 1)), [], 'on macOS About is in the application menu');
    is_deeply(roles($std->('view', 0, toggledevtools => 1)),
              [qw(reload forcereload toggledevtools - resetzoom zoomin zoomout - togglefullscreen)], 'View with the developer tools when asked');

    my $e = $std->('edit', 0, label => 'Bearbeiten', name => 'mine', cut => 0, copy => 0, paste => 0, delete => 0,
                   undo => sub { 'undo' }, items => [ { label => 'Extra' } ]);
    is($e->{label}, 'Bearbeiten', 'the label can be given');
    is($e->{name}, 'mine', 'and the name');
    is_deeply(roles($e), [qw(undo redo - selectall Extra)], 'items left out leave no separators together; items are added at the end');
    is($e->{submenu}[0]{handler}->(), 'undo', 'a role given code has it as its handler');
    is($e->{submenu}[0]{name}, 'undo', 'each item is named after its role');
    is_deeply(roles($std->('view', 0, resetzoom => 0, zoomin => 0, zoomout => 0, togglefullscreen => 0)),
              [qw(reload forcereload)], 'nor one last');
    is_deeply(roles($std->('window', 0, minimize => 0, zoom => 0, close => 0)), [], 'nor one alone');
    is($std->('edit', 0)->{name}, 'edit', 'a standard menu is named after itself');
    is(Chandra::Menu::_xs_test_standard('bogus', 0, undef, undef), undef, 'an unknown standard menu is none');

    # the app decides the application menu's title and the developer tools
    my $app = Chandra::App->new(title => 'Titled', debug => 1);
    is(Chandra::Menu::_xs_test_standard('app', 1, $app, undef)->{label}, 'Titled', 'the application menu has the app\'s title');
    ok(grep({ $_ eq 'toggledevtools' } @{ roles(Chandra::Menu::_xs_test_standard('view', 0, $app, undef)) }),
       'an app that debugs has the developer tools in View');
    ok(!grep({ $_ eq 'toggledevtools' } @{ roles(Chandra::Menu::_xs_test_standard('view', 0, $app, { toggledevtools => 0 })) }),
       'unless it is left out');
    my $plain = Chandra::App->new(title => 'Plain');
    ok(!grep({ $_ eq 'toggledevtools' } @{ roles(Chandra::Menu::_xs_test_standard('view', 0, $plain, undef)) }),
       'one that does not has not');
    $plain->{_devtools} = 1;
    ok(grep({ $_ eq 'toggledevtools' } @{ roles(Chandra::Menu::_xs_test_standard('view', 0, $plain, undef)) }),
       'unless it has its developer tools');

    # through the menu
    my $menu = Chandra::Menu->new(app => Chandra::App->new(title => 'X'));
    $menu->add_standard('app')->add_standard('file')->add_standard('edit', delete => 0)->add_standard('help');
    is_deeply([ map { $_->{name} } @{ $menu->items } ], [ ($mac ? 'app' : ()), qw(file edit help) ],
              'add_standard adds them in order (the application menu on macOS only)');
    ok($menu->find('copy'), 'a role item is found by its role\'s name');
    ok(!$menu->find('delete'), 'one left out is not there');
    my $w = warnings_of { $menu->add_standard('bogus') };
    like($w->[0], qr/^Chandra::Menu: there is no standard menu "bogus"/, 'an unknown standard menu is warned about');

    # as a role in a list of items
    $menu = Chandra::Menu->new(items => [ { role => 'appMenu' }, { role => 'EDITMENU', label => 'Ed', copy => 0 },
                                          { role => 'viewmenu' }, { label => 'Other', submenu => [] } ]);
    is_deeply([ map { $_->{label} } @{ $menu->items } ], [ ($mac ? 'Application' : ()), qw(Ed View Other) ],
              '{ role => "editMenu" } is the standard menu, in any case');
    ok(!$menu->find('copy'), 'with the hash\'s other keys as its options');
    $w = warnings_of { Chandra::Menu->new(items => [ { role => 'menu' }, { role => 'xmenu' }, { role => 'averyveryverylongmenu' }, 'junk' ]) };
    is(scalar(grep { /an unknown role is ignored/ } @$w), 3, 'a role that is not a standard menu is an unknown role');
}

# ============================================================ building and changing
{
    my $app = Chandra::App->new(title => 'Build');
    my $menu = $app->menu;
    my @ran;
    $menu->add_menu(File => [ { label => 'New', name => 'new', accel => 'mod+n', handler => sub { push @ran, [ 'new', @_ ] } } ], name => 'file')
         ->add_item('File', 'Open', sub { push @ran, 'open' })
         ->add_separator('file')
         ->add_item('file', { label => 'Recent', submenu => [] })
         ->add_item('File/Recent', { label => 'a.txt', handler => sub { push @ran, 'a.txt' } })
         ->add_item(undef, 'Solo', sub { push @ran, 'solo' })
         ->add_item('', { label => 'Tools', submenu => [ { label => 'Wrap', type => 'checkbox', handler => sub { push @ran, "wrap $_[0]{checked}" } } ] })
         ->add_item('Tools', { role => 'helpMenu', label => 'Nested help' });
    is_deeply(shape($menu->items), [ 'File: New, Open, -, Recent >', 'Solo', 'Tools: Wrap, Nested help >' ],
              'add_menu, add_item to a menu, a path, the bar (undef or empty), add_separator');
    is($menu->find('File/Recent/a.txt')->{label}, 'a.txt', 'find by a path');
    is($menu->find('new')->{label}, 'New', 'by a name');
    is($menu->find($menu->find('Open')->{id})->{label}, 'Open', 'by an id');
    is($menu->find('nothing'), undef, 'and undef for nothing');

    my $w = warnings_of { $menu->add_item('Nope', 'X', sub {}) };
    like($w->[0], qr/^Chandra::Menu: no item "Nope"/, 'a menu that is not there is warned about');
    $w = warnings_of { $menu->add_item('Solo', 'X', sub {}) };
    like($w->[0], qr/^Chandra::Menu: "Solo" is an item, not a menu/, 'so is an item that is not a menu');
    is(scalar @{ $menu->find('Solo')->{submenu} // [] }, 0, 'and nothing is added');

    eval { $menu->add_item('File') };
    like($@, qr/^Usage: \$menu->add_item\(\$menu_key, \\%item\)/, 'add_item without an item is an error');
    $menu->add_separator;
    is($menu->items->[-1]{type}, 'separator', 'add_separator without a menu: on the bar');
    pop @{ $menu->{_items} };
    my $items = $menu->items;
    push @$items, 'more';
    is(scalar @{ $menu->items }, 3, 'items is a copy');

    # a choice
    my $cb = $menu->_make_dispatch_callback;
    $cb->($menu->find('new')->{id});
    is($ran[0][0], 'new', 'a choice runs the item\'s handler');
    is($ran[0][1]{label}, 'New', 'with the item');
    is($ran[0][2], $menu, 'and the menu');
    $cb->($menu->find('Wrap')->{id});
    $cb->($menu->find('Wrap')->{id});
    is_deeply([ @ran[1, 2] ], [ 'wrap 1', 'wrap 0' ], 'a checkbox changes state before its handler runs');

    my @fallback;
    $menu->on_activate(sub { push @fallback, $_[0]{label} });
    $menu->add_item('File', { label => 'Plain' });
    $cb->($menu->find('Plain')->{id});
    is_deeply(\@fallback, ['Plain'], 'an item without a handler runs on_activate');
    $menu->on_activate('off');
    $cb->($menu->find('Plain')->{id});
    is_deeply(\@fallback, ['Plain'], 'on_activate with what is not code takes it away');

    # changing
    @ran = ();
    $menu->update_item('new', label => 'New file', disabled => 1);
    is($menu->find('new')->{label}, 'New file', 'update_item changes an item');
    $cb->($menu->find('new')->{id});
    is_deeply(\@ran, [], 'a disabled item runs nothing');
    $menu->update_item('new', enabled => 1, handler => sub { push @ran, 'replaced' });
    $cb->($menu->find('new')->{id});
    is_deeply(\@ran, ['replaced'], 'a new handler replaces the old one');
    $menu->on_activate(sub { push @ran, "fallback $_[0]{label}" });
    $menu->update_item('new', handler => undef);
    $cb->($menu->find('new')->{id});
    is($ran[-1], 'fallback New file', 'handler => undef takes it away (it used to stay)');
    ok(!exists $menu->{_handlers}{ $menu->find('new')->{id} }, 'from the handlers too');
    my $old_id = $menu->find('a.txt')->{id};
    $menu->update_item('Recent', submenu => [ { label => 'b.txt' } ]);
    ok(!exists $menu->{_handlers}{$old_id}, 'a submenu replaced takes its items\' handlers with it');
    $w = warnings_of { $menu->update_item('nothing', label => 'x') };
    like($w->[0], qr/^Chandra::Menu: no item "nothing"/, 'updating an item that is not there is warned about');

    $menu->remove_item('Open')->remove_menu('Tools');
    is_deeply(shape($menu->items), [ 'File: New file, -, Recent >, Plain', 'Solo' ], 'remove_item and remove_menu');
    $w = warnings_of { $menu->remove_item('Tools') };
    like($w->[0], qr/no item "Tools"/, 'removing what is not there is warned about');

    like($menu->_menu_json, qr/^\[\{.*"label":"File"/, '_menu_json');
    $menu->_sync;
    pass('_sync does nothing while the app is not running');
}

# ============================================================ Toggle Developer Tools
# (with a stand-in app: the real one's developer tools inject script into the
# page, which needs a window; t/115_menu_live.t does that)
{
    package Mock::DevTools;
    sub new { bless { toggled => 0 }, shift }
    sub toggle { $_[0]{toggled}++ }
    package Mock::App;
    sub new { bless { _started => 0 }, shift }
    sub devtools { die "no developer tools\n" if $_[0]{die}; return $_[0]{dt} }
}
{
    my $app = Mock::App->new;
    $app->{dt} = Mock::DevTools->new;
    my $ran = 0;
    my $menu = Chandra::Menu->new(app => $app, items => [ { label => 'View', submenu => [
        { role => 'toggledevtools' },
        { role => 'toggledevtools', label => 'Mine', handler => sub { $ran++ } },
        { role => 'toggledevtools', label => 'Off', disabled => 1 },
    ] } ]);
    my $cb = $menu->_make_dispatch_callback;
    my $id = $menu->find('Toggle Developer Tools')->{id};
    $cb->($menu->find('Off')->{id});
    is($app->{dt}{toggled}, 0, 'a disabled Toggle Developer Tools does nothing');
    $cb->($id);
    is($app->{dt}{toggled}, 1, 'Toggle Developer Tools without a handler toggles the app\'s developer tools');
    $cb->($menu->find('Mine')->{id});
    is($ran, 1, 'one with a handler runs the handler');
    is($app->{dt}{toggled}, 1, 'and not the developer tools');

    $app->{dt} = 'not an object';
    my $w = warnings_of { $cb->($id) };
    is_deeply($w, [], 'an app whose devtools is not an object: nothing to toggle');
    $app->{die} = 1;
    $@ = '';
    $w = warnings_of { $cb->($id) };
    like($w->[0], qr/^Chandra::Menu: the handler of Toggle Developer Tools died: no developer tools/, 'one that dies is reported');
    is($@, '', 'and $@ is cleared');
    undef $app;
    $w = warnings_of { $cb->($id) };
    is_deeply($w, [], 'once the app is gone it does nothing');
    $cb->(999);
    pass('nor does an id that is not there');
    undef $menu;
    $cb->($id);
    pass('nor the code of a menu that is gone');
}

# ============================================================ corners
{
    # roles at the top of a list that are not standard menus, and a sparse list
    my @sparse;
    $sparse[1] = { label => 'Second', submenu => [] };
    my $w = warnings_of {
        my $m = Chandra::Menu->new(items => [ { role => 'paste' }, { role => '1menu' } ]);
        is($m->items->[0]{role}, 'paste', 'a role item at the top of the list stays an item');
        my $s = Chandra::Menu->new(items => \@sparse);
        is($s->items->[-1]{label}, 'Second', 'the gaps of a sparse list are passed over');
    };
    like($w->[0], qr/an unknown role is ignored/, '"1menu" is not a standard menu');
    my @more;
    $more[1] = { label => 'After a gap' };
    my $std = Chandra::Menu::_xs_test_standard('help', 0, undef, { items => \@more });
    is($std->{submenu}[1]{label}, 'After a gap', 'a sparse items option too');

    # apps that are not running, in every way
    {
        package Bare::App;
        sub new { my ($class, %h) = @_; bless { %h }, $class }
    }
    for my $case ([ 'an app without _started', Bare::App->new ],
                  [ 'one started without a window', Bare::App->new(_started => 1) ]) {
        my $m = Chandra::Menu->new(app => $case->[1], items => [ { label => 'A', submenu => [] } ]);
        $m->install;
        is($m->is_installed, 0, "$case->[0]: the menu waits");
        $m->_sync;
        $m->remove;
        pass("$case->[0]: sync and remove do nothing");
    }
    my $real = Chandra::App->new(title => 'Not initialised');
    $real->{_started} = 1;
    is($real->menu([ { label => 'A', submenu => [] } ])->is_installed, 0, 'an app that says it started but has no window: the menu waits');
    is(Chandra::Menu::_xs_test_standard('app', 1, Bare::App->new, undef)->{label}, 'Application',
       'the application menu of an app without a window');
    ok(!grep({ $_ eq 'toggledevtools' } @{ roles(Chandra::Menu::_xs_test_standard('view', 0, Bare::App->new, undef)) }),
       'View of an app without a window has no developer tools');

    # an app that is gone
    my $app = Chandra::App->new(title => 'Gone');
    my $menu = $app->menu([ { label => 'A', submenu => [ { label => 'B' } ] } ]);
    $menu->{app} = undef;
    $menu->_sync;
    is($menu->is_installed, 0, 'a menu whose app is gone is not installed');
    $menu->update_item('B', label => 'C');
    is($menu->find('C')->{label}, 'C', 'and can still be changed');

    # $app->menu corners
    my $plain = Chandra::App->new(title => 'Plain');
    is($plain->menu(undef), undef, '$app->menu(undef) on an app without a menu');
    my $own = $plain->menu;
    is($plain->menu($own), $own, '$app->menu($menu) with its own menu');

    # choices that are not handled by the developer tools
    my @got;
    my $m = Chandra::Menu->new(items => [ { label => 'E', submenu => [ { role => 'copy', handler => sub { push @got, 'copy' } } ] } ]);
    my $cb = $m->_make_dispatch_callback;
    $cb->($m->find('Copy')->{id});
    is_deeply(\@got, ['copy'], 'another role with a handler runs it');
    $cb->();
    is_deeply(\@got, ['copy'], 'the code called without an id does nothing');

    # a menu whose handler registry went away gets one again
    delete $m->{_handlers};
    $m->update_item('Copy', label => 'Copy it');
    is(ref $m->{_handlers}, 'HASH', 'update_item files the handlers in a new registry');
}

# ============================================================ menus for windows, without a display
{
    my $fake = bless { title => 'A window' }, 'Chandra::Window';   # no native window (no wid)
    eval { Chandra::Menu->new(window => 'not a window') };
    like($@, qr/window is a Chandra::Window/, 'window is a Chandra::Window');
    eval { Chandra::Menu->new(window => $fake, app => Chandra::App->new(title => 'Both')) };
    like($@, qr/for an app or for a window, not both/, 'not both an app and a window');
    my $menu = Chandra::Menu->new(window => $fake, items => [ { role => 'appMenu' }, { label => 'W', submenu => [] } ]);
    ok(isweak($menu->{window}), 'the menu holds its window weakly');
    is($menu->items->[0]{label}, 'A window', 'the application menu of a window\'s menu has its title') if $mac;
    $menu->install;
    is($fake->{_menu}, $menu, 'install makes it the window\'s menu');
    is($menu->is_installed, 0, 'a window without a native one shows no bar');
    is($fake->_xs_test_menubar_activate(1), 0, 'nothing can be chosen');
    is($fake->_xs_test_menubar_pending, 0, 'nothing waits');
    is($fake->menu, $menu, '$window->menu is that menu');
    is($fake->menu(undef), undef, '$window->menu(undef)');
    ok(!exists $fake->{_menu}, 'takes it away');
    is(Chandra::Menu::_xs_test_standard('app', 1, $fake, undef)->{label}, 'A window', 'a window\'s application menu has its title');
    my $w = warnings_of { Chandra::Menu->new->install };
    like($w->[0], qr/^Chandra::Menu: a menu is installed in an app or a window/, 'a menu for nothing cannot be installed');

    eval { Chandra::Menu->new(window => bless({}, 'Not::A::Window')) };
    like($@, qr/window is a Chandra::Window/, 'an object that is not a window is refused');
    my $none = Chandra::Menu->new(window => undef, app => Chandra::App->new(title => 'Undef window'));
    ok(!exists $none->{window}, 'window => undef is no window');
    eval { $fake->menu(bless {}, 'Not::A::Menu') };
    like($@, qr/takes a list of items, a Chandra::Menu or undef/, '$window->menu with an object that is not a menu');
    is($fake->menu(undef), undef, '$window->menu(undef) on a window without a menu');
    SKIP: {
        skip 'the bars are read back on GTK', 2 unless Chandra::Window->can('_xs_test_menubar_native');
        is($fake->_xs_test_menubar_native, undef, 'a window without a native one has no bar to read');
        is_deeply($fake->_xs_test_menubar_geometry, {}, 'nor a size');
    }
}

# ============================================================ the checks made at install
{
    {
        package Stub::Shortcut;
        sub new { my ($class, %b) = @_; bless { bindings => { %b } }, $class }
    }
    my $items = [ 'junk', { label => 'F', submenu => [
        { label => 'Save', accel => 'ctrl+s' },
        { label => 'Select', role => 'selectall', accel => 'ctrl+a' },
        { label => 'My select', role => 'selectall', accel => 'ctrl+a', handler => sub {} },
        { label => 'Plus', accel => 'ctrl+plus' },
        { label => 'Other', accel => 'ctrl+k' },
        { label => 'Copy it', accel => "$mod+c" },
        { label => 'Not the copy key', accel => "$other_mod+c" },
    ] } ];
    my $app = Bare::App->new(_shortcut => Stub::Shortcut->new('ctrl+s' => {}, 'ctrl+a' => {}, 'ctrl++' => {}));
    my $w = warnings_of { Chandra::Menu::_xs_test_check($app, $items) };
    my @shortcut = grep { /Chandra::Shortcut too/ } @$w;
    is(scalar @shortcut, 3, 'three accelerators are Chandra::Shortcuts too') or diag(join '', @$w);
    like($shortcut[0], qr/^Chandra::Menu: the accelerator ctrl\+s is a Chandra::Shortcut too: the menu takes the key first, so the shortcut does not run \(item "Save"\)/, 'a custom item');
    like($shortcut[1], qr/\(item "My select"\)/, 'an editing role with a handler of its own (it takes the key)');
    like($shortcut[2], qr/accelerator ctrl\+plus .*\(item "Plus"\)/, 'the + key, however it is written');
    my @taken = grep { /takes the key from the page/ } @$w;
    is(scalar @taken, 1, 'and one key is taken from the page') or diag(join '', @$w);
    like($taken[0] // '', qr/^Chandra::Menu: the accelerator \Q$mod\E\+c takes the key from the page, where it edits text \(item "Copy it"\)/,
         'the platform\'s copy key, not the same letter under the other modifier');

    $w = warnings_of { Chandra::Menu::_xs_test_check(Bare::App->new(_shortcut => bless({}, 'Stub::Shortcut')), $items) };
    is(scalar(grep { /Chandra::Shortcut too/ } @$w), 0, 'a Chandra::Shortcut without bindings clashes with nothing');
    $w = warnings_of { Chandra::Menu::_xs_test_check(Bare::App->new, $items) };
    is(scalar @$w, 1, 'nor does an app without shortcuts');
    Chandra::Menu::_xs_test_check('not an app', $items);
    Chandra::Menu::_xs_test_check(Bare::App->new, 'not a list');
    pass('the door wants an app and a list');
}

# ============================================================ a menu that goes
{
    my $app = Chandra::App->new(title => 'Goes');
    my $menu = Chandra::Menu->new(app => $app, items => [ { label => 'A', submenu => [] } ]);
    $menu->install;
    is($app->{_menu}, $menu, 'install makes it the app\'s menu');
    $menu->remove;
    is($menu->{_wanted}, 0, 'remove: not shown');
    is($app->{_menu}, $menu, 'still the app\'s, to install again');
    $menu->install;
    is($menu->{_wanted}, 1, 'install again');
    undef $menu;
    ok($app->{_menu}, 'the app keeps it');
    my $loose = Chandra::Menu->new(app => $app);
    undef $loose;
    pass('a menu that is not the app\'s goes quietly');
}

done_testing;
