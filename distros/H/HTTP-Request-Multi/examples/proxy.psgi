#!perl
# A small proxy that understands HTTP::Request::Multi requests. It splits
# a multipart/parallel request into its sub-requests, makes them all at
# once with LWP::Parallel, and sends back a multipart/parallel response.
#
#   MULTI_PROXY_HOSTS="api.example.com cdn.example.com" plackup examples/proxy.psgi
#
# It fetches whatever URLs it is sent, so set MULTI_PROXY_HOSTS to the
# hosts it may fetch from (separated by spaces), and don't run it where
# untrusted people can reach it without that: an open proxy lets anyone
# make requests from your network.
#
# Needs Plack and LWP::Parallel.
use strict;
use warnings;
use HTTP::Headers;
use HTTP::Request;
use HTTP::Response;
use HTTP::Request::Multi;
use LWP::Parallel::UserAgent;
use Plack::Request;

my %allowed = map { lc($_) => 1 } split ' ', ($ENV{MULTI_PROXY_HOSTS} || '');
warn "MULTI_PROXY_HOSTS isn't set, so this proxy will fetch any URL\n" unless %allowed;

sub error {
    my ($code, $message) = @_;
    return [$code, ['Content-Type' => 'text/plain'], ["$message\n"]];
}

my $app = sub {
    my $req = Plack::Request->new(shift);
    return error(405, "Send a POST") unless $req->method eq 'POST';

    my $request = HTTP::Request->new('POST', $req->uri, HTTP::Headers->new(map { $_ => scalar $req->headers->header($_) } $req->headers->header_field_names), $req->content);
    my %map = eval { HTTP::Request::Multi->parse_request($request) };
    if ($@) {
        (my $error = $@) =~ s/ at \S+ line \d+\.?\n//;
        return error(400, $error);
    }

    my %responses;
    my $pua = LWP::Parallel::UserAgent->new;
    $pua->redirect(1);
    $pua->timeout(30);
    foreach my $id (keys %map) {
        my $sub  = $map{$id};
        my $host = eval { lc $sub->uri->host };
        if (!defined $host || ($sub->uri->scheme || '') !~ /^https?$/) {
            $responses{$id} = HTTP::Response->new(400, "Bad Request", ['Content-Type' => 'text/plain'], "Not an http or https URL\n");
        } elsif (%allowed && !$allowed{$host}) {
            $responses{$id} = HTTP::Response->new(403, "Forbidden", ['Content-Type' => 'text/plain'], "Not allowed to fetch from $host\n");
        } else {
            # Mark each request with its ID so we can match the responses up
            $sub->header(HTTP::Request::Multi::ID_FIELD() => $id);
            if (my $failed = $pua->register($sub)) {
                $responses{$id} = $failed;
            }
        }
    }

    my $entries = $pua->wait;
    foreach my $entry (values %$entries) {
        my $id = $entry->request->header(HTTP::Request::Multi::ID_FIELD());
        $responses{$id} = $entry->response;
    }
    $responses{$_} ||= HTTP::Response->new(502, "Bad Gateway") for keys %map;

    my $response = HTTP::Request::Multi->create_response(\%responses);
    return [$response->code, [map { my $n = $_; map { ($n => $_) } $response->header($n) } $response->header_field_names], [$response->content]];
};
