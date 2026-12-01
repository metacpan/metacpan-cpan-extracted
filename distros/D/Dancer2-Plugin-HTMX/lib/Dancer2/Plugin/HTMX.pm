package Dancer2::Plugin::HTMX;
use Modern::Perl '2019';
use Carp qw(croak);
use Dancer2::Plugin;
use JSON::MaybeXS ();

# ABSTRACT: HTMX request classification, response headers and fragment rendering for Dancer2
our $VERSION = '0.0001'; # VERSION
our $AUTHORITY = 'cpan:GEEKRUTH'; # AUTHORITY

# Header values must be ASCII; JSON payloads escape everything else.
my $JSON = JSON::MaybeXS->new( ascii => 1, canonical => 1 );

my $EVENT_NAME = qr/\A[A-Za-z0-9_:.\-]+\z/;

my $LOCATION_KEYS = { map { $_ => 1 } qw(event handler headers path push replace select source swap target values) };

my $SWAP_STYLES = { map { $_ => 1 } qw(afterbegin afterend beforebegin beforeend delete innerHTML none outerHTML textContent) };

my $TRIGGER_HEADERS = {
    receive => 'HX-Trigger',
    settle  => 'HX-Trigger-After-Settle',
    swap    => 'HX-Trigger-After-Swap',
};

my $VARY = [qw(HX-Request HX-History-Restore-Request)];

plugin_keywords qw(
    htmx_request
    hx_location
    hx_push_url
    hx_redirect
    hx_refresh
    hx_replace_url
    hx_reselect
    hx_reswap
    hx_retarget
    hx_template
    hx_trigger
    is_htmx
);


# --- Public subroutines ---------------------------------------------------------

sub htmx_request {
    my ($plugin) = @_;
    my $req = $plugin->app->request;
    $plugin->_vary;
    return {
        boosted         => _flag( $req, 'HX-Boosted' ),
        current_url     => scalar $req->header('HX-Current-URL'),
        history_restore => _flag( $req, 'HX-History-Restore-Request' ),
        is_htmx         => _flag( $req, 'HX-Request' ),
        prompt          => scalar $req->header('HX-Prompt'),
        target          => scalar $req->header('HX-Target'),
        trigger         => scalar $req->header('HX-Trigger'),
        trigger_name    => scalar $req->header('HX-Trigger-Name'),
    };
}

sub hx_location {
    my ( $plugin, $spec, $status ) = @_;
    my $path;
    if ( ref $spec eq 'HASH' ) {
        $path = $spec->{path};
        my $bad = [ sort grep { !$LOCATION_KEYS->{$_} } keys %$spec ];
        croak 'hx_location: unknown keys: ' . join( ', ', @$bad ) if @$bad;
    }
    elsif ( !ref $spec ) {
        $path = $spec;
    }
    else {
        croak 'hx_location: expects a path or a hashref';
    }
    _check_value( 'hx_location path', $path );
    my $app = $plugin->app;
    return $app->redirect( $path, $status ) unless $plugin->is_htmx;
    my $mounted = $plugin->_mounted($path);
    my $value   = ref $spec ? $JSON->encode( { %$spec, path => $mounted } ) : $mounted;
    return $plugin->_navigate( 'HX-Location' => $value );
}

sub hx_push_url {
    my ( $plugin, $url ) = @_;
    return $plugin->_history_header( 'HX-Push-Url', $url );
}

sub hx_redirect {
    my ( $plugin, $url, $status ) = @_;
    _check_value( 'hx_redirect URL', $url );
    my $app = $plugin->app;
    return $app->redirect( $url, $status ) unless $plugin->is_htmx;
    return $plugin->_navigate( 'HX-Redirect' => $plugin->_mounted($url) );
}

sub hx_refresh {
    my ($plugin) = @_;
    return $plugin->_navigate( 'HX-Refresh' => 'true' ) if $plugin->is_htmx;
    my $env   = $plugin->app->request->env;
    my $query = $env->{QUERY_STRING} // '';
    return $plugin->app->redirect( ( $env->{PATH_INFO} || '/' ) . ( length $query ? "?$query" : '' ), 303 );
}

