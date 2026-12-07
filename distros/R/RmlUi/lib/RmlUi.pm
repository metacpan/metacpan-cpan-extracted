package RmlUi;

use strict;
use warnings;
use XSLoader;
use Scalar::Util qw(blessed looks_like_number refaddr);
use File::Basename qw(dirname);
use File::Spec;

our $VERSION = '0.06';
XSLoader::load(__PACKAGE__, $VERSION);

my $font_dir = File::Spec->catdir(dirname(File::Spec->rel2abs(__FILE__)), 'RmlUi', 'fonts');
my %callbacks;
my $window_token;
my $fonts_loaded = 0;
sub _window_token { $window_token }
my $render_backend;
my $system_backend;
our $_host_callback = 0;
my $next_listener = 0;
our $_native_depth = 0;
our $_deferred;
our $_in_event = 0;

my @renderer_methods = qw(
    compile_geometry render_geometry release_geometry
    load_texture generate_texture release_texture
    enable_scissor_region set_scissor_region
);

my @renderer_groups = (
    [qw(enable_clip_mask render_to_clip_mask)],
    [qw(push_layer composite_layers pop_layer)],
    [qw(compile_filter release_filter)],
    [qw(compile_shader render_shader release_shader)],
);
my %renderer_creates = map { $_ => 1 } qw(
    compile_geometry generate_texture push_layer save_layer_as_texture
    save_layer_as_mask_image compile_filter compile_shader
);

sub _render_call {
    my ($method, @args) = @_;
    local $_host_callback = 1;
    local $@;
    # Keep the guard through return-value normalization and destruction.
    # XS also guards every native entry point that touches the DOM.
    my $backend = $render_backend;
    local $_native_depth = 1;
    die "No RmlUi renderer installed" unless defined $backend;
    return 0 unless $backend->can($method);
    my $value = $backend->$method(@args);
    if ($method eq 'load_texture') {
        return undef unless defined $value;
        die "load_texture must return undef or [width, height]"
            unless ref($value) eq 'ARRAY' && @$value == 2;
        my @dims;
        for my $dimension (@$value) {
            die "Invalid texture dimension" unless defined $dimension &&
                !ref($dimension) && $dimension =~ /\A[0-9]+\z/ &&
                $dimension > 0 && $dimension <= 2147483647;
            push @dims, 0 + $dimension;
        }
        return \@dims;
    }
    return $value ? 1 : 0 if $renderer_creates{$method};
    return 1;
}

sub _system_call {
    my ($method, @args) = @_;
    local $_host_callback = 1;
    local $_native_depth = 1;
    local $@;
    my $backend = $system_backend;
    return undef unless defined $backend && $backend->can($method);
    my $value = $backend->$method(@args);
    if ($method eq 'get_elapsed_time') {
        die "get_elapsed_time must return finite nonnegative seconds"
            unless defined $value && !ref($value) && looks_like_number($value);
        my $seconds = 0 + $value;
        die "get_elapsed_time must return finite nonnegative seconds"
            unless _valid_elapsed_time($seconds);
        return $seconds;
    }
    if ($method eq 'translate_string' || $method eq 'join_path' ||
        $method eq 'get_clipboard_text') {
        return undef unless defined $value;
        die "$method must return a string or undef" if ref($value);
        return "$value";
    }
    # Notification callbacks always continue execution. In particular,
    # a false log callback result must never trigger a native debugger.
    return 1;
}

sub _invoke_event {
    my ($token, $event) = @_;
    my $callback = $callbacks{$token};
    local $_in_event = 1;
    $callback->($event) if $callback;
    return;
}

# Queue work on the current native call, not on a global event loop.
sub defer {
    die "defer expects one CODE reference" unless @_ == 1 && ref($_[0]) eq 'CODE';
    die "defer requires an active RmlUi event callback"
        unless $_in_event && !$_host_callback && defined $_deferred;
    push @$_deferred, $_[0];
    return;
}

# Callback exceptions are caught by XS and propagated only after the
# outermost native call has finished. Detached closures are released
# here too, so user destructors never run inside native OnDetach.
sub _native_call {
    my ($native, @args) = @_;
    if ($_native_depth) {
        return $native->(@args);
    }
    my $list = wantarray;
    my ($result, @result, $ok, $error);
    my @deferred;
    {
        local $_native_depth = 1;
        local $_deferred = \@deferred;
        local $@;
        $ok = eval {
            if ($list) { @result = $native->(@args) }
            else { $result = $native->(@args) }
            1;
        };
        $error = $@ unless $ok;
    }
    my $event_error = _take_event_error();
    my @detached = _take_detached_listeners();
    delete @callbacks{@detached};
    die $error unless $ok;
    die $event_error if defined $event_error;
    # The native stack has unwound. A deferred callback can now change
    # the DOM, and any new native dispatch gets its own deferred batch.
    $_->() for @deferred;
    return $list ? @result : $result;
}

