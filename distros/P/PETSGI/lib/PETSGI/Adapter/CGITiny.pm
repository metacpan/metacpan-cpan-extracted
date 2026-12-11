package PETSGI::Adapter::CGITiny;

use strict;
use warnings;

use CGI::Tiny;

sub run {
    my ($class, %args) = @_;

    my $app = $args{app} or die "app required\n";
    my $binding = $args{binding} or die "binding required\n";
    my $limit = $args{body_limit} || 16 * 1024 * 1024;

    cgi {
        my $cgi = $_;
        $cgi->set_request_body_limit($limit);
        $cgi->set_error_handler(sub {
            my ($current, $error, $rendered) = @_;
            warn $error;
            return if $rendered;
            $current->set_response_status(500)->render(data => '');
        });

        my $wire;
        eval {
            my $request = $binding->request_from_cgi($cgi);
            my $response = $app->call($request);
            $wire = $binding->encode_response($response, $request);
            1;
        } or do {
            warn $@ if $@;
            $wire = {
                status       => 500,
                content_type => 'application/octet-stream',
                headers      => {},
                body         => '',
            };
        };

        $cgi->set_response_status($wire->{status});
        $cgi->set_response_type($wire->{content_type});
        for my $name (sort keys %{ $wire->{headers} || {} }) {
            $cgi->add_response_header($name => $wire->{headers}{$name});
        }
        $cgi->render(data => defined $wire->{body} ? $wire->{body} : '');
    };

    return;
}

1;
