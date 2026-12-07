package PXDE::Panel::X11;
use v5.36;
use PXDE::XCB 0.001;
use PXDE::Panel::Geometry;

sub new ($class) {
    my $x = PXDE::XCB->new;
    return bless { x => $x, root => $x->screen->{root}, atoms => {} }, $class;
}

sub geometry ($self, %arg) {
    my %root = $self->{x}->get_geometry($self->{root})->%*;
    return PXDE::Panel::Geometry->calculate(
        width => $root{width}, screen_height => $root{height}, %arg);
}

sub _atom ($self, $name) {
    return $self->{atoms}{$name} //= $self->{x}->intern_atom($name);
}

sub _set32 ($self, $win, $name, $type, @values) {
    my $x = $self->{x};
    $x->change_property($win, $self->_atom($name), $self->_atom($type),
        32, pack('L*', @values));
}

sub configure_dock ($self, $win, $g, $reserve) {
    my $x = $self->{x};
    my %geometry = $x->get_geometry($win)->%*;
    die "Panel window belongs to a different X11 screen\n"
        unless $geometry{root} == $self->{root};
    $self->_set32($win, '_NET_WM_WINDOW_TYPE', 'ATOM',
        $self->_atom('_NET_WM_WINDOW_TYPE_DOCK'));
    # Keep the application's focus when clicking a task button. In particular,
    # the panel must not become _NET_ACTIVE_WINDOW before click-to-minimize.
    $self->_set32($win, 'WM_HINTS', 'WM_HINTS', 1, (0) x 8);
    # Motif decoration hint: decorations explicitly set to zero.
    $self->_set32($win, '_MOTIF_WM_HINTS', '_MOTIF_WM_HINTS', 2, 0, 0, 0, 0);
    # Before the initial map, EWMH state and desktop are properties,
    # not client messages (which are used for already managed windows).
    $self->_set32($win, '_NET_WM_STATE', 'ATOM',
        map { $self->_atom("_NET_WM_STATE_$_") } qw(SKIP_TASKBAR SKIP_PAGER STICKY ABOVE));
    $self->_set32($win, '_NET_WM_DESKTOP', 'CARDINAL', 0xffffffff);
    if ($reserve) {
        $self->_set32($win, '_NET_WM_STRUT_PARTIAL', 'CARDINAL', @{$g->{strut}});
        $self->_set32($win, '_NET_WM_STRUT', 'CARDINAL', @{$g->{strut}}[0..3]);
    } else {
        $x->delete_property($win, $self->_atom($_)) for qw(_NET_WM_STRUT_PARTIAL _NET_WM_STRUT);
    }
    # All writes above are checked. This connection is only for pre-map setup.
    return;
}

sub close ($self) {
    my $x = delete $self->{x};
    $x->close if $x;
}
1;