sub _add_listener {
    my ($self, $type, $callback, $capture) = @_;
    die "Expected a nonempty event name" unless defined $type && !ref($type) && length($type);
    die "Expected a CODE reference" unless ref($callback) eq 'CODE';
    my $token = ++$next_listener;
    $callbacks{$token} = $callback;
    my ($ok, $error);
    {
        local $@;
        $ok = eval {
            _native_call(\&RmlUi::Element::_add_event_listener, $self, "$type", $token, $capture ? 1 : 0);
            1;
        };
        $error = $@ unless $ok;
    }
    unless ($ok) {
        delete $callbacks{$token};
        die $error;
    }
    return $token;
}

sub _dispatch {
    my ($self, $type, $params) = @_;
    die "Expected a nonempty event name" unless defined $type && !ref($type) && length($type);
    $params = {} unless defined $params;
    die "Expected a hash reference" unless ref($params) eq 'HASH';
    my %values;
    for my $key (keys %$params) {
        my $value = $params->{$key};
        die "Event parameters must be defined scalars" unless defined $value && !ref($value);
        $values{$key} = "$value";
    }
    return _native_call(\&RmlUi::Element::_dispatch_event, $self, "$type", \%values);
}

# Install the native-call boundary for operations that can emit events or
# detach listeners. Pure getters remain direct XS calls.
{
    no strict 'refs';
    no warnings 'redefine';
    for my $name (qw(
        RmlUi::create_context
        RmlUi::_create_window_context
        RmlUi::_close_selected_window
        RmlUi::load_font_face
        RmlUi::set_image_rgba
        RmlUi::remove_image
        RmlUi::pump_events
        RmlUi::elapsed_time
        RmlUi::set_clipboard_text
        RmlUi::get_clipboard_text
        RmlUi::Element::bounding_box
        RmlUi::Element::client_size
        RmlUi::Element::scroll_size
        RmlUi::Element::scroll_offset
        RmlUi::Element::get_property
        RmlUi::Element::is_visible
        RmlUi::Context::set_density_independent_pixel_ratio
        RmlUi::Context::process_mouse_move
        RmlUi::Context::process_mouse_button_down
        RmlUi::Context::process_mouse_button_up
        RmlUi::Context::process_mouse_wheel
        RmlUi::Context::process_mouse_leave
        RmlUi::Context::process_key_down
        RmlUi::Context::process_key_up
        RmlUi::Context::process_text_input
        RmlUi::Element::focus
        RmlUi::Element::blur
        RmlUi::Element::set_scroll_offset
        RmlUi::Context::set_dimensions
        RmlUi::Context::load_document
        RmlUi::Context::load_document_from_string
        RmlUi::Context::update
        RmlUi::Context::process_events
        RmlUi::Context::render
        RmlUi::Context::_test_render_pixel
        RmlUi::Context::close
        RmlUi::Document::show
        RmlUi::Document::hide
        RmlUi::Document::close
        RmlUi::Element::set_attribute
        RmlUi::Element::remove_attribute
        RmlUi::Element::set_property
        RmlUi::Element::remove_property
        RmlUi::Element::set_inner_rml
        RmlUi::Element::append_element
        RmlUi::Element::insert_element_before
        RmlUi::Element::append_text
        RmlUi::Element::move_child
        RmlUi::Element::remove_child
        RmlUi::Element::remove_event_listener
    )) {
        my $native = \&{$name};
        *{$name} = sub { _native_call($native, @_) };
    }
    my $initialize = \&RmlUi::initialize;
    *RmlUi::initialize = sub {
        die "RmlUi cannot be entered from a host callback" if $_host_callback;
        die "Usage: RmlUi::initialize(renderer => \$renderer, system => \$system)"
            if @_ % 2;
        my %options;
        while (@_) {
            my ($key, $value) = splice @_, 0, 2;
            die "Unknown or duplicate RmlUi initialization option"
                unless defined $key && !ref($key) &&
                    ($key eq 'renderer' || $key eq 'system') &&
                    !exists $options{$key};
            $options{$key} = $value;
        }
        if (RmlUi::is_initialized()) {
            die "Cannot change renderer or system while RmlUi is initialized"
                if keys %options;
            return $initialize->();
        }
        my $backend = $options{renderer};
        my $system = $options{system};
        if (defined $backend) {
            die "Renderer must be an object" unless blessed($backend);
            for my $method (@renderer_methods) {
                die "Renderer is missing $method" unless $backend->can($method);
            }
            for my $group (@renderer_groups) {
                my @provided = grep { $backend->can($_) } @$group;
                die "Incomplete renderer method group: @$group"
                    if @provided && @provided != @$group;
            }
            if ($backend->can('compile_filter') ||
                $backend->can('save_layer_as_texture') ||
                $backend->can('save_layer_as_mask_image')) {
                die "Renderer filters and layer snapshots require layer methods"
                    unless $backend->can('push_layer');
            }
            die "save_layer_as_mask_image requires release_filter"
                if $backend->can('save_layer_as_mask_image') &&
                    !$backend->can('release_filter');
        }
        die "System interface must be an object"
            if defined $system && !blessed($system);
        $render_backend = $backend;
        $system_backend = $system;
        my ($ok, $result, $error);
        {
            local $@;
            local $_native_depth = 1;
            $ok = eval {
                $result = $initialize->(defined $backend ? 1 : 0, defined $system ? 1 : 0);
                1;
            };
            $error = $@ unless $ok;
        }
        if ($ok && $result) {
            my $callback_error = _take_event_error();
            if (defined $callback_error) {
                # Initialization succeeded natively; unwind it before
                # surfacing a host callback error to the application.
                { local $@; eval { RmlUi::shutdown() } }
                die $callback_error;
            }
        } else {
            $render_backend = undef;
            $system_backend = undef;
        }
        die $error unless $ok;
        return $result;
    };
    my $shutdown = \&RmlUi::shutdown;
    *RmlUi::shutdown = sub {
        die "RmlUi cannot be entered from a host callback" if $_host_callback;
        my $error = $shutdown->();
        $window_token = undef;
        $fonts_loaded = 0;
        %callbacks = ();
        $render_backend = undef;
        $system_backend = undef;
        die $error if defined $error;
        return;
    };
}

