#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";

use LWP::UserAgent;
use WWW::MailboxOrg;
use WWW::MailboxOrg::LWPIO;
use RedirectServers;

delete @ENV{ grep { /^WWW_MAILBOXORG_/ } keys %ENV };
# must not make any request follow a redirect
local $ENV{MOJO_MAX_REDIRECTS} = 5;

my $servers = RedirectServers->new
    or plan skip_all => 'needs local servers on 127.0.0.1 and 127.0.0.2';

( my $hostport = $servers->target ) =~ s{\Ahttp://}{};
my $location = 'http://someuser:somepass@'.$hostport.'/somepath?somequery=1';
my $origin = $servers->target;

sub client {
    return WWW::MailboxOrg->new(
        user => 'u', password => 'the-password', base_url => $servers->api.'/v1', @_ );
}

sub refused {
    my ( $name, $status, $code ) = @_;
    my $error = eval { $code->(); 1 } ? '' : "$@";
    like( $error, qr/\b$status\b.*\Qredirect not followed, target origin $origin\E(?![\w\/?])/,
        "$name: the error names status and target origin" );
    unlike( $error, qr/someuser|somepass|somepath|somequery|the-password|the-session/,
        "$name: and nothing else" );
    is( scalar $servers->hits, 0, "$name: nothing reached the target" );
}

# a user agent that was told to follow redirects of a POST
sub eager_ua {
    my $ua = LWP::UserAgent->new;
    push @{ $ua->requests_redirectable }, 'POST';
    return $ua;
}

for my $status ( 301, 302, 303, 307, 308 ) {
    for my $kind (qw( default eager )) {
        my $ua = $kind eq 'eager' ? eager_ua() : undef;
        my @io = $ua ? ( io => WWW::MailboxOrg::LWPIO->new( ua => $ua ) ) : ();
        $servers->redirect( $status, $location );
        refused( "$status $kind login", $status, sub { client(@io)->login } );
        $servers->redirect( $status, $location );
        my $api = client( @io, token => 'the-session' );
        refused( "$status $kind call with session", $status, sub { $api->call('hello') } );
        $api->clear_token;
        is( $ua->max_redirect, 7, "$status: max_redirect of the handed in ua unchanged" ) if $ua;
    }
}

is( WWW::MailboxOrg::LWPIO->new->ua->max_redirect, 0, 'the default user agent follows nothing' );

done_testing;
