package PDL::ML::Serve::Adapter::OpenAI;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use JSON::PP ();
use PDL::ML::Serve::Schema;

our $VERSION = '0.018';

my $_ID_SEQ = 0;

sub new {
    my ($class, %args) = @_;
    return bless {
        model => $args{model} // 'pdl-ml-local',
    }, $class;
}

sub request_to_internal {
    my ($self, $data) = @_;
    croak 'request hashref is required' unless ref($data) eq 'HASH';
    my $msgs = $data->{messages};
    croak 'messages arrayref is required' unless ref($msgs) eq 'ARRAY' && @{$msgs};

    my %opts = (
        model       => $data->{model} // $self->{model},
        max_tokens  => $data->{max_tokens},
        temperature => $data->{temperature},
        top_p       => $data->{top_p},
        stream      => $data->{stream} ? 1 : 0,
    );

    if (defined $data->{response_format}) {
        my $rf = $data->{response_format};
        croak 'response_format must be a hashref' unless ref($rf) eq 'HASH';
        my $type = $rf->{type} // '';
        if ($type eq 'text') {
            $opts{response_format} = { mode => 'text' };
        } elsif ($type eq 'json_object') {
            $opts{response_format} = { mode => 'json_object' };
        } elsif ($type eq 'json_schema') {
            my $js = $rf->{json_schema};
            croak 'response_format.json_schema hashref is required' unless ref($js) eq 'HASH';
            my $compiled = PDL::ML::Serve::Schema->new(schema => $js->{schema});
            $opts{response_format} = {
                mode   => 'json_schema',
                name   => $js->{name},
                strict => $js->{strict} ? 1 : 0,
                schema => $compiled->schema,
            };
        } else {
            croak "Unsupported response_format.type '$type'";
        }
    }

    %opts = map { $_ => $opts{$_} } grep { defined $opts{$_} } keys %opts;
    return ($msgs, \%opts);
}