# The ordinary desktop entry point. The lower-level initialize() remains
# headless unless the caller supplies its own interfaces.
sub open_window {
    die "RmlUi cannot be entered from a host callback" if $_host_callback;
    die "RmlUi is already initialized" if is_initialized();
    my ($options, $positioned) = _window_options(@_);
    _initialize_window(_native_window_options($options, $positioned));
    my $context;
    my $ok = eval {
        $context = create_context('main', $options->{width}, $options->{height})
            or die "Native context creation failed";
        _default_font($context) if $options->{default_font};
        1;
    };
    unless ($ok) {
        my $error = $@;
        eval { RmlUi::shutdown() };
        die $error;
    }
    $window_token = [];
    return $context;
}

# Open a second or later native window on the existing runtime.
sub create_window {
    my ($name, @options) = @_;
    die "RmlUi cannot be entered from a host callback" if $_host_callback;
    die "create_window requires an open native runtime" unless defined $window_token && is_initialized();
    die "Expected a unique context name" unless defined $name && !ref($name) && length($name);
    my ($options, $positioned) = _window_options(@options);
    my $context = _create_window_context($name, _native_window_options($options, $positioned));
    my $ok = eval {
        _default_font($context) if $options->{default_font};
        1;
    };
    unless ($ok) {
        my $error = $@;
        eval { $context->window->close };
        die $error;
    }
    return $context;
}

sub _default_font {
    my ($context) = @_;
    unless ($fonts_loaded) {
        for my $style (qw(Regular Bold Italic BoldItalic)) {
            my $path = File::Spec->catfile($font_dir, "LatoLatin-$style.ttf");
            RmlUi::load_font_face($path) or die "Cannot load bundled font: $path";
        }
        $fonts_loaded = 1;
    }
    $context->_set_root_font("LatoLatin") or die "Cannot set default font";
}

sub _window_options {
    die "Expected named window options" if @_ % 2;
    my %options = (title => 'RmlUi', width => 800, height => 600,
        resizable => 1, default_font => 1, borderless => 0, hidden => 0,
        x => undef, y => undef);
    my %seen;
    while (@_) {
        my ($key, $value) = splice @_, 0, 2;
        die "Unknown or duplicate window option"
            unless defined $key && !ref($key) && exists $options{$key} && !$seen{$key}++;
        $options{$key} = $value;
    }
    for my $key (qw(width height)) {
        die "Invalid window $key" unless defined $options{$key} && !ref($options{$key}) &&
            $options{$key} =~ /\A[0-9]+\z/ && $options{$key} > 0 && $options{$key} <= 2147483647;
    }
    die "Invalid window title" unless defined $options{title} && !ref($options{title});
    my $positioned = exists $seen{x} || exists $seen{y};
    if ($positioned) {
        _validate_window_pair('position', $options{x}, $options{y});
    }
    return (\%options, $positioned);
}

