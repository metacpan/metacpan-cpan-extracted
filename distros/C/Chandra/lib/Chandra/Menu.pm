package Chandra::Menu;

use strict;
use warnings;

our $VERSION = '0.32';

use Chandra;

# All methods are in XS (xs/menu.xs, include/chandra/chandra_app_menu.h)

1;

__END__

=encoding utf8

=head1 NAME

Chandra::Menu - A native menu bar for a Chandra app

=head1 SYNOPSIS

    use utf8;
    use Chandra::App;

    my $app  = Chandra::App->new(title => 'Editor');
    my $menu = $app->menu;                 # shown when the app runs

    $menu->add_standard('app');            # macOS only, ignored elsewhere
    $menu->add_menu(File => [
        { label => 'New',     accel => 'mod+n', handler => \&new_file, name => 'new' },
        { label => 'Open…',   accel => 'mod+o', handler => \&open_file },
        { separator => 1 },
        { role => 'quit' },                # Cmd+Q / Ctrl+Q, ends run() like the close button
    ]);
    $menu->add_standard('edit');           # undo, redo, cut, copy, paste, select all
    $menu->add_standard('view');           # reload, zoom, full screen (and dev tools when debugging)
    $menu->add_menu(Tools => [
        { label => 'Word wrap', type => 'checkbox', checked => 1,
          handler => sub { my ($item, $menu) = @_; wrap($item->{checked}) } },
        { label => 'Theme', submenu => [
            { label => 'Light', type => 'radio', group => 'theme', checked => 1, handler => \&light },
            { label => 'Dark',  type => 'radio', group => 'theme', handler => \&dark },
        ] },
    ]);
    $menu->add_standard('window');

    $menu->update_item('new', disabled => 1);    # by name, id, label or 'File/New'
    $menu->on_activate(sub { my ($item) = @_ }); # items without a handler

    $app->run;

    # or all at once
    $app->menu([
        { role => 'appMenu' },
        { label => 'File', submenu => [ { label => 'Save', accel => 'mod+s', handler => \&save } ] },
        { role => 'editMenu' },
    ]);

=head1 DESCRIPTION

A Chandra::Menu is the menu bar of an app's main window: an C<NSMenu> that is
the application's main menu on macOS, a C<GtkMenuBar> above the page on Linux,
and the window's menu on Windows. Its items are the items L<Chandra::Tray> and
L<Chandra::ContextMenu> take (see L</ITEMS>): labels, accelerators, separators,
checkboxes, radio groups, submenus, disabled items and standard I<roles>. Every
item runs a Perl handler, or the menu's C<on_activate>, or, for a role, does
what the platform does.

The menu can be built before the app runs and changed at any time, including
from inside a handler: the native bar follows. The bar is rebuilt when the
event loop next turns, not under the item that was chosen.

=head1 CONSTRUCTOR

=head2 new(app => $app, items => \@items, on_activate => \&code)

=head2 new(window => $window, items => \@items, on_activate => \&code)

    my $menu = Chandra::Menu->new(app => $app, items => [ ... ]);
    $menu->install;

C<items> are the menus of the bar (items with a C<submenu>). A menu is for an
app (its main window) or for a L<Chandra::Window>, not both. Most code does
not call C<new>: C<< $app->menu >> and C<< $window->menu >> make the menu and
install it. The menu holds its app or window weakly; the app or window holds
the menu it shows.

=head1 METHODS

Every method but C<find>, C<items> and C<is_installed> returns the menu, so
calls can be chained.

=head2 add_menu($label, \@items, %item)

A menu at the end of the bar. C<%item> adds keys to the menu's own item, a
C<name> for instance.

=head2 add_standard($which, %opts)

A standard menu at the end of the bar:

=over

=item app

About, Hide, Hide Others, Show All, Quit. macOS only: elsewhere it adds nothing.

=item file

Close Window on macOS, Quit elsewhere.

=item edit

Undo, Redo, Cut, Copy, Paste, Paste and Match Style (macOS), Delete, Select All.

=item view

Reload, Force Reload, Toggle Developer Tools (when the app debugs or has its
developer tools), Actual Size, Zoom In, Zoom Out, Toggle Full Screen.

=item window

Minimize, Zoom, and Bring All to Front on macOS or Close Window elsewhere.

=item help

Empty but for what C<items> adds; About when asked for outside macOS.

=back

Options: C<label> (the menu's title), C<name> (the menu's name, C<$which> by
default), C<items> (items added at the end), and any role by name: a code
reference is the item's handler (it runs instead of what the platform does), a
false value leaves the item out, a true one keeps it (and adds
C<toggledevtools>, or C<about> to Help outside macOS).

    $menu->add_standard('edit', delete => 0, paste => sub { paste_special() });
    $menu->add_standard('help', items => [ { label => 'Manual', handler => \&manual } ]);

