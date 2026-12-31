#!/usr/bin/env perl
use Mojo::Base -strict;

# turn off requiring explict inclusion because we're using Mojolicious::Lite
## no critic (Modules::RequireExplicitInclusion)

# A failed CSRF check must end the request, even if other routes match the
# same path.

use Test::More;

use Mojolicious;
use Mojolicious::Lite;
use Test::Mojo;

plugin 'WithCSRFProtection';

my @ran;

sub action {
    my ($name) = @_;
    return sub {
        my ($c) = @_;
        push @ran, $name;
        $c->render( text => $name );
    };
}

get '/token' => sub {
    my ($c) = @_;
    $c->render( text => $c->csrf_token );
};

post '/action' => ( with_csrf_protection => 1 ) => action('protected');

# Protected parent
app->routes->any('/nested')->with_csrf_protection->post('/action')
    ->to( cb => action('protected') );

# A websocket and a normal route sharing a path
websocket '/shared' => ( with_csrf_protection => 1 ) => sub {
    my ($c) = @_;
    push @ran, 'websocket';
    $c->on( message => sub { } );
    $c->send('connected');
};
get '/shared' => action('plain');

# An embedded application, which doesn't run the hooks of the outer one
post '/embedded/action' => ( with_csrf_protection => 1 ) =>
    action('protected');
my $embedded = Mojolicious->new;
$embedded->routes->any('/action')->to( cb => action('embedded') );
my $mount = app->routes->any('/embedded');
if ( $mount->can('detour') ) {
    $mount->detour( app => $embedded );
}
else {
    $mount->partial(1)->to( app => $embedded );
}

# Has an intermediate destination as well
under( '/' => sub { push @ran, 'under'; return 1 } );
any '/*rest' => action('fallback');

########################################################################

my $t = Test::Mojo->new;

# don't wait for long if we never get a response
$t->ua->inactivity_timeout(3);

my $token = $t->get_ok('/token')->status_is(200)->tx->res->text;

for my $path (qw( /action /nested/action /embedded/action )) {
    @ran = ();
    $t->post_ok($path)->status_is(403)->content_like(qr/Failed CSRF check/);
    is_deeply( \@ran, [], "nothing ran for $path without a token" );

    @ran = ();
    $t->post_ok( $path => { 'X-CSRF-Token' => $token } )->status_is(200)
        ->content_is('protected');
    is_deeply( \@ran, ['protected'], "only $path ran with a token" );
}

# The other routes still work, also after failed checks
@ran = ();
$t->get_ok('/action')->status_is(200)->content_is('fallback');
is_deeply( \@ran, [ 'under', 'fallback' ], 'fallback ran for GET' );

@ran = ();
$t->post_ok('/embedded/action?csrf_token=wrong')->status_is(403);
$t->get_ok('/embedded/action')->status_is(200)->content_is('embedded');
is_deeply( \@ran, ['embedded'], 'embedded application ran for GET' );

# A normal request is not checked by a websocket route
@ran = ();
$t->get_ok('/shared')->status_is(200)->content_is('plain');
is_deeply( \@ran, ['plain'], 'plain route ran' );

@ran = ();
my $tx = $t->ua->build_websocket_tx('/shared');
$t->ua->start( $tx => sub { Mojo::IOLoop->stop } );
Mojo::IOLoop->start;
is( $tx->res->code, 403, 'websocket without a token is rejected' );
is_deeply( \@ran, [], 'nothing ran for the rejected websocket' );

$t->websocket_ok( '/shared' => { 'X-CSRF-Token' => $token } )
    ->message_ok->message_is('connected')->finish_ok;
is_deeply( \@ran, ['websocket'], 'websocket route ran with a token' );

done_testing();