sub _native_window_options {
    my ($options, $positioned) = @_;
    return ($options->{title}, $options->{width}, $options->{height},
        $options->{resizable} ? 1 : 0, $options->{borderless} ? 1 : 0,
        $options->{hidden} ? 1 : 0, $positioned ? 1 : 0,
        $positioned ? $options->{x} : 0, $positioned ? $options->{y} : 0);
}

# SDL accepts signed C int coordinates and positive C int dimensions.
sub _validate_window_pair {
    my ($kind, @values) = @_;
    die "Expected two window $kind values" unless @values == 2;
    for my $value (@values) {
        die "Invalid window $kind" unless defined $value && !ref($value) &&
            $value =~ /\A-?[0-9]+\z/ && $value >= -2147483648 &&
            $value <= 2147483647 && ($kind ne 'size' || $value > 0);
    }
    return;
}

sub CLONE {
    $window_token = undef;
    $fonts_loaded = 0;
    $render_backend = undef;
    $system_backend = undef;
    $_host_callback = 0;
    %callbacks = ();
    $_native_depth = 0;
    $_deferred = undef;
    $_in_event = 0;
}

END {
    RmlUi::_shutdown_at_end() if defined &RmlUi::_shutdown_at_end;
    $window_token = undef;
    %callbacks = ();
    $render_backend = undef;
    $system_backend = undef;
}

package RmlUi::_Handle;

# Native state belongs to the interpreter that initialized the library.
sub CLONE_SKIP { 1 }

package RmlUi::Context;
our @ISA = ('RmlUi::_Handle');

sub window {
    my ($self) = @_;
    die "Invalid RmlUi context" unless $self->is_valid;
    my $token = RmlUi::_window_token();
    return undef unless defined $token;
    my $id = $self->_native_window_id;
    return $id ? bless({ token => $token, id => $id }, 'RmlUi::Window') : undef;
}

package RmlUi::Window;

# A runtime token and native ID identify the window, not its context.
# Dropping a Perl wrapper never destroys the native window.
sub CLONE_SKIP { 1 }

sub is_valid {
    my ($self) = @_;
    my $token = RmlUi::_window_token();
    return defined($token) && defined($self->{token}) &&
        Scalar::Util::refaddr($token) == Scalar::Util::refaddr($self->{token}) &&
        RmlUi::_window_exists($self->{id}) ? 1 : 0;
}

sub _check {
    die "Invalid RmlUi window" unless $_[0]->is_valid;
    die "RmlUi cannot be entered from a host callback" if $RmlUi::_host_callback;
    RmlUi::_select_window($_[0]->{id});
    return;
}

sub close_requested { $_[0]->_check; return !RmlUi::_window_running() }

sub close {
    my ($self) = @_;
    return unless $self->is_valid;
    $self->_check;
    if (RmlUi::_window_count() == 1) {
        RmlUi::shutdown();
    } else {
        RmlUi::_close_selected_window();
    }
    return;
}

sub show { $_[0]->_check; RmlUi::_window_set_visible(1); return }
sub hide { $_[0]->_check; RmlUi::_window_set_visible(0); return }
sub is_visible { $_[0]->_check; return RmlUi::_window_visible() }
sub is_borderless { $_[0]->_check; return RmlUi::_window_borderless() }
sub position { $_[0]->_check; return RmlUi::_window_position() }
sub size { $_[0]->_check; return RmlUi::_window_size() }
sub native_handle { $_[0]->_check; return RmlUi::_window_native_handle() }

sub set_position {
    my ($self, @values) = @_;
    $self->_check;
    RmlUi::_validate_window_pair('position', @values);
    RmlUi::_window_set_position(@values);
    return;
}

sub set_size {
    my ($self, @values) = @_;
    $self->_check;
    RmlUi::_validate_window_pair('size', @values);
    RmlUi::_window_set_size(@values);
    return;
}

package RmlUi::Element;
our @ISA = ('RmlUi::_Handle');
sub add_event_listener { RmlUi::_add_listener(@_) }
sub dispatch_event { RmlUi::_dispatch(@_) }

package RmlUi::Document;
our @ISA = ('RmlUi::Element');

require RmlUi::Application;
1;

__END__

=head1 NAME

RmlUi - Native Perl bindings for RmlUi

=head1 SYNOPSIS

    use RmlUi;

    my $app = RmlUi::Application->new(title => 'Hello');
    my $document = $app->load_document_from_string(
        '<rml><body>Hello from Perl!</body></rml>');
    $document->show;
    $app->run;