Each item of a standard menu is named after its role, so
C<< $menu->update_item('copy', disabled => 1) >> finds it.

In a list of items, C<< { role => 'editMenu' } >> (also C<appMenu>,
C<fileMenu>, C<viewMenu>, C<windowMenu>, C<helpMenu>, in any case) is the
standard menu, with the hash's other keys as its options.

=head2 add_item($menu, \%item)

=head2 add_item($menu, $label, \&handler)

An item at the end of a menu, found by id, name, label or a path of labels
(C<'File/Recent'>). With C<$menu> undef or empty the item goes on the bar.

=head2 add_separator($menu)

=head2 update_item($key, key => value, ...)

Changes an item: its label, C<disabled>/C<enabled>, C<checked>, C<accel>,
C<handler>, C<submenu> and so on. C<$key> is an id, a name, a label or a path.

=head2 remove_item($key)

=head2 remove_menu($key)

Removes an item, with its submenu.

=head2 find($key)

The item, in its canonical form (see L</ITEMS>), or undef. Read it; change it
with C<update_item>.

=head2 items

The menus of the bar, as a new list.

=head2 on_activate(\&code)

Runs, with C<($item, $menu)>, for a chosen item without a handler of its own.

=head2 install

Makes this the menu of its app or window: an app's shows while the app runs
(from C<run>, or C<init> for an app driven by hand), a window's at once, and a
menu the app or window showed before goes. A menu without items shows no bar.

=head2 remove

Takes the bar away. C<install> shows it again.

=head2 is_installed

Whether the window's bar shows this menu.

=head1 ITEMS

An item is a hash:

    label     the text
    handler   a code reference, called with ($item, $menu)   (alias: action)
    accel     an accelerator, "mod+s", "ctrl+shift+z", "f5"  (alias: accelerator)
    type      normal, checkbox, radio, separator or submenu  (usually implied)
    checked   for a checkbox or radio item
    disabled  1 for an item that cannot be chosen            (or enabled => 0)
    group     the radio group; without one, a submenu's radio items are one group
    submenu   a list of items                                (alias: items)
    role      a standard item (below)
    name      a name to find the item by
    separator 1 for a separator

C<mod> is Command on macOS and Control elsewhere. A checkbox changes state
before its handler runs, and a radio item unchecks the others of its group.

Labels are Perl character strings: write non-ASCII labels in a file with
C<use utf8>, or they show as Latin-1.

=head2 Roles

Roles have a label and an accelerator by default, and do what the platform does
unless the item has a handler:

    about hide hideothers unhide quit                         (app)
    undo redo cut copy paste pasteandmatchstyle delete selectall   (edit)
    reload forcereload toggledevtools resetzoom zoomin zoomout togglefullscreen   (view)
    minimize zoom close front                                 (window)

C<quit> ends the event loop as the close button does, so C<run> returns and
C<on_close> runs. C<toggledevtools> without a handler toggles the app's
L<Chandra::DevTools>. About, Hide, Hide Others and Show All only do something
on macOS; elsewhere they run their handler or C<on_activate>.

On Linux and Windows the editing roles (undo, redo, cut, copy, paste, delete,
select all) show their accelerator but leave the key to the page, so text
fields keep it. An item without a role whose accelerator is one of those keys
takes it from the page; Chandra::Menu warns about that when the menu is
installed, and about an accelerator that L<Chandra::Shortcut> binds too (the
menu takes the key first, so the shortcut never runs).

=head1 PLATFORMS

On macOS the bar is the application's: the first menu is the application menu
when it has one of its roles (about, hide, hideothers, unhide, quit); otherwise
the default one comes first. A bar without editing roles gets the default Edit
menu, less any key equivalent the bar uses itself, so Cmd+C and Cmd+V keep
working. Menus titled C<Window> and C<Help> become the Window and Help menus.

On Linux the window grows by the bar's height, so the page keeps its size. On
Windows the window keeps its client size the same way.

A child window (L<Chandra::Window>) has a bar of its own through
C<< $window->menu >>. On macOS NSApp's main menu is the key window's bar: a
child window's while it is key, else the main window's, else the default menu.
Roles act on the window they are chosen in; Quit ends the app's event loop.
Toggle Developer Tools without a handler runs C<on_activate> in a window's
menu (the developer tools are the main window's). Chandra::Shortcut clashes
are checked for an app's menu only, since shortcuts are the main page's.

=head1 SEE ALSO

L<Chandra::App>, L<Chandra::Tray>, L<Chandra::ContextMenu>, L<Chandra::Shortcut>

=cut
