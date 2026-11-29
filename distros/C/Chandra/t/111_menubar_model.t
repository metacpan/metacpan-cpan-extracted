#!/usr/bin/env perl
# The native menu bar (0.32) without a window: what choosing an item does on
# this platform, which roles its backend does itself, the low-level
# Chandra->_menubar_set on a window that is not initialised, and the warning
# for an accelerator that takes a key from the page.
#
# t/112_menubar_live.t installs the bar on a live window.
use strict;
use warnings;
use Test::More;
use Chandra;

my $mac = $^O eq 'darwin';
my $mod = $mac ? 'meta' : 'ctrl';
# with shift, in the canonical order: ctrl, shift, alt, meta
my $mod_shift = $mac ? 'shift+meta' : 'ctrl+shift';

sub warnings_of(&) {
    my ($code) = @_;
    my @w;
    local $SIG{__WARN__} = sub { push @w, $_[0] };
    $code->();
    return \@w;
}

# ============================================================ roles
my %edit = map { $_ => 1 } qw(undo redo cut copy paste delete selectall);
{
    my $roles = Chandra::_xs_test_menu_roles();
    for my $r (@$roles) {
        is($r->{edit}, $edit{ $r->{name} } ? 1 : 0,
           "role $r->{name} " . ($edit{ $r->{name} } ? 'is' : 'is not') . ' an editing command');
    }

    my %native;
    if ($mac) {
        %native = map { $_->{name} => 1 } grep { defined $_->{selector} } @$roles;
        $native{$_} = 1 for qw(zoomin zoomout resetzoom);
    } else {
        %native = map { $_ => 1 } qw(quit undo redo cut copy paste pasteandmatchstyle delete selectall
                                     reload forcereload resetzoom zoomin zoomout togglefullscreen
                                     minimize zoom close front);
    }
    for my $r (@$roles) {
        is(Chandra::_xs_test_menu_role_native($r->{name}), $native{ $r->{name} } ? 1 : 0,
           "the backend " . ($native{ $r->{name} } ? 'does' : 'leaves to Perl') . " $r->{name}");
    }
    is(Chandra::_xs_test_menu_role_native('toggledevtools'), 0, 'the developer tools are always Perl\'s');
    is(Chandra::_xs_test_menu_role_native('bogus'), 0, 'an unknown role is not done natively');
}

# ============================================================ choosing an item
{
    my $items = [
        { label => 'File', submenu => [
            { label => 'Open', handler => sub {} },                 # 2
            { separator => 1 },
            { role => 'copy' },                                      # 3
            { role => 'paste', handler => sub {} },                  # 4
            { role => 'toggledevtools' },                            # 5
            { role => 'about' },                                     # 6
            { label => 'Off', disabled => 1, handler => sub {} },    # 7
            { label => 'Deeper', submenu => [ { label => 'Inner' } ] },   # 8, 9
            { label => 'Plain' },                                    # 10
        ] },                                                         # 1
    ];
    my $do = sub { Chandra::_xs_test_menu_activate($items, $_[0]) };
    is_deeply($do->(2), [1, 2], 'a custom item is reported with its id');
    is_deeply($do->(3), [2, 0], 'a role the backend does, without a handler, is done natively');
    is_deeply($do->(4), [1, 4], 'a role with a handler is reported instead');
    is_deeply($do->(5), [1, 5], 'a role the backend does not do is reported');
    is_deeply($do->(6), $mac ? [2, 0] : [1, 6], 'About is AppKit\'s on macOS, Perl\'s elsewhere');
    is_deeply($do->(7), [0, 0], 'a disabled item does nothing');
    is_deeply($do->(1), [0, 0], 'a submenu does nothing');
    is_deeply($do->(8), [0, 0], 'nor does one further down');
    is_deeply($do->(9), [1, 9], 'an item in a nested submenu is found');
    is_deeply($do->(10), [1, 10], 'an item without a handler is reported all the same');
    is_deeply($do->(42), [0, 0], 'an unknown id does nothing');
    is_deeply($do->(0), [0, 0], 'nor does 0, the id of a separator');
    is_deeply($do->(-1), [0, 0], 'nor a negative one');
    is_deeply(Chandra::_xs_test_menu_activate([], 1), [0, 0], 'an empty menu has nothing to choose');
}

# ============================================================ the C tree the backends get
{
    my $c = Chandra::_xs_test_menu_build(Chandra::_xs_test_menu_normalize([
        { label => 'Code', handler => sub {} },
        { label => 'None' },
        { role => 'zoomin' },
        { label => 'Bigger', accel => 'mod+plus' },
    ]));
    is($c->[0]{has_handler}, 1, 'an item with a handler says so');
    is($c->[1]{has_handler}, 0, 'one without does not');
    is($c->[2]{accel_key}, '+', 'Zoom In has its accelerator, the + key');
    is($c->[3]{accel_key}, '+', 'so does an item given mod+plus');
    is($c->[3]{accel_mods}, $mac ? 8 : 1, 'with the platform\'s modifier');
    my $n = Chandra::_xs_test_menu_normalize([ { label => 'Bigger', accel => 'mod+plus' } ]);
    is($n->[0]{accel}, "$mod+plus", 'the canonical form of the + key is "plus", so it parses again');
    ok(Chandra::_xs_test_accel($n->[0]{accel})->{ok}, 'and it does');
}