sub format_chat_response {
    my ($self, $text, %opts) = @_;
    return {
        id      => $opts{id} // ('chatcmpl-' . time() . '-' . (++$_ID_SEQ)),
        object  => 'chat.completion',
        created => time(),
        model   => $opts{model} // $self->{model},
        choices => [
            {
                index         => 0,
                message       => { role => 'assistant', content => $text // '' },
                finish_reason => 'stop',
            }
        ],
    };
}

sub internal_to_stream_chunk {
    my ($self, $text, $usage, $is_final) = @_;
    my %choice = (
        index         => 0,
        delta         => defined($text) && length($text) ? { content => $text } : {},
        finish_reason => $is_final ? 'stop' : undef,
    );
    my %chunk = (
        id      => 'chatcmpl-' . time() . '-' . (++$_ID_SEQ),
        object  => 'chat.completion.chunk',
        created => time(),
        model   => $self->{model},
        choices => [ \%choice ],
    );
    if (ref($usage) eq 'HASH' && %{$usage}) {
        $chunk{usage} = $usage;
    }
    return \%chunk;
}

sub format_sse_chunk {
    my ($self, $chunk, $is_done) = @_;
    my $out = 'data: ' . JSON::PP->new->utf8(1)->canonical(1)->encode($chunk) . "\n\n";
    $out .= "data: [DONE]\n\n" if $is_done;
    return $out;
}

sub format_error {
    my ($self, $status, $message, $type) = @_;
    return {
        error => {
            message => $message // 'request failed',
            type    => $type    // 'invalid_request_error',
            param   => undef,
            code    => $status,
        },
    };
}

1;

<<<<<<< HEAD
=pod

=head1 FUNCTIONS
=======
__END__

=head1 NAME

PDL::ML::Serve::Adapter::OpenAI - Convert between the OpenAI chat API and plain Perl data

=head1 SYNOPSIS

    use PDL::ML::Serve::Adapter::OpenAI;

    my $adapter = PDL::ML::Serve::Adapter::OpenAI->new(model => 'my-model');
    my ($messages, $options) = $adapter->request_to_internal($request);
    my $response = $adapter->format_chat_response($text);

=head1 DESCRIPTION

Reads requests and builds responses in the form of the OpenAI chat completions
API. The caller handles HTTP. For a complete web server, see
L<PDL::ML::Serve::OpenAI>.

=head1 METHODS
>>>>>>> upstream/main

=head2 new

=for ref

<<<<<<< HEAD
C<new> in L<PDL::ML::Serve::Adapter::OpenAI> (PDL::ML::Serve::Adapter::OpenAI public interface).
=======
Make an adapter.

=for usage

    my $adapter = PDL::ML::Serve::Adapter::OpenAI->new(model => 'my-model');

C<model> is the name to use in responses, C<pdl-ml-local> by default.
>>>>>>> upstream/main

=head2 request_to_internal

=for ref

<<<<<<< HEAD
C<request_to_internal> in L<PDL::ML::Serve::Adapter::OpenAI> (PDL::ML::Serve::Adapter::OpenAI public interface).
=======
Take the messages and options out of a request.

=for usage

    my ($messages, $options) = $adapter->request_to_internal($request);

The request is a hashref with an arrayref of C<messages>, which is returned as it
is. C<$options> is a hashref with C<model>, C<stream> (1 or 0), and those of
C<max_tokens>, C<temperature>, and C<top_p> that the request sets. Other fields,
such as C<max_completion_tokens>, are ignored.

If the request has a C<response_format>, the option of that name is a hashref
whose C<mode> is C<text>, C<json_object>, or C<json_schema>. The last one also
has C<name>, C<strict> (1 or 0), and the normalized C<schema>.

Dies if the request is not a hashref, if there are no messages, if the
C<response_format> has another type or no schema, or if
L<PDL::ML::Serve::Schema/new> does not accept the schema.
>>>>>>> upstream/main

=head2 format_chat_response

=for ref

<<<<<<< HEAD
C<format_chat_response> in L<PDL::ML::Serve::Adapter::OpenAI> (PDL::ML::Serve::Adapter::OpenAI public interface).
=======
Build the response for a complete answer.

=for usage

    my $response = $adapter->format_chat_response($text, model => 'my-model');

Returns a hashref with one choice, whose C<finish_reason> is always C<stop>. The
options are C<model> and C<id>. By default they are the name from L</new> and a
new id. There are no token counts in the response.
>>>>>>> upstream/main

=head2 internal_to_stream_chunk

=for ref

<<<<<<< HEAD
C<internal_to_stream_chunk> in L<PDL::ML::Serve::Adapter::OpenAI> (PDL::ML::Serve::Adapter::OpenAI public interface).
=======
Build one piece of a streamed answer.

=for usage

    my $chunk = $adapter->internal_to_stream_chunk($text, $usage, $is_final);

Returns a hashref with one choice. The C<finish_reason> is C<stop> if
C<$is_final> is true, and C<undef> otherwise. C<$usage> is a hashref that is put
into the chunk as it is, and is left out if it is empty. Every chunk gets a new
C<id>: to give all chunks of an answer the same one, set it in the result.
>>>>>>> upstream/main

=head2 format_sse_chunk

=for ref

<<<<<<< HEAD
C<format_sse_chunk> in L<PDL::ML::Serve::Adapter::OpenAI> (PDL::ML::Serve::Adapter::OpenAI public interface).
=======
Turn a chunk into the text of a server-sent event.

=for usage

    my $bytes = $adapter->format_sse_chunk($chunk);
    my $bytes = $adapter->format_sse_chunk($chunk, 1);    # the last one

Returns C<data:>, the chunk as UTF-8 JSON, and an empty line. The event for
C<[DONE]> follows if the second argument is true.
>>>>>>> upstream/main

=head2 format_error

=for ref

<<<<<<< HEAD
C<format_error> in L<PDL::ML::Serve::Adapter::OpenAI> (PDL::ML::Serve::Adapter::OpenAI public interface).
=======
Build the response for a request that failed.

=for usage

    my $response = $adapter->format_error(429, 'queue full', 'rate_limit_error');

The arguments are the HTTP status, which becomes the C<code>, a message, and the
type of error. The defaults are C<request failed> and C<invalid_request_error>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.
>>>>>>> upstream/main

=cut
