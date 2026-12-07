package RmlUi::Application;

use strict;
use warnings;

our $VERSION = '0.06';
use Carp qw(croak);

sub new {
    my ($class, @options) = @_;
    require RmlUi;
    my $context = RmlUi::open_window(@options);
    return bless {
        context => $context,
        token   => RmlUi::_window_token(),
        quit    => 0,
        running => 0,
        closing => 0,
    }, $class;
}

# A window token belongs to a single initialization, even if the caller
# closes its context or creates another context through the lower-level API.
sub _owns_window {
    my ($self) = @_;
    my $token = RmlUi::_window_token();
    return defined $self->{token} && defined $token &&
        $self->{token} == $token && RmlUi::is_initialized();
}

sub context {
    my ($self) = @_;
    croak "RmlUi application is closed" unless $self->_owns_window &&
        $self->{context} && $self->{context}->is_valid;
    return $self->{context};
}

sub window {
    my ($self) = @_;
    return $self->context->window;
}

sub load_document {
    my ($self, @args) = @_;
    my $document = $self->context->load_document(@args)
        or croak "Cannot load RmlUi document";
    return $document;
}

sub load_document_from_string {
    my ($self, @args) = @_;
    my $document = $self->context->load_document_from_string(@args)
        or croak "Cannot load RmlUi document";
    return $document;
}

sub quit {
    $_[0]->{quit} = 1;
    return;
}

sub run {
    my ($self, $wait) = @_;
    croak "RmlUi application is already running" if $self->{running};
    croak "Cannot run an application from a native callback" if $RmlUi::_native_depth ||
        $RmlUi::_in_event || $RmlUi::_host_callback;
    croak "RmlUi application is closed" unless $self->_owns_window;
    $wait = 1000 unless defined $wait;
    croak "Event wait must be a nonnegative integer in milliseconds"
        if @_ > 2 || ref($wait) || $wait !~ /\A[0-9]+\z/ || $wait > 2147483647;

    my ($ok, $error);
    {
        local $self->{running} = 1;
        local $@;
        $ok = eval {
            my $context = $self->context;
            while (!$self->{quit}) {
                $context->update or die "RmlUi update failed\n";
                last if $self->{quit};
                $context->render or die "RmlUi render failed\n";
                last if $self->{quit};
                last unless $context->process_events($wait);
            }
            1;
        };
        $error = $@ unless $ok;
    }
    my ($closed, $close_error);
    {
        local $@;
        $closed = eval { $self->close; 1 };
        $close_error = $@ unless $closed;
    }
    die $error unless $ok;
    die $close_error unless $closed;
    return;
}

sub close {
    my ($self) = @_;
    croak "Use quit while the application is running" if $self->{running};
    croak "Cannot close an application from a native callback" if $RmlUi::_native_depth ||
        $RmlUi::_in_event || $RmlUi::_host_callback;
    croak "RmlUi application is already closing" if $self->{closing};
    local $self->{closing} = 1;
    # Never shut down a later application through an old object.
    if ($self->_owns_window) {
        RmlUi::shutdown();
    }
    $self->{context} = undef;
    $self->{token} = undef;
    $self->{quit} = 1;
    return;
}

sub CLONE_SKIP { 1 }

1;

__END__

=head1 NAME

RmlUi::Application - Convenient native desktop application lifecycle

=head1 SYNOPSIS

    use RmlUi::Application;

    my $app = RmlUi::Application->new(
        title  => 'Hello',
        width  => 800,
        height => 600,
    );

    my $doc = $app->load_document_from_string(
        '<rml><body><button id="quit">Quit</button></body></rml>');
    $doc->get_element_by_id('quit')->add_event_listener(click => sub {
        $app->quit;
    });
    $doc->show;
    $app->run;

=head1 DESCRIPTION

This class gives you a simple way to run a desktop application with
one window. It uses the built-in SDL3/OpenGL backend, loads the bundled
fonts, handles input, updates the interface, draws frames and closes
the application when you are done.
Use on the main application thread. For multiple windows, use
C<RmlUi::open_window>, C<RmlUi::create_window> and your own event loop.
Do not mix this wrapper with a multi-window runtime.

=head1 METHODS

=head2 new(%options)

Opens a native window. Accepts the same options as C<RmlUi::open_window>,
including title, width, height, resizable, default_font, borderless,
hidden, x and y. See L<RmlUi/NATIVE WINDOW CONTROL> for defaults and examples.
Throws on initialization failure or if another runtime is active.

=head2 context

Returns the underlying RmlUi::Context for lower-level operations.
Do not close the context or call RmlUi::shutdown directly while using
the application; use quit or close instead.

=head2 window

Returns the native window object. Use it to show, hide, move or resize
the desktop window, or get its native ID. It becomes invalid when the
application closes. See L<RmlUi/NATIVE WINDOW CONTROL>.

=head2 load_document($path)

=head2 load_document_from_string($rml, $source_url = '')

Load a document using the underlying context. Returns the document or
throws if loading fails. Call show on the returned document when ready.

=head2 run($max_wait_ms = 1000)

Updates and renders the first frame, then processes native events,
updates and renders until the window closes or quit is requested.
The maximum event wait is in milliseconds and can be shortened by
RmlUi's next update deadline. Zero selects nonblocking polling.
Automatically closes the application on normal exit or an exception,
preserving the original exception if shutdown also fails. An application
cannot be run again after closure.

=head2 quit

Requests exit from the run loop. Safe from event callbacks: it only sets
a Perl flag and does not destroy native resources during dispatch.
Calling before run causes run to close the window without entering the loop.

=head2 close

Explicitly closes an application that is not running. Idempotent.
Use quit from callbacks during run. Applications abandoned before run
must be closed explicitly; there is no implicit destructor shutdown.
The lower-level RmlUi runtime also performs its usual process-exit cleanup.

=cut
