package PXDE::Panel;
use v5.36;
use Carp qw(croak);
use PXDE::Panel::Geometry;
use PXDE::Panel::View;

our $VERSION = '0.01';

sub new ($class, %arg) {
    my %opt = (edge => 'bottom', height => 36, reserve => 1, service => 0, %arg);
    croak 'Unknown panel option' if grep { !/\A(?:edge|height|reserve|service)\z/ } keys %opt;
    croak 'Edge must be top or bottom' unless $opt{edge} eq 'top' || $opt{edge} eq 'bottom';
    croak 'Height must be a positive integer' unless $opt{height} =~ /\A[1-9][0-9]*\z/;
    return bless \%opt, $class;
}

sub run ($self) {
    croak 'An X11 DISPLAY is required' unless $ENV{DISPLAY};
    # SDL must create an X11 window, including in a mixed session.
    local $ENV{SDL_VIDEO_DRIVER} = 'x11';
    require RmlUi;
    RmlUi->VERSION('0.05');
    die "RmlUi with in-memory image support is required\n"
        unless RmlUi->can('set_image_rgba') && RmlUi->can('remove_image');
    require Linux::Event::Loop;
    require Linux::Event::Kernel::Timer;
    require PXDE::Panel::X11;
    my $desktop_class;
    if ($self->{service}) {
        require PXDE::Panel::Remote;
        $desktop_class='PXDE::Panel::Remote';
    } else {
        require PXDE::X11::Client;
        PXDE::X11::Client->VERSION('0.002');
        $desktop_class='PXDE::X11::Client';
    }
    my ($dock, $ctx, $loop, $frame, $clock, $desktop);
    my ($state, $view);
    my $status = 'Connecting to desktop...';
    my $closing = 0;
    my $dirty = 0;
    my $quit = 0;
    local $SIG{INT} = local $SIG{TERM} = sub { $quit = 1 };
    my $ok = eval {
        $dock = PXDE::Panel::X11->new;
        my $g = $dock->geometry(edge => $self->{edge}, height => $self->{height});
        $ctx = RmlUi::open_window(title => 'PXDE Panel',
            width => $g->{width}, height => $g->{height},
            x => $g->{x}, y => $g->{y},
            resizable => 0, borderless => 1, hidden => 1);
        my $window = $ctx->window or die "No native RmlUi window\n";
        my $native = $window->native_handle;
        die "RmlUi did not provide an X11 window ID\n"
            unless $native->{platform} eq 'x11' && $native->{window};
        $dock->configure_dock($native->{window}, $g, $self->{reserve});
        $dock->close;
        # No direct XCB connection remains when the application loop starts.
        my $doc = $ctx->load_document_from_string(PXDE::Panel::View->document)
            or die "Cannot load panel document\n";
        $view = PXDE::Panel::View->new(document => $doc,
            register_image => sub (@args) { RmlUi::set_image_rgba(@args) },
            remove_image => sub ($name) { RmlUi::remove_image($name) },
            on_action => sub ($method, @args) {
                return unless $desktop && $desktop->state eq 'ready';
                # Stale window IDs and WM rejection are reported asynchronously.
                eval { $desktop->$method(@args); 1 }
                    or warn "Desktop request failed: $@";
            });
        $view->render(undef, $status);
        my $label = $doc->get_element_by_id('clock') or die "Missing clock element\n";
        my $last;
        my $update_clock = sub {
            my $text = PXDE::Panel::View->clock_text;
            if (!defined($last) || $last ne $text) {
                $label->set_inner_rml($text);
                $last = $text;
            }
        };
        $update_clock->();
        $doc->show;
        $ctx->update or die "RmlUi update failed\n";
        $window->show;
        $ctx->render or die "RmlUi render failed\n";

        $loop = Linux::Event::Loop->new;
        $desktop = $desktop_class->new(loop => $loop,
            on_change => sub ($client, $snapshot) { $state = $snapshot; $dirty = 1 },
            on_result => sub ($client, $result) {
                warn "Desktop request $result->{id}: $result->{error}\n"
                    if !$closing && $result->{status} ne 'sent';
            },
            on_error => sub ($client, $error) {
                $state = undef;
                $status = 'Desktop unavailable';
                $dirty = 1;
                warn $error unless $closing;
            });
        # SDL's bundled backend has no pollable event fd at present.
        # Keep this temporary UI pump separate from widget timers.
        $frame = Linux::Event::Kernel::Timer->new(loop => $loop, every => 0.05,
            on_timer => sub ($timer) {
                # Apply snapshots before accepting clicks, outside RmlUi callbacks.
                if ($dirty) {
                    $view->render($state, $status);
                    $dirty = 0;
                }
                if ($quit || !$ctx->process_events(0)) {
                    $loop->stop;
                    return;
                }
                $ctx->update or die "RmlUi update failed\n";
                $ctx->render or die "RmlUi render failed\n";
            });
        $clock = Linux::Event::Kernel::Timer->new(loop => $loop, every => 1,
            on_timer => sub ($timer) { $update_clock->() });
        $loop->run;
        1;
    };
    my $error = $@;
    $frame->cancel if $frame;
    $clock->cancel if $clock;
    $closing = 1;
    my $clean = eval {
        $self->_close_desktop($desktop, $loop) if $desktop;
        $dock->close if $dock;
        1;
    };
    my $cleanup_error = $@;
    RmlUi::shutdown();
    die $error unless $ok;
    die $cleanup_error unless $clean;
    return;
}
# Keep driving the loop after close: the client owns timeout escalation and reaping.
sub _close_desktop ($self, $desktop, $loop) {
    $desktop->close;
    $loop->run_for(0.05) until $desktop->is_reaped;
}
1;

__END__

=head1 NAME

PXDE::Panel - X11 desktop panel for PXDE

=head1 SYNOPSIS

    use PXDE::Panel;

    PXDE::Panel->new(
        edge    => 'bottom',
        height  => 36,
        reserve => 1,
        service => 1,
    )->run;

=head1 DESCRIPTION

The panel shows open application windows, workspaces, application icons
and a clock. Click a task to switch to its window, minimize it, or bring
it back. Click a workspace name to switch workspaces.

You need Linux, X11, Perl 5.36 or newer, Linux::Event, RmlUi,
PXDE::XCB and PXDE::X11. The shared service mode also needs PXDE::Service.

=head1 METHODS

=head2 new(%options)

Make a panel without opening its window. C<edge> is C<top> or C<bottom>
(default C<bottom>). C<height> is the height in pixels (default 36).
Set C<reserve> to 0 to leave the desktop's usable area unchanged.
It defaults to 1, which asks the window manager to reserve space.

Set C<service> to 1 to use the running shared PXDE service instead of
a private X11 worker. The default is 0.

=head2 run

Open the panel and run its event loop until it closes. The call returns
after cleanup. It may throw an error if startup or rendering fails.
Use Ctrl+C or SIGTERM to close the panel. Service mode leaves the shared
service running.

=head1 COMMAND LINE

    pxde-panel --service
    pxde-panel --edge top --height 36 --no-reserve

Use C<--help> to see the available options. When testing inside another
desktop, choose a free edge and use C<--no-reserve> first.

=head1 LIMITS

The panel spans one X root screen. It does not yet provide a system tray,
launcher button, settings editor or live screen resizing. If the service
fails, desktop controls are disabled and the clock remains visible.
Restart the panel to reconnect.

=head1 LICENSE

MIT. See the LICENSE file.

=cut
