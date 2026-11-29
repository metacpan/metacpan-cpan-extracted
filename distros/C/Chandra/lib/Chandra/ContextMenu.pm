package Chandra::ContextMenu;

use strict;
use warnings;

use Chandra ();

our $VERSION = '0.32';

1;

__END__

=head1 NAME

Chandra::ContextMenu - Context menus for Chandra applications

=head1 SYNOPSIS

    use Chandra::App;

    my $app = Chandra::App->new(title => 'My App');

    # Quick static context menu
    $app->context_menu('#editor', [
        { label => 'Cut',   action => sub { cut() },   shortcut => 'Ctrl+X' },
        { label => 'Copy',  action => sub { copy() },  shortcut => 'Ctrl+C' },
        { label => 'Paste', action => sub { paste() }, shortcut => 'Ctrl+V' },
        { separator => 1 },
        { label => 'Select All', action => sub { select_all() }, shortcut => 'Ctrl+A' },
    ]);

    # Dynamic context menu (items generated per right-click)
    $app->context_menu('.file-item', sub {
        my ($target) = @_;
        return [
            { label => "Open",   action => sub { open_file($target) } },
            { label => 'Rename', action => sub { rename_file($target) } },
            { label => 'Delete', action => sub { delete_file($target) } },
        ];
    });

    # Advanced usage via instance
    my $menu = $app->context_menu_instance;
    $menu->attach_global;
    $menu->add_item({ label => 'About', action => sub { show_about() } });

    $app->run;

=head1 DESCRIPTION

Chandra::ContextMenu provides HTML-based right-click context menus for
Chandra applications. Menus support nested submenus, separators, disabled
items, checkable items, icons, and keyboard shortcut hints.

Menus can be attached to specific CSS selectors or globally to the
entire document. Items can be static (defined at creation) or dynamic
(generated per right-click via a callback).

=head1 METHODS

=head2 new

    my $menu = Chandra::ContextMenu->new(
        app   => $app,
        items => \@items,
    );

Create a new context menu. C<items> is an arrayref of item hashrefs.

=head2 attach

    $menu->attach('#selector');
    $menu->attach('.class', sub { my ($target) = @_; return \@items });

Attach the menu to elements matching the CSS selector. An optional
coderef generates items dynamically on each right-click. It is called with
a hash describing the element the selector matched (the element itself, even
when the click was on something inside it): C<id>, C<class>, C<tag> and
C<sel>, the selector. Give elements an C<id> to tell them apart.

=head2 detach

    $menu->detach('#selector');

Remove the menu from a selector.

=head2 attach_global

    $menu->attach_global;
    $menu->attach_global(sub { ... });

Attach the menu to the entire document.

=head2 detach_global

    $menu->detach_global;

Remove the global attachment.

=head2 show_at

    $menu->show_at($x, $y);

Show the menu's items at the given page coordinates.

=head2 set_item

    $menu->set_item('Delete', disabled => 0);
    $menu->set_item('View/Grid', checked => 1);

Change an item. It is found by its label, its C<name>, its id, or a path of
labels into submenus (C<'View/Grid'>); the first match is changed. The
changes are item keys (L</ITEM FORMAT>). The page is given the items afresh
each time it shows the menu, so a change shows on the next right-click.

=head2 add_item

    $menu->add_item({ label => 'New', action => sub { ... } });

Append an item to the menu.

=head2 remove_item

    $menu->remove_item('New');

Remove an item, found as C<set_item> finds it, with its submenu.

=head2 items

    my $items = $menu->items;

Return the items arrayref. The items are in the form Chandra's menus share
(L</ITEM FORMAT>).

=head2 attachments

    my @sels = $menu->attachments;

Return the list of attached selectors.

=head2 enable / disable / is_enabled

    $menu->disable;
    $menu->enable;
    my $on = $menu->is_enabled;

Toggle or query the enabled state.

=head1 ITEM FORMAT

Each item is a hashref with these keys:

    { label     => 'Cut',           # Display text
      action    => sub { ... },     # Click handler (handler is another name)
      shortcut  => 'Ctrl+X',        # Shortcut hint (display only)
      accel     => 'mod+x',         # An accelerator, shown as this platform writes it
      icon      => "\x{1f4cb}",     # Emoji or text icon
      disabled  => 1,               # Greyed out (or enabled => 0)
      checkable => 1,               # Toggle item (or type => 'checkbox')
      type      => 'radio',         # normal, checkbox, radio, separator or submenu
      group     => 'theme',         # radio items of a group exclude each other
      checked   => 1,               # A checkbox's or radio item's state
      name      => 'cut',           # A name to find it by
      separator => 1,               # Separator line (no other keys needed)
      submenu   => [ ... ],         # Nested items
    }

These are the items of Chandra's menus, shared with L<Chandra::Tray>. Every
item but a separator gets an id. C<items> returns them in their shared form:
the handler under C<handler>, a checkable item as C<< type => 'checkbox' >>
and its id under C<id>.

An action is called with the item's new state when the item is a checkbox or
a radio item (a checkbox is toggled, a radio item is checked and the rest of
its group unchecked), and with nothing otherwise. An action that dies is
reported as a warning and to the L<Chandra::Error> handlers.

=head1 CHANGES IN 0.32

The page used to get the items as JavaScript written by hand: a label with a
single quote broke the menu's script, and one could inject script. It now
gets them as JSON, with anything beyond ASCII escaped. Each right-click
registered a dynamic menu's actions afresh and kept them all; a dynamic
menu's items now live until the next right-click. C<< $app->context_menu >>
registered every action twice. A checkable item in a submenu never recorded
its state. C<show_at> stored the coordinates and showed nothing. C<items>
returns the items in the shared form: C<handler> (was C<action>),
C<< type => 'checkbox' >> (was C<< checkable => 1 >>) and C<id> (was C<_id>);
the old names are still taken when items are given.

=head1 SEE ALSO

L<Chandra::App>, L<Chandra::Shortcut>

=cut