# ============================================================ no window
{
    my $wv = Chandra->new(title => 'No window');
    my @got;
    my $items;
    my $w = warnings_of { $items = $wv->_menubar_set([ { label => 'File', submenu => [ { label => 'Open' } ] } ], sub { push @got, $_[0] }) };
    is($items, undef, 'without a window there is no menu bar');
    is_deeply($w, [], 'and no warning');
    is($wv->_menubar_active, 0, 'it is not active');
    is($wv->_xs_test_menubar_tree, undef, 'no tree is kept');
    is($wv->_xs_test_menubar_tree(1), undef, 'and none waits');
    is($wv->_xs_test_menubar_pending, 0, 'no change waits');
    is($wv->_xs_test_menubar_activate(2), 0, 'nothing can be chosen');
    $wv->_menubar_remove;
    is($wv->_menubar_active, 0, 'removing it does nothing');

    $wv->_xs_test_menubar_cb(7);
    is_deeply(\@got, [7], 'the callback given is kept, and called with the id');
    $wv->_menubar_set([], 'not code');
    $wv->_xs_test_menubar_cb(8);
    is_deeply(\@got, [7, 8], 'a callback that is not code keeps the one given before');
    $wv->_menubar_set([], sub { push @got, "new $_[0]" });
    $wv->_xs_test_menubar_cb(9);
    is_deeply(\@got, [7, 8, 'new 9'], 'a new code reference replaces it');

    $wv->_menubar_set([], sub { die "menu bar boom\n" });
    $@ = '';
    $w = warnings_of { $wv->_xs_test_menubar_cb(1) };
    like($w->[0], qr/^Chandra: the menu bar callback died: menu bar boom/, 'a callback that dies is reported');
    is($@, '', 'and $@ is cleared');

    $w = warnings_of { $wv->_menubar_set('not a list') };
    like($w->[0], qr/^Chandra: menu items are an array reference/, 'items that are not a list are said to be');

    my $fresh = Chandra->new(title => 'Never given one');
    $fresh->_xs_test_menubar_cb(1);
    pass('a window that was never given a callback ignores a choice');

    # the callback goes with the window
    my $gone = 0;
    {
        package Guard; sub new { bless {}, shift } sub DESTROY { $gone++ }
    }
    {
        my $other = Chandra->new(title => 'Goes');
        {
            my $guard = Guard->new;
            $other->_menubar_set([], sub { $guard });
        }
        is($gone, 0, 'the window holds its callback');
        undef $other;
    }
    is($gone, 1, 'and lets go of it when it goes');
}

# ============================================================ keys taken from the page
{
    my $wv = Chandra->new(title => 'Warnings');
    my $w = warnings_of {
        $wv->_menubar_set([
            { label => 'Copy Link', accel => 'mod+c' },
            { label => 'Edit', submenu => [
                { label => 'My Paste', accel => 'mod+v' },
                { label => 'My Redo', accel => 'mod+shift+z' },
                { role => 'copy' },
                { role => 'selectall', handler => sub {} },
                { label => 'Fine', accel => 'mod+shift+c' },
                { label => 'Also fine', accel => 'ctrl+alt+x' },
                { label => 'Function', accel => 'mod+f1' },
                { label => 'Save', accel => 'mod+s' },
            ] },
            { label => 'Select', accel => 'mod+a' },
            { label => 'Undo mine', accel => 'mod+z' },
            { label => 'Cut mine', accel => 'mod+x' },
        ]);
    };
    my @want = (
        qr/^Chandra: the accelerator $mod\+c takes the key from the page, where it edits text \(item "Copy Link"\)/,
        qr/^Chandra: the accelerator $mod\+v takes the key from the page, where it edits text \(item "My Paste"\)/,
        qr/^Chandra: the accelerator \Q$mod_shift\E\+z takes the key from the page, where it edits text \(item "My Redo"\)/,
        qr/\(item "Select"\)/,
        qr/\(item "Undo mine"\)/,
        qr/\(item "Cut mine"\)/,
    );
    is(scalar @$w, scalar @want, 'an accelerator that edits text in the page is warned about, once each')
        or diag(join '', @$w);
    like($w->[$_], $want[$_], "warning $_") for 0 .. $#want;

    # the check itself, on a list as it comes: what is not an item, and an
    # accelerator that does not parse, are passed over
    $w = warnings_of {
        Chandra::_xs_test_menubar_warn_taken([ 'junk', undef, { label => 'Bad', accel => 'ctrl++' },
                                               { label => 'Taken', accel => "$mod+c" } ]);
        Chandra::_xs_test_menubar_warn_taken('not a list');
    };
    is(scalar @$w, 1, 'the check passes over what is not an item or not an accelerator');
    like($w->[0], qr/\(item "Taken"\)/, 'and still finds the rest');
}

done_testing;