For lower-level control or a custom backend:

    use RmlUi;

    RmlUi::initialize() or die "RmlUi initialization failed";
    my $context = RmlUi::create_context('main', 800, 600)
        or die "Context creation failed";

    my $doc = $context->load_document_from_string(
        '<rml><body><div id="message">Hello</div></body></rml>'
    ) or die "Document loading failed";

    my $element = $doc->get_element_by_id('message');
    $element->set_inner_rml('Hello from Perl');
    $element->set_property('color', '#ffffff');
    $doc->show;
    $context->update;
    $context->render; # headless without a renderer

    $doc->close;
    $context->update;
    $context->close;
    RmlUi::shutdown();

=head1 NATIVE WINDOW CONTROL

A native window is the window on your desktop. A context holds the
user interface inside that window. A document holds the RML markup
and styles that describe the interface.

Use C<open_window> when you want to control the event loop yourself.
For a normal desktop application, L<RmlUi::Application> is easier.

=head2 Creating a window

    my $ctx = RmlUi::open_window(
        title      => 'Panel',
        width      => 640,
        height     => 36,
        x          => 0,
        y          => 0,
        resizable  => 0,
        borderless => 1,
        hidden     => 1,
    );
    my $window = $ctx->window;

All options are optional:

=over 4

=item title

Window title. Default: RmlUi.

=item width, height

Initial window size in SDL logical units. Default: 800 by 600.
Both must be positive integers.

=item x, y

Initial position. Supply both coordinates as signed integers,
or omit both to let SDL and the window manager choose the position.
Not all platforms allow applications to choose their position.

=item resizable

Allow the user to resize the window. Default: 1 (yes).

=item borderless

Create a window without normal title bar and borders.
Default: 0 (normal decorations).

=item hidden

Start with the window hidden. Default: 0 (visible).
This is useful when you need to configure the window before showing it.

=item default_font

Load the bundled LatoLatin fonts. Default: 1 (yes).

=back

=head2 Multiple native windows

Use C<RmlUi::open_window> to open the first native window. Then use
C<RmlUi::create_window($name, %options)> to open extra windows on the
same main thread. The name must be unique among live contexts.
The options match C<open_window>. Both functions return a context.

    my $main = RmlUi::open_window(title => 'Main');
    my $tools = RmlUi::create_window('tools', title => 'Tools',
        width => 300, height => 200);

    $main->process_events(0); # routes events to every window
    $main->update;
    $main->render;
    $tools->update;
    $tools->render;

    $tools->window->close;
    RmlUi::shutdown();

Each window has its own renderer, OpenGL context and text input handler.
SDL has one event queue. Pump it once using any live context, then
update and render each live context as needed. A false return from
C<process_events> means the calling window received a close request or
SDL received a quit request. Check C<$window-E<gt>close_requested> on
each window to find other close requests.

C<$window-E<gt>close> destroys only that native window and its context.
The last window shuts down the runtime. C<RmlUi::shutdown> closes all
windows. Use C<defer> to close a window from an event callback.
C<$context-E<gt>close> still closes only the context, leaving the
window alive. C<create_context> can replace the context of the first
live window. Global RGBA image functions target the first live window.
C<RmlUi::Application> remains a single-window wrapper. Do not mix its
run or close methods with a multi-window application.


=head2 Using an external event loop

C<RmlUi::pump_events($max_events = 256)> handles pending SDL events for
all native windows, without waiting. It returns the number of events
consumed. The budget must be an integer from 1 to 4096. If the budget
is reached, schedule another pump soon so other work can also run.
This call is independent of any one window's close request. Check
each window's C<close_requested> method separately.

C<RmlUi::next_update_delay()> returns the smallest requested update
delay, in seconds, across all native contexts that are still running.
Zero means update now; infinity means no timed update was requested.
This is a relative delay, not a timestamp. Recalculate it after updates
and keep track of elapsed time when waiting in another event loop.

C<RmlUi::event_fd()> returns a borrowed X11 connection file descriptor
on supported Linux and FreeBSD X11 backends, or undef when unavailable.
Watch it for ordinary, level-triggered read readiness and call
C<pump_events> when it is ready. Do not read, write, or close this
descriptor. SDL owns it. Remove the watch before closing the last
window or shutting down, and register a fresh descriptor after opening
a new runtime.

The descriptor is only a wakeup hint. SDL can have queued events even
when the X11 socket is not readable. SDL also handles other sources
which are not covered by the X11 connection. Pump once before waiting
and use a short fallback timer on all backends. Do not use this fd as
the only source of events. On backends without an fd, use a timer to
pump events. All SDL and RmlUi operations still run on the main thread.

The external loop can wait for other I/O at the same time. RmlUi does
not depend on Linux::Event or any other Perl event loop.
See F<examples/linux-event.pl> for an optional Linux::Event example.

