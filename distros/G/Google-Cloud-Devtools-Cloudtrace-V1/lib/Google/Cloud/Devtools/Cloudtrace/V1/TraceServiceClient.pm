package Google::Cloud::Devtools::Cloudtrace::V1::TraceServiceClient;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Devtools::Cloudtrace::V1::Trace;

our $VERSION = '0.061';

has credentials => ( is => 'ro', required => 0 );
has transport   => ( is => 'rw' );

sub BUILD {
    my ($self) = @_;

    my $auth = $self->credentials;
    if (!defined $auth) {
        $auth = Google::Auth->default();
    } elsif (!eval { $auth->can('get_token') }) {
        croak 'Invalid credentials object: must implement get_token()';
    }
    my $token = $auth->get_token();

    my $target = 'cloudtrace.googleapis.com:443';
    my $t = $self->transport || 'grpc';

    if (ref($t) && eval { $t->can('call') }) {
        # Already a transport object
    } elsif (lc($t) eq 'rest') {
        my $client = Google::Cloud::REST::Client->new(
            target     => $target,
            auth_token => $token,
        );
        $self->transport($client);
    } else {
        my $client = Google::gRPC::Client->new(
            target     => $target,
            auth_token => $token,
        );
        $self->transport($client);
    }
}

sub list_traces {
    my ($self, %params) = @_;

    my $request_class = 'Google::Devtools::Cloudtrace::V1::Trace::ListTracesRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Devtools::Cloudtrace::V1::Trace::ListTracesResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.devtools.cloudtrace.v1.TraceService/ListTraces',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.devtools.cloudtrace.v1.TraceService',
        method         => 'ListTraces',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub get_trace {
    my ($self, %params) = @_;

    my $request_class = 'Google::Devtools::Cloudtrace::V1::Trace::GetTraceRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Devtools::Cloudtrace::V1::Trace::Trace';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.devtools.cloudtrace.v1.TraceService/GetTrace',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.devtools.cloudtrace.v1.TraceService',
        method         => 'GetTrace',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub patch_traces {
    my ($self, %params) = @_;

    my $request_class = 'Google::Devtools::Cloudtrace::V1::Trace::PatchTracesRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Protobuf::Empty::Empty';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.devtools.cloudtrace.v1.TraceService/PatchTraces',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.devtools.cloudtrace.v1.TraceService',
        method         => 'PatchTraces',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Devtools::Cloudtrace::V1::TraceServiceClient

__END__

=head1 NAME

Google::Cloud::Devtools::Cloudtrace::V1::TraceServiceClient - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Devtools::Cloudtrace::V1::TraceServiceClient;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Devtools::Cloudtrace::V1::TraceServiceClient->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Devtools::Cloudtrace::V1::TraceServiceClient->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Devtools::Cloudtrace::V1::TraceServiceClient> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/devtools/cloudtrace/v1/trace.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Devtools::Cloudtrace::V1::TraceServiceClient->new(
        credentials => $auth,   # Optional: Google::Auth object (defaults to ADC)
        transport   => 'grpc', # Optional: 'grpc' (default) or 'rest'
    );

=head1 ATTRIBUTES

=head2 credentials

Returns or accepts the L<Google::Auth> credentials object.

=head2 transport

Returns or accepts the active transport object (L<Google::gRPC::Client> or L<Google::Cloud::REST::Client>).

=head1 METHODS

=head2 METHODS

The following RPC methods are available in this client:

=over 4

=item * B<list_traces>

    my $response = $client->list_traces(
        project_id               => $project_id,
        view                     => $view,
        page_size                => $page_size,
        page_token               => $page_token,
        start_time               => $start_time,
        end_time                 => $end_time,
        filter                   => $filter,
        order_by                 => $order_by,
    );

Calls the RPC method C<ListTraces> on C<google.devtools.cloudtrace.v1.TraceService>.

Request: L<Google::Devtools::Cloudtrace::V1::Trace::ListTracesRequest>

Returns: L<Google::Devtools::Cloudtrace::V1::Trace::ListTracesResponse>

Parameters:

=over 4

=item * C<project_id> - C<string>

=item * C<view> - L<Google::Devtools::Cloudtrace::V1::Trace::ViewType>

=item * C<page_size> - C<int32>

=item * C<page_token> - C<string>

=item * C<start_time> - L<Google::Protobuf::Timestamp::Timestamp>

=item * C<end_time> - L<Google::Protobuf::Timestamp::Timestamp>

=item * C<filter> - C<string>

=item * C<order_by> - C<string>

=back

=item * B<get_trace>

    my $response = $client->get_trace(
        project_id               => $project_id,
        trace_id                 => $trace_id,
    );

Calls the RPC method C<GetTrace> on C<google.devtools.cloudtrace.v1.TraceService>.

Request: L<Google::Devtools::Cloudtrace::V1::Trace::GetTraceRequest>

Returns: L<Google::Devtools::Cloudtrace::V1::Trace::Trace>

Parameters:

=over 4

=item * C<project_id> - C<string>

=item * C<trace_id> - C<string>

=back

=item * B<patch_traces>

    my $response = $client->patch_traces(
        project_id               => $project_id,
        traces                   => $traces,
    );

Calls the RPC method C<PatchTraces> on C<google.devtools.cloudtrace.v1.TraceService>.

Request: L<Google::Devtools::Cloudtrace::V1::Trace::PatchTracesRequest>

Returns: L<Google::Protobuf::Empty::Empty>

Parameters:

=over 4

=item * C<project_id> - C<string>

=item * C<traces> - L<Google::Devtools::Cloudtrace::V1::Trace::Traces>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
