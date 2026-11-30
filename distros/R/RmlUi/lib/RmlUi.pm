package RmlUi;

use strict;
use warnings;
use XSLoader;
use Scalar::Util qw(blessed looks_like_number);
use File::Basename qw(dirname);
use File::Spec;

our $VERSION = '0.02';
XSLoader::load(__PACKAGE__, $VERSION);

my $font_dir = File::Spec->catdir(dirname(File::Spec->rel2abs(__FILE__)), 'RmlUi', 'fonts');
my %callbacks;
my $window_token;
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
        RmlUi::load_font_face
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
    die "Expected named window options" if @_ % 2;
    my %options = (title => 'RmlUi', width => 800, height => 600, resizable => 1, default_font => 1);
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
    _initialize_window($options{title}, $options{width}, $options{height}, $options{resizable} ? 1 : 0);
    my $context;
    my $ok = eval {
        $context = create_context('main', $options{width}, $options{height})
            or die "Native context creation failed";
        if ($options{default_font}) {
            for my $style (qw(Regular Bold Italic BoldItalic)) {
                my $path = File::Spec->catfile($font_dir, "LatoLatin-$style.ttf");
                RmlUi::load_font_face($path) or die "Cannot load bundled font: $path";
            }
            $context->_set_root_font("LatoLatin") or die "Cannot set default font";
        }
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

sub CLONE {
    $window_token = undef;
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

=head1 DESCRIPTION

Low-level, renderer-neutral and event-loop-neutral bindings for RmlUi.
By default the binding installs a no-op renderer and uses RmlUi's
default system and file interfaces. Supply a renderer object at initialization
to receive native geometry, texture and scissor calls. C<open_window> installs the bundled SDL3/OpenGL 3.3 backend and opens a
native desktop window. See L<RmlUi::Application> for the convenient native
application lifecycle, and L<RmlUi::Renderer> for custom backends.

=head1 FUNCTIONS

C<defer($callback)> queues a CODE reference from an event listener to run
once the outermost native call has finished successfully, before that call
returns to Perl. This allows structural DOM changes without reentering
native event dispatch. Deferred callbacks run in registration order and
may invoke normal RmlUi methods. Nested event dispatches get their own
batch. If native dispatch or a deferred callback throws, remaining queued
callbacks are discarded and the exception propagates. C<defer> is only
available inside event listeners, not renderer or system callbacks.

C<open_window(title =E<gt> 'Example', width =E<gt> 800, height =E<gt> 600)>
initializes the bundled backend and returns its context. It must be called
on the main application thread before any other initialization. Only one
window and context are supported by the bundled backend in version 0.01. By default, the
bundled LatoLatin regular, bold, italic and bold-italic faces are loaded
and the context root supplies LatoLatin as its inherited font family.
Documents can override the font-family in RCSS, and additional fonts
can be loaded normally. Pass C<default_font =E<gt> 0> to skip the bundled
fonts. The headless and application-supplied backends are unchanged.
The fonts are distributed under the SIL Open Font License 1.1.
Call the context's
C<process_events> until it returns false, then C<shutdown>. The context's
C<render> presents the frame automatically. The bundled backend loads PNG, JPEG, BMP, TGA and GIF (first frame)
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

C<load_font_face($path, $fallback = 0, $face_index = 0)> loads a font
file through RmlUi's file interface. Returns true on success. Load
fonts after initialization and before laying out documents with text.

C<elapsed_time()> returns seconds from the installed system clock.
C<set_clipboard_text($text)> and C<get_clipboard_text()> use the installed
system clipboard interface (the native default is an in-process clipboard).

=head1 OBJECTS

All object handles are borrowed references. Releasing a Perl handle
does not destroy a native context, document or element. Use C<close>
explicitly for contexts and documents. C<is_valid> tests handle
validity. Other methods throw on stale or fabricated handles. Missing elements,
attributes and unknown properties return undef.

=head2 RmlUi::Context

C<name>, C<dimensions> (two-element list), C<set_dimensions($w, $h)>,
C<load_document($path)>, C<load_document_from_string($rml, $source_url = '')>,
C<update>, C<render>, C<close>.

C<process_events($max_wait_ms = 0)> processes up to 256 native window
events. It returns false when the window requests closure. A positive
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

Callbacks receive a blessed RmlUi::Event hash reference with C<type>, C<phase> (capture,
target or bubble), C<target>, C<current_target> (checked element handles,
or undef if no live document owns the element), and C<parameters> (a
copied hash of supported scalar values; unsupported native types are
undef). The snapshot may outlive the event. During its callback only, call
C<is_interruptible>, C<stop_propagation> or C<stop_immediate_propagation>
on the event object. C<is_active> reports whether these methods are
currently available; calling them on an expired snapshot throws. Synthetic event parameters
are strings in this checkpoint. C<dispatch_event> returns the native
propagation result.

Callback exceptions are rethrown after the outermost native operation
finishes, including operations such as document close. Additional Perl
listeners are skipped after the first exception. The native operation
may already have completed and is not rolled back.

Callbacks may read DOM state, change CSS properties, and remove
listeners. Structural DOM changes, attribute changes, document/context
lifecycle operations, recursive event dispatch, and listener addition
are rejected during callbacks in this checkpoint. Perform these after
the enclosing native call returns. Runtime shutdown suppresses callbacks.

=head1 LIMITATIONS

One interpreter and thread may own the native runtime at a time.
Handles are not transferable to Perl ithreads. A competing interpreter
cannot initialize the runtime until the owner shuts it down. Forking an initialized
runtime is unsupported. Real rendering is deferred to later checkpoints. Explicit shutdown is recommended; an END block
also shuts down the runtime when its owning interpreter exits.

=head1 LICENSE

MIT. See LICENSE.

=cut
