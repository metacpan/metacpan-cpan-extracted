#!/usr/bin/env perl
use Mojo::Base -strict;

# turn off requiring explict inclusion because we're using Mojolicious::Lite
## no critic (Modules::RequireExplicitInclusion)

# Which token is used if a request has several, and which tokens are valid.
# This depends on the version of Mojolicious.

use Test::More;

use Mojolicious::Lite;
use Test::Mojo;

plugin 'WithCSRFProtection';

post '/example' => ( with_csrf_protection => 1 ) => sub {
    my ($c) = @_;
    $c->render( text => 'ok' );
};

get '/token' => sub {
    my ($c) = @_;
    $c->render( text => $c->csrf_token );
};

get '/session_token' => sub {
    my ($c) = @_;
    $c->render( text => $c->session->{csrf_token} );
};

########################################################################

my $strict = $Mojolicious::VERSION >= 9.48;

my $t = Test::Mojo->new;

my $older = $t->get_ok('/token')->status_is(200)->tx->res->text;
my $token = $t->get_ok('/token')->status_is(200)->tx->res->text;
my $session_token
    = $t->get_ok('/session_token')->status_is(200)->tx->res->text;

my @good_header  = ( { 'X-CSRF-Token' => $token } );
my @wrong_header = ( { 'X-CSRF-Token' => 'wrong' } );

# name, status before 9.48, status since 9.48, request
my @tests = (
    [ 'token from an earlier call', 200, 200,
        '/example', form => { csrf_token => $older } ],
    [ 'header with a JSON body', 200, 200,
        '/example', @good_header, json => { foo => 'bar' } ],
    [ 'good header, wrong parameter', 200, 403,
        '/example', @good_header, form => { csrf_token => 'wrong' } ],
    [ 'good header, empty parameter', 200, 403,
        '/example', @good_header, form => { csrf_token => '' } ],
    [ 'wrong header, good parameter', 403, 200,
        '/example', @wrong_header, form => { csrf_token => $token } ],
    [ 'good token in both query and form', 200, 403,
        "/example?csrf_token=$token", form => { csrf_token => $token } ],
    [ 'token taken from the session', 200, 403,
        '/example', form => { csrf_token => $session_token } ],
);

for my $test (@tests) {
    my ( $name, $before, $since, @request ) = @{$test};
    $t->post_ok(@request)->status_is( $strict ? $since : $before, $name );
}

done_testing();