=head2 Showing and hiding a window

    $window->show;
    $window->hide;
    $window->show;

C<is_visible> returns true if SDL does not mark the window as hidden.
It does not tell you whether another window covers it.

C<is_borderless> returns true if SDL marks the window as borderless.

=head2 Moving and resizing a window

    $window->set_position(100, 200);
    $window->set_size(640, 400);

    my ($x, $y) = $window->position;
    my ($w, $h) = $window->size;

The window manager may adjust or reject requests. Process native events
to receive changes; a successful request does not guarantee an immediate
change. The getters return two values in list context.
Window size uses logical units; C<< $ctx->dimensions >> reports
the RmlUi context size in pixels, which can differ on high-DPI displays.

=head2 Getting a native window ID

    my $info = $window->native_handle;

    if ($info->{platform} eq 'x11') {
        my $xid = $info->{window};
        # Use an X11 library to set window properties here.
    }

C<native_handle> returns a new hash reference. C<platform> is the SDL
video driver name. On X11, C<window> contains the numeric X11 window ID
(XID) and C<screen> contains the screen number, when available.
Other platforms currently return only the driver name.
The ID belongs to SDL. Do not destroy the window through another library.

=head2 Window lifetime and errors

C<< $ctx->window >> returns a RmlUi::Window object for the built-in
native backend. A valid headless context returns undef.
You can also use C<< $app->window >> with RmlUi::Application.

The object is a reference to the existing native window. It does not
create or own another window. It stays valid when its context is closed,
but becomes invalid when the native window closes or the runtime shuts
down. C<is_valid> checks its lifetime. An old window object cannot
control a new window or runtime.

Call window methods on the main application thread, outside native
callbacks. Use C<defer> if an event listener needs to change the window.
Failed native operations and operations on invalid objects throw
exceptions. C<close> is safe to call again on an already closed window.

=head1 DESCRIPTION

RmlUi lets you build user interfaces in Perl with RML and RCSS.
RML describes the parts of the interface, much like HTML. RCSS sets
their appearance, much like CSS.

Use C<open_window> to open a real desktop window with the built-in
SDL3/OpenGL 3.3 backend. L<RmlUi::Application> is a simple way to run
an application with one window. For more than one window, use the
window and event loop methods described above.

Use C<initialize> instead when you need to work without a window.
By default, it uses a renderer that does not draw anything. You can
also supply your own renderer and system services. See
L<RmlUi::Renderer> and L<RmlUi::System>.

=head1 FUNCTIONS

C<defer($callback)> runs a piece of Perl code after RmlUi finishes
handling the current event. This lets you safely close a window or
change the document tree from an event listener.

    $button->add_event_listener(click => sub {
        RmlUi::defer(sub { $window->close });
    });

RmlUi runs the queued callbacks in order before the original native
call returns to Perl. A new event dispatch has its own queue.
If event dispatch or a queued callback throws an error, RmlUi skips
the rest of that queue and passes the error back to Perl.
Use C<defer> only in event listeners, not in renderer or system callbacks.

C<open_window(title =E<gt> 'Example', width =E<gt> 800, height =E<gt> 600)>
initializes the bundled backend and returns its context. It must be called
on the main application thread before any other initialization. Use
C<create_window> to open more windows in the same runtime. By default, the
bundled LatoLatin regular, bold, italic and bold-italic faces are loaded
and the context root supplies LatoLatin as its inherited font family.
Documents can override the font-family in RCSS, and additional fonts
can be loaded normally. Pass C<default_font =E<gt> 0> to skip the bundled
fonts. The headless and application-supplied backends are unchanged.
The fonts are distributed under the SIL Open Font License 1.1.
For a single window, call the context's C<process_events> until it
returns false, then C<shutdown>. For multiple windows, use the shared
pump and check each window for a close request. The context's C<render>
presents the frame automatically. The bundled backend loads PNG, JPEG,
BMP, TGA and GIF (first frame)
textures from RmlUi's file interface. Include a C<head> element in RML
documents using relative asset paths: RmlUi 6.3 records the document
source URL when parsing the head. Use trusted application assets.
Image files are limited to 64 MiB, 8192 pixels per axis and 32 Mi pixels.

C<version()> returns the linked native library version. C<initialize()>
and C<shutdown()> are idempotent when called without options.
C<initialize(renderer =E<gt> $backend)> installs an application-provided
renderer for the entire runtime. C<initialize(system =E<gt> $backend)>
installs an optional system interface; both options can be combined.
Neither interface can be replaced until shutdown. See L<RmlUi::System>.
C<is_initialized()> reports whether
the calling interpreter owns the initialized runtime.