sub hx_replace_url {
    my ( $plugin, $url ) = @_;
    return $plugin->_history_header( 'HX-Replace-Url', $url );
}

sub hx_reselect {
    my ( $plugin, $selector ) = @_;
    _check_value( 'hx_reselect selector', $selector );
    $plugin->app->response->header( 'HX-Reselect' => $selector );
    return;
}

sub hx_reswap {
    my ( $plugin, $swap ) = @_;
    _check_value( 'hx_reswap', $swap );
    my ($style) = split ' ', $swap;
    croak "hx_reswap: unknown swap style '$style'" unless $SWAP_STYLES->{$style};
    $plugin->app->response->header( 'HX-Reswap' => $swap );
    return;
}

sub hx_retarget {
    my ( $plugin, $selector ) = @_;
    _check_value( 'hx_retarget selector', $selector );
    $plugin->app->response->header( 'HX-Retarget' => $selector );
    return;
}

# Full document (with the layout) for ordinary, boosted and history-restore
# requests; the fragment (no layout, optionally another template) for partial
# swaps. %$options passes through to Dancer2's template, plus `fragment`.
sub hx_template {
    my ( $plugin, $view, $tokens, $options ) = @_;
    $options = { %{ $options // {} } };
    my $fragment = delete $options->{fragment};
    if ( $plugin->_wants_fragment ) {
        $view = $fragment if defined $fragment;
        $options->{layout} = undef;
    }
    return $plugin->app->template( $view, $tokens // {}, $options );
}

# hx_trigger 'saved'; hx_trigger { saved => { id => 7 } }, after => 'settle';
# Repeated calls in one request merge into one JSON header per timing.
sub hx_trigger {
    my ( $plugin, $events, %opt ) = @_;
    my $when   = $opt{after} // 'receive';
    my $header = $TRIGGER_HEADERS->{$when}
        or croak "hx_trigger: after must be one of receive, settle, swap (got '$when')";
    $events = { $events => undef } if defined $events && !ref $events;
    croak 'hx_trigger: expects an event name or a non-empty hashref of name => detail'
        unless ref $events eq 'HASH' && %$events;
    for my $name ( keys %$events ) {
        croak "hx_trigger: invalid event name '$name'" unless $name =~ $EVENT_NAME;
    }
    my $res    = $plugin->app->response;
    my $merged = { %{ _parse_trigger( $res->header($header) ) }, %$events };
    $res->header( $header => $JSON->encode($merged) );
    return;
}

sub is_htmx {
    my ($plugin) = @_;
    $plugin->_vary;
    return _flag( $plugin->app->request, 'HX-Request' );
}

# --- Private subroutines --------------------------------------------------------

sub _check_value {
    my ( $what, $value ) = @_;
    croak "$what is required" unless defined $value && !ref $value && length $value;
    croak "$what must be printable ASCII (percent-encode URLs)" if $value =~ /[^\x20-\x7e]/;
    return;
}

sub _flag {
    my ( $req, $name ) = @_;
    return ( $req->header($name) // '' ) eq 'true';
}

# HX-Push-Url / HX-Replace-Url: a URL, or false to suppress the history update.
sub _history_header {
    my ( $plugin, $header, $url ) = @_;
    my $value = ( defined $url && !ref $url && ( !$url || $url eq 'false' ) ) ? 'false' : $url;
    _check_value( $header, $value );
    $plugin->app->response->header( $header => $value eq 'false' ? 'false' : $plugin->_mounted($value) );
    return;
}

# A root-relative path gets the app's mount point, as Dancer2's redirect does.
sub _mounted {
    my ( $plugin, $url ) = @_;
    return $url unless $url =~ m{\A/(?!/)};
    ( my $script_name = $plugin->app->request->script_name // '' ) =~ s{/\z}{};
    return $script_name . $url;
}

# Answer an HTMX request with 200, one navigation header and an empty body.
sub _navigate {
    my ( $plugin, $header, $value ) = @_;
    my $res = $plugin->app->response;
    $res->status(200);
    $res->header( $header => $value );
    $plugin->app->halt('');
    return;
}

sub _parse_trigger {
    my ($value) = @_;
    return {} unless defined $value && length $value;
    if ( $value =~ /\A\s*\{/ ) {
        my $data;
        my $message = "hx_trigger: existing trigger header is not a JSON object: $value";
        local $@;
        my $decoded = eval { $data = $JSON->decode($value); 1 };
        croak $message unless $decoded && ref $data eq 'HASH';
        return $data;
    }
    return { map { _trim($_) => undef } grep { /\S/ } split /,/, $value };
}

sub _trim {
    my ($value) = @_;
    $value =~ s/\A\s+|\s+\z//g;
    return $value;
}

sub _vary {
    my ( $plugin, @additional ) = @_;
    my $res  = $plugin->app->response;
    my $have = $res->header('Vary') // '';
    my $seen = { map { lc _trim($_) => 1 } split /,/, $have };
    return if $seen->{'*'};
    my $add = [ grep { !$seen->{ lc $_ } } @$VARY, @additional ];
    return unless @$add;
    $res->header( Vary => join ', ', ( length $have ? $have : () ), @$add );
    return;
}

sub _wants_fragment {
    my ($plugin) = @_;
    my $req = $plugin->app->request;
    $plugin->_vary('HX-Boosted');
    return _flag( $req, 'HX-Request' ) && !_flag( $req, 'HX-Boosted' ) && !_flag( $req, 'HX-History-Restore-Request' );
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Dancer2::Plugin::HTMX - HTMX request classification, response headers and fragment rendering for Dancer2

=head1 VERSION

version 0.0001

=head1 SYNOPSIS

    use Dancer2;
    use Dancer2::Plugin::HTMX;

    # One URL, two representations: the full page normally, just the rows
    # when htmx swaps them in. Vary includes the headers used to choose.
    get '/inventory' => sub {
        hx_template 'inventory/index', { rows => rows() }, { fragment => 'inventory/_rows' };
    };

    post '/containers' => sub {
        my $errors = validate( body_parameters );
        if (%$errors) {
            status 422;    # swapped only if htmx is configured to (see below)
            return hx_template 'containers/_form', { errors => $errors };
        }
        my $id = create_container( body_parameters );
        hx_trigger { 'container-created' => { id => $id } };
        hx_redirect "/containers/$id", 303;    # or 200 + HX-Redirect for htmx
    };

=head1 DESCRIPTION

A thin layer over the htmx 2 request/response header contract
(L<https://htmx.org/reference/>). It classifies requests, sets response
headers with validation, and chooses between a full document and a fragment.
Templates, authorization and business logic stay in your application.

Requires Perl 5.28 or later.

HTMX request headers are hints sent by the client. Use them to choose a
representation, never to decide what a user may see or do.

=head1 KEYWORDS

=head2 is_htmx

True when the request carries C<HX-Request: true>. Adds
C<HX-Request> and C<HX-History-Restore-Request> to C<Vary>.

=head2 htmx_request

Returns a hashref describing the request's htmx headers. C<is_htmx>,
C<boosted> and C<history_restore> are Perl truth values and are true only
when the corresponding header contains the literal string C<true>.
C<current_url>, C<prompt>, C<target>, C<trigger> and C<trigger_name> are
the header values as sent, or C<undef> when absent. On Perl 5.28,
C<JSON::MaybeXS> encodes the truth values as C<1> and C<"">.

Adds the same C<Vary> fields as L</is_htmx>. If application code uses other
request headers to choose a cacheable response, include those headers in
C<Vary> as well.

=head2 hx_template $view, \%tokens, \%options

Renders C<$view> with the configured layout for ordinary, boosted
(C<hx-boost>) and history-restore requests. Other htmx requests render without
a layout. C<< fragment => $other_view >> in
C<%options> renders a different template for the fragment case. Other options
pass through to Dancer2's C<template>. Always adds
C<Vary: HX-Request, HX-History-Restore-Request, HX-Boosted> (merged with any existing
C<Vary>; C<Vary: *> is left alone).

=head2 hx_redirect $url, $status

For htmx requests: status 200, C<HX-Redirect: $url>, empty body (a full page
load in the browser). Otherwise Dancer2's C<redirect> (default 302). Either
way the route ends here. Root-relative URLs get the app's mount point, as
with C<redirect>.

=head2 hx_location $path | \%spec, $status

For htmx requests, returns HTTP 200 with C<HX-Location> and an empty body.
The client makes an AJAX request to the destination. An options hash requires
C<path> and accepts C<target>, C<source>, C<event>, C<handler>, C<swap>,
C<values>, C<headers>, C<select>, C<push> and C<replace>. Options must be
JSON-serializable. Unknown keys croak. Set C<push> to C<'false'> to skip
the history update, or supply a history URL with C<push> or C<replace>.

For ordinary requests, redirects to the path with C<$status> (default 302).
A root-relative destination path gets the app's mount point. Either response
ends the route.

=head2 hx_refresh

For htmx requests, returns HTTP 200 with C<HX-Refresh: true> and an empty body
to reload the current page. For ordinary requests, sends a 303 redirect to
the request's own URL, including its query string. Either response ends the
route.

=head2 hx_push_url $url | 'false', hx_replace_url $url | 'false'

Set C<HX-Push-Url> or C<HX-Replace-Url>. Root-relative URLs get the app's
mount point. C<'false'>, C<0> and C<''> suppress the history update.

=head2 hx_retarget $css_selector, hx_reselect $css_selector, hx_reswap $swap_spec

Set C<HX-Retarget>, C<HX-Reselect> and C<HX-Reswap>. C<hx_reswap> checks that
the spec starts with an htmx swap style (C<innerHTML>, C<outerHTML>,
C<textContent>, C<beforebegin>, C<afterbegin>, C<beforeend>, C<afterend>,
C<delete>, C<none>); modifiers such as C<show:top> follow it.

=head2 hx_trigger $event | \%events, after => 'receive' | 'swap' | 'settle'

Triggers client-side events through C<HX-Trigger> (C<receive>, the default),
C<HX-Trigger-After-Swap> or C<HX-Trigger-After-Settle>. C<\%events> maps
event names to JSON-serializable details. In the browser, object properties
are exposed under C<event.detail>. Scalars and arrays are available as
C<event.detail.value>. A bare event name is sent as JSON C<null>, which
htmx exposes as C<event.detail.value> set to C<null>.

Calls in one request merge into one JSON object per header. Later details
replace earlier ones for the same event and header. Event names can contain
ASCII letters, digits, C<_>, C<:>, C<.> and C<->.

=head1 ERRORS

Raw header values such as URLs, selectors and swap specs must be nonempty
printable ASCII strings. Percent-encode URLs that contain non-ASCII text.
Values in JSON headers support Unicode and are ASCII-escaped on the wire.
Invalid arguments croak.

=head1 HTMX CONFIGURATION

htmx ignores response headers on 3xx responses, which is why the navigation
keywords answer htmx requests with 200.

By default htmx 2 does not swap 4xx or 5xx responses. To re-render a form
with its validation errors under status 422 and to omit C<HX-Request> from
history restore requests, use this htmx configuration.

    <meta name="htmx-config" content='{
      "historyRestoreAsHxRequest": false,
      "responseHandling": [
        {"code": "204",    "swap": false},
        {"code": "[23]..", "swap": true},
        {"code": "422",    "swap": true},
        {"code": "[45]..", "swap": false, "error": true},
        {"code": "...",    "swap": false}
      ]}'>

C<hx_template> renders a full page for C<HX-History-Restore-Request: true>
regardless of C<historyRestoreAsHxRequest>.

=head1 SEE ALSO

L<https://htmx.org/docs/>, L<https://htmx.org/reference/>, L<Dancer2::Plugin>.

=head1 AUTHOR

D Ruth Holloway <ruth@hiruthie.me>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by D Ruth Holloway.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
