package Chandra::Tray;

use strict;
use warnings;

our $VERSION = '0.32';

use Chandra;
use Cpanel::JSON::XS ();

# All methods now in XS via Chandra's XSLoader (xs/tray.xs)

1;

__END__

=head1 NAME

Chandra::Tray - System tray icon with context menu

=head1 SYNOPSIS

    use Chandra::Tray;

    my $tray = Chandra::Tray->new(
        app     => $app,
        icon    => '/path/to/icon.png',
        tooltip => 'My App',
    );

    $tray->add_item('Show Window' => sub { $app->show });
    $tray->add_separator;
    $tray->add_item('Quit' => sub { $app->terminate });
    $tray->show;

=head1 DESCRIPTION

Creates a native system tray icon with a context menu.  Uses
C<NSStatusBar> on macOS, C<GtkStatusIcon> on Linux, and
C<Shell_NotifyIcon> on Windows.

=head1 CONSTRUCTOR

=head2 new(%args)

    my $tray = Chandra::Tray->new(
        app     => $app,       # Chandra::App instance (required for show)
        icon    => 'icon.png', # path to icon file
        tooltip => 'My App',   # hover tooltip
    );

=head1 METHODS

=head2 add_item($label, \&handler)

=head2 add_item(\%item)

Add a menu item.  Returns C<$self> for chaining.  The second form takes an
item hash (see L</ITEMS>), for a checkbox or radio item for instance:

    $tray->add_item({ label => 'Start at login', type => 'checkbox',
                      checked => 1, handler => sub { ... } });

=head2 add_separator()

Add a menu separator.  Returns C<$self>.

=head2 add_submenu($label, \@items)

Add a submenu of items (hashes, see L</ITEMS>), which may have submenus of
their own.  A second argument that is not an array reference is ignored.
Returns C<$self>.

=head2 set_icon($path)

Change the tray icon.  Returns C<$self>.

=head2 set_tooltip($text)

Change the tooltip.  Returns C<$self>.

=head2 update_item($key, %changes)

Change an item.  C<$key> is the item's id, its C<name>, its label, or a path
of labels to an item in a submenu (C<'Theme/Dark'>).  The changes are item
keys (L</ITEMS>): C<label>, C<disabled>, C<checked>, C<handler>, C<type> and
so on.  A handler that is not a code reference is refused with a warning.
Returns C<$self>.

=head2 on_click(\&handler)

Set a handler for a click on the tray icon itself (GTK: the left button).
It is called with the tray, and is looked up when the click comes, so it can
be set or changed after C<show>.

=head2 show()

Display the tray icon.  Requires C<app> to be set.  Before the app runs the
tray waits, and C<run> shows it.

=head2 remove()

Remove the tray icon.  A tray that goes away while it is shown removes its
icon too.

=head2 is_active()

Returns true if the tray icon is currently displayed.

=head2 items()

Returns an arrayref of the current menu items (see L</ITEMS>).

=head2 item_count()

Returns the number of menu items.

=head1 ITEMS

The items are those of Chandra's menus:

    { label    => 'Open',           # the text
      handler  => sub { ... },      # what a click runs (action is another name)
      type     => 'checkbox',       # normal, checkbox, radio, separator or submenu
      checked  => 1,                # a checkbox's or radio item's state
      group    => 'theme',          # radio items of a group exclude each other
      disabled => 1,                # greyed out (or enabled => 0)
      name     => 'open',           # a name to find it by
      submenu  => [ ... ],          # a submenu's items (items is another name)
    }

C<< separator => 1 >> and C<< checkable => 1 >> are other ways to give the
type. Every item but a separator gets an id.

A handler is called with the item and the tray:

    $tray->add_item({ label => 'Mute', type => 'checkbox',
                      handler => sub { my ($item, $tray) = @_;
                                       set_mute($item->{checked}) } });

A checkbox has already changed state when its handler runs; a radio item is
checked and the others of its group (radio items with the same C<group>, or
without one in the same submenu) are unchecked. A handler that dies is
reported as a warning and to the L<Chandra::Error> handlers, and the tray goes
on. A handler may change the tray: the native menu catches up once the click
is over.

=head1 CHANGES IN 0.32

Before 0.32 the native menu was built from a JSON string that lost most of the
menu on the way: separators were shown as empty items, the disabled and
checked flags and every submenu's items never arrived, labels with a quote
were cut short and escapes were shown as written, and a menu stopped at 64
items. A handler that died unwound through the toolkit. The items now go to
the native menu as they are, with no limit, and handlers are called with the
item and the tray (they were called with nothing).

=head1 SEE ALSO

L<Chandra::App>, L<Chandra::Dialog>

=cut