C<create_context($name, $width, $height)> returns a context or undef
if creation fails. Dimensions must be positive; names must not be empty.
With the native backend, this method creates a context for the first
live window only if it does not already have one. Use C<create_window>
for extra native windows.

C<load_font_face($path, $fallback = 0, $face_index = 0)> loads a font
file through RmlUi's file interface. Returns true on success. Load
fonts after initialization and before laying out documents with text.

C<elapsed_time()> returns seconds from the installed system clock.
C<set_clipboard_text($text)> and C<get_clipboard_text()> use the installed
system clipboard interface (the native default is an in-process clipboard).

=head1 OBJECTS

A handle is a Perl object that refers to an existing native object.
Dropping the Perl object does not close a context or document, or remove
an element. Call C<close> to close a context or document.

Use C<is_valid> to check whether the object still exists. Other methods
throw an error if a handle has expired or is not genuine. Missing
elements, attributes and unknown properties return undef.

=head2 RmlUi::Context

C<name>, C<dimensions> (two-element list), C<set_dimensions($w, $h)>,
C<load_document($path)>, C<load_document_from_string($rml, $source_url = '')>,
C<update>, C<render>, C<close>. C<window> returns the native window object
or undef for a headless context; see L</NATIVE WINDOW CONTROL>.

C<process_events($max_wait_ms = 0)> processes up to 256 native window
events for all native windows. It returns false when the calling window requests
closure or SDL receives a quit request. A positive
integer timeout allows SDL to sleep until an event arrives or the timeout
expires; RmlUi's next update deadline can shorten that wait. Only the
first event may block. Zero preserves nonblocking polling. Call update
and render before waiting for the next frame. The timeout is a maximum,
not a guarantee of elapsed time. This method requires a native window.

C<density_independent_pixel_ratio>, C<set_density_independent_pixel_ratio($ratio)>,
C<next_update_delay> (seconds, possibly infinity), C<focus_element>,
C<hover_element>, C<is_mouse_interacting>.

Input methods: C<process_mouse_move($x, $y, $modifiers = 0)>,
C<process_mouse_button_down($button, $modifiers = 0)>,
C<process_mouse_button_up($button, $modifiers = 0)>,
C<process_mouse_wheel($x, $y, $modifiers = 0)>,
C<process_mouse_leave>, C<process_key_down($key, $modifiers = 0)>,
C<process_key_up($key, $modifiers = 0)>, C<process_text_input($text)>.

Mouse buttons are 0 (left), 1 (right), 2 (middle). Key and modifier
constants are available from L<RmlUi::Input>. Native input results are
returned unchanged: for mouse movement/buttons/leave, true means the
mouse is not interacting with RmlUi; for key/text/wheel, the result is
the native propagation result. Send input explicitly from your own backend.
Input methods must not be called recursively from an event callback.

=head2 RmlUi::Document

Inherits element methods. Also provides C<show>, C<hide>, C<close>.
Closing invalidates the document and its elements immediately from Perl's
perspective, even if native destruction is deferred until C<update>.

=head2 RmlUi::Element

C<get_element_by_id($id)>, C<tag_name>, C<id>, C<is_visible>,
C<get_attribute($name)>, C<set_attribute($name, $value)>,
C<remove_attribute($name)>, C<get_property($name)>,
C<set_property($name, $value)>, C<remove_property($name)>,
C<get_inner_rml>, C<set_inner_rml($rml)>.

Strings containing markup or DOM values are Perl character strings;
the binding converts them to UTF-8 for RmlUi. File paths are passed
as Perl's underlying byte representation.

C<focus($visible = 0)>, C<blur>, C<bounding_box> (x, y, width,
height of the untransformed main border box in context coordinates),
C<client_size>, C<scroll_size>, C<scroll_offset> (two-element lists),
C<set_scroll_offset($x, $y)>. Update the context before inspecting layout.
Focus, blur and scroll changes are not allowed during callbacks.

=head2 DOM construction

    my $row = $element->append_element('div');
    $row->set_attribute('class', 'row');
    $row->append_text('Plain text, not markup');
    $element->insert_element_before('div', $row);

C<parent_element>, C<child_count>, C<child($index)> inspect the DOM.
Child indices are zero-based; absent children return undef. The parent
of a document is not exposed.

C<append_element($tag)>, C<insert_element_before($tag, $child)>,
C<append_text($text)> create and attach native elements in one operation.
They return borrowed handles (or undef on creation failure).

C<move_child($child, $before = undef)> moves an existing element into
this parent in the same document, optionally before a direct child.
Existing handles remain valid. C<remove_child($child)> destroys a
direct DOM child and its descendants, invalidating their handles; it
returns false when the element is not a direct DOM child.
Moves across documents and cycles are rejected. Structural operations
are forbidden inside event callbacks.

