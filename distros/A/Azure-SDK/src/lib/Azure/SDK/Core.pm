use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Context;
use Azure::SDK::Core::Error;
use Azure::SDK::Core::Request;
use XML::LibXML ();

class Azure::SDK::Core {
    use Carp qw(croak);
    use bytes ();
    use Scalar::Util ();

    use constant MAX_ERROR_ENVELOPE_BYTES => 16 * 1024;

    field $endpoint            :param :reader = undef;
    field $options             :param :reader = undef;
    field $api_version         :param = undef;
    field $diagnostics_enabled :param = undef;
    field $credential          :param = undef;
    field $transport           :param = undef;
    field $logger              :param = undef;
    field $max_response_bytes  :param = undef;

    field $pipeline = undef;

    ADJUST {
        return if defined $options;

        my %args;
        $args{api_version}         = $api_version         if defined $api_version;
        $args{diagnostics_enabled} = $diagnostics_enabled if defined $diagnostics_enabled;
        $args{credential}          = $credential          if defined $credential;
        $args{transport}           = $transport           if defined $transport;
        $args{logger}              = $logger              if defined $logger;
        $args{max_response_bytes}  = $max_response_bytes  if defined $max_response_bytes;

        $options = Azure::SDK::Core::ClientOptions->new(%args);
    }

    method api_version () {
        return $options->api_version;
    }

    method diagnostics_enabled () {
        return $options->diagnostics_enabled;
    }

    method pipeline () {
        $pipeline //= $options->build_pipeline;
        return $pipeline;
    }

    method send ($request, $context = undef) {
        croak 'Azure::SDK::Core->send requires an Azure::SDK::Core::Request'
            unless defined $request
            && Scalar::Util::blessed($request)
            && $request->isa('Azure::SDK::Core::Request');

        $context //= Azure::SDK::Core::Context->new;
        my $response = $self->pipeline->send($context, $request);

        $self->_raise_error($response) unless $response->is_success;

        return $response;
    }

    # Parses the response body for an Azure REST error envelope and throws
    # Azure::SDK::Core::Error.  Called on any non-2xx pipeline result.
    method _raise_error ($response) {
        my ($code, $message);

        my $parsed = eval { $response->decoded_json };
        if (ref $parsed eq 'HASH') {
            my $err = $parsed->{error} // $parsed->{'odata.error'} // $parsed;
            if (ref $err eq 'HASH') {
                $code = $err->{code}
                    if defined $err->{code} && !ref $err->{code};

                my $error_message = $err->{message};
                $error_message = $error_message->{value}
                    if ref $error_message eq 'HASH';
                $message = $error_message
                    if defined $error_message && !ref $error_message;

                if (!defined $message) {
                    my $title = $err->{title};
                    $title = undef
                        unless defined $title && !ref $title && length $title;
                    my $detail = $err->{detail};
                    $detail = undef
                        unless defined $detail && !ref $detail && length $detail;
                    $message = defined $title && defined $detail && $title ne $detail
                        ? "$title: $detail"
                        : $detail // $title;
                }

                my $problem_type = $err->{type};
                $code = $problem_type
                    if !defined $code
                    && defined $problem_type
                    && !ref $problem_type
                    && length $problem_type;
            }
        }

        if (!defined $code || !defined $message) {
            my ($xml_code, $xml_message) = _parse_xml_error($response->body);
            $code    //= $xml_code;
            $message //= $xml_message;
        }

        $message //= 'HTTP ' . $response->status . ' error';

        Azure::SDK::Core::Error->new(
            message => $message,
            status  => $response->status,
            code    => $code,
            body    => $response->body,
        )->throw;
    }

    method as_hashref () {
        return {
            endpoint            => $endpoint,
            api_version         => $options->api_version,
            diagnostics_enabled => $options->diagnostics_enabled,
        };
    }

    sub _parse_xml_error ($body) {
        return unless defined $body && $body =~ /<Error[\s>]/s;
        return if bytes::length($body) > MAX_ERROR_ENVELOPE_BYTES;

        my $parser = XML::LibXML->new(
            no_network      => 1,
            load_ext_dtd    => 0,
            expand_entities => 0,
            huge            => 0,
            recover         => 0,
            no_blanks       => 1,
        );
        $parser->set_option( ext_ent_handler => sub {
            croak 'Refusing to resolve an external entity in an Azure error response';
        } );

        my $document = eval { $parser->load_xml( string => $body ) };
        return unless defined $document;
        return if defined $document->internalSubset || defined $document->externalSubset;

        my ($root) = $document->findnodes('/*[local-name()="Error"]');
        return unless defined $root;

        return _xml_child_text( $root, 'Code' ), _xml_child_text( $root, 'Message' );
    }

    sub _xml_child_text ( $root, $name ) {
        my ($node) = $root->findnodes( './*[local-name()="' . $name . '"]' );
        return undef unless defined $node;

        my $value = $node->textContent;
        $value =~ s/\A\s+|\s+\z//g;
        return length $value ? $value : undef;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core - shared core client for the Perl Azure SDK

=head1 SYNOPSIS

  use Azure::SDK::Core;
  use Azure::SDK::Core::Request;

  my $core = Azure::SDK::Core->new(
      endpoint   => 'http://127.0.0.1:10000/devstoreaccount1',
      credential => $credential,
  );

  my $request = Azure::SDK::Core::Request->new(
      method => 'GET',
      url    => $core->endpoint . '/?comp=list',
  );

  my $response = $core->send($request);

=head1 DESCRIPTION

C<Azure::SDK::Core> is the shared client every service package builds on. It
owns the configured endpoint and an L<Azure::SDK::Core::ClientOptions>, and it
lazily builds the policy pipeline that requests flow through. Service clients
construct an L<Azure::SDK::Core::Request> and call C<send>; they never talk to
the transport directly.

This module migrated from the original blessed-hash scaffold to Perl's core
C<class> feature as part of building the shared core. The original accessors
(C<endpoint>, C<api_version>, C<diagnostics_enabled>, C<as_hashref>) are
preserved.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<endpoint>

Optional service endpoint URL.

=item C<options>

Optional pre-built L<Azure::SDK::Core::ClientOptions>. When supplied, the
convenience parameters below are ignored.

=item C<api_version>, C<diagnostics_enabled>, C<credential>, C<transport>, C<logger>, C<max_response_bytes>

Optional convenience parameters used to build a default
L<Azure::SDK::Core::ClientOptions> when C<options> is not supplied.

=back

=head1 METHODS

=head2 endpoint

Returns the configured endpoint.

=head2 api_version

Returns the API version from the client options.

=head2 diagnostics_enabled

Returns whether diagnostics logging is enabled.

=head2 pipeline

Returns the lazily-built L<Azure::SDK::Core::Pipeline>.

=head2 send

  my $response = $core->send($request, $context);

Runs an L<Azure::SDK::Core::Request> through the pipeline and returns the
resulting L<Azure::SDK::Core::Response>. A fresh L<Azure::SDK::Core::Context> is
created when one is not supplied. Non-success responses throw an
L<Azure::SDK::Core::Error>. Azure JSON, OData JSON, Blob XML, and RFC
problem-details bodies are normalized when present. For problem details,
C<type> becomes the error code and C<title> plus C<detail> become the message;
the HTTP response status remains authoritative.

=head2 as_hashref

Returns a hashref summary of the endpoint, API version, and diagnostics flag.

=head1 SEE ALSO

L<Azure::SDK::Core::ClientOptions>, L<Azure::SDK::Core::Pipeline>,
L<Azure::SDK::Core::Request>, L<Azure::SDK::Core::Response>

=cut