=head1 EVENT LISTENERS

    my $token = $element->add_event_listener('click', sub {
        my ($event) = @_;
        print $event->{type}, "\n";
        $event->{current_target}->set_property('color', 'red');
    });

    $element->dispatch_event('click', { button => 0 });
    $element->remove_event_listener($token);

C<add_event_listener($type, $callback, $capture = 0)> returns a numeric
listener token. The element retains the callback until removal, native
element destruction, or runtime shutdown. Removing a listener returns
true if it was attached to that element. A listener can remove itself.

Each callback receives a RmlUi::Event object, which is a hash reference.
It contains the following fields:

=over 4

=item C<type>

The event name, such as click.

=item C<phase>

The stage of event delivery: capture, target or bubble.

=item C<target>, C<current_target>

The element that received the event and the element whose listener is
running. These are checked element handles, or undef if the element
has no live document.

=item C<parameters>

A copy of the event values in a hash. Unsupported native types are undef.

=back

You can keep this copy after the event ends. During its callback only, call
C<is_interruptible>, C<stop_propagation> or C<stop_immediate_propagation>
on the event object. C<is_active> reports whether these methods are
currently available; calling them on an expired snapshot throws. Synthetic event parameters
are strings. C<dispatch_event> returns the native
propagation result.

If a callback throws an error, RmlUi finishes the native operation
before passing that error back to Perl. It skips later Perl listeners
for that operation. The operation may already have changed the
interface. RmlUi does not undo those changes.

Callbacks may read DOM state, change CSS properties, and remove
listeners. Structural DOM changes, attribute changes, document/context
lifecycle operations, recursive event dispatch, and listener addition
are rejected during callbacks. Access to a different native window
from an active event callback is also rejected. Perform these after
the enclosing native call returns. Runtime shutdown suppresses callbacks.

=head1 IN-MEMORY IMAGES

The bundled SDL3/OpenGL backend supports named RGBA images without files.
The following global functions target the first live native window.
Call C<set_image_rgba($name, $width, $height, $bytes)> before using
C<< <img src="?rmlui-image:example"/> >>, with C<example> as the name.
Names contain 1 to 64 ASCII letters, digits, underscores or hyphens.
Pixels are tightly packed, row-major, straight-alpha RGBA bytes. Dimensions
must be positive, at most 8192 in either direction and at most 32 million
pixels in total. The byte length must match width times height times four.
Returns true on registration, false on invalid name, size or length.
The renderer copies the data and converts it to premultiplied alpha.

C<remove_image($name)> releases the pixels and loaded GPU texture and
returns true if the name existed. Register images before adding their
elements and remove them only after removing the elements that refer to
them. Replacing a name releases the old GPU texture, which reloads lazily;
if its dimensions change, rebuild the referencing image elements. Reuse
a bounded set of names for frequently changing images: RmlUi retains
texture-source metadata until shutdown. Do not call these functions from
event or renderer callbacks. All image data and textures are released
during native window shutdown. These functions require the native backend.

=head1 SVG IMAGES

RmlUi uses LunaSVG to draw SVG images. Alien::RmlUi 0.04 or newer
provides this support. No separate Perl SVG library is needed.

Use an SVG element for a file or inline markup:

    <svg src="folder.svg" style="width: 32px; height: 32px;"/>
    <svg width="32" height="32" viewBox="0 0 32 32">
        <rect width="32" height="32" fill="red"/>
    </svg>

You can also draw an SVG as a decorator:

    <div style="width: 32px; height: 32px;
                decorator: svg(folder.svg);"/>

Use C<svg> instead of C<img> for SVG files. Relative paths are
resolved from the document or stylesheet. LunaSVG supports many SVG
drawing features, but it is not a web browser. SVG scripts and
interactive SVG DOM APIs are not provided. Use trusted local assets.

=head1 LIMITATIONS

Only one Perl interpreter and thread can own the native runtime at a
time. Keep native window operations on the main thread. Do not pass
handles to other Perl threads or fork while the runtime is active.
Another interpreter cannot start RmlUi until the owner shuts it down. The default headless renderer does not draw to a
screen. The SDL3/OpenGL backend and application-supplied renderers support
real rendering. Explicit shutdown is recommended; an END block
also shuts down the runtime when its owning interpreter exits.

Native graphical tests run on Linux and FreeBSD. Windows CI builds the
binding and runs headless tests. macOS graphics have not been verified.
The IME tests use synthetic SDL events; they do not test every operating
system's input method. X11 readiness is optional and does not replace
regular SDL event pumping. See F<SECURITY.md> for asset safety.

=head1 LICENSE

MIT. See LICENSE.

=cut
