package PDL::ML::Serve::Adapter::Gemini;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use PDL::ML::Serve::Schema;

our $VERSION = '0.018';

sub new {
    my ($class, %args) = @_;
    return bless \%args, $class;
}

sub request_to_internal {
    my ($self, $data) = @_;
    my $core    = $data->{request} // $data;
    my $payload = '';

    if ($core->{contents} && ref($core->{contents}) eq 'ARRAY') {
        my @msgs;
        if ($core->{systemInstruction} && $core->{systemInstruction}{parts}) {
            push @msgs, { role => 'system', parts => $core->{systemInstruction}{parts} };
        }
        for my $msg (@{ $core->{contents} }) {
            my $role = lc($msg->{role} // 'user');
            push @msgs, { role => $role, parts => $msg->{parts} // [] };
        }
        $payload = \@msgs;
    } elsif (defined $core->{prompt}) {
        $payload = $core->{prompt};
    }

    my $cfg = $core->{generationConfig} // {};
    my %opts = (
        max_tokens  => $cfg->{maxOutputTokens},
        temperature => $cfg->{temperature},
        top_p       => $cfg->{topP},
        top_k       => $cfg->{topK},
    );

    if (defined $cfg->{responseSchema}) {
        my $compiled = PDL::ML::Serve::Schema->new(schema => $cfg->{responseSchema});
        $opts{response_format} = {
            mode   => 'json_schema',
            strict => 1,
            schema => $compiled->schema,
        };
    } elsif (defined $cfg->{responseMimeType} && $cfg->{responseMimeType} eq 'application/json') {
        $opts{response_format} = { mode => 'json_object' };
    }

    %opts = map { $_ => $opts{$_} } grep { defined $opts{$_} } keys %opts;
    return ($payload, \%opts);
}

sub internal_to_response {
    my ($self, $text, $usage) = @_;
    $usage //= {};
    return {
        candidates => [
            {
                content => {
                    parts => [ { text => $text // '' } ],
                    role  => 'model',
                },
                finishReason => 'STOP',
                index        => 0,
            }
        ],
        usageMetadata => {
            promptTokenCount     => $usage->{prompt_tokens}     // 0,
            candidatesTokenCount => $usage->{completion_tokens} // 0,
            totalTokenCount      => $usage->{total_tokens}      // 0,
        },
    };
}

sub internal_to_stream_chunk {
    my ($self, $text, $usage, $is_final) = @_;
    my %cand = (
        content => {
            parts => [ { text => $text // '' } ],
            role  => 'model',
        },
        index => 0,
    );
    $cand{finishReason} = 'STOP' if $is_final;
    my %chunk = ( candidates => [ \%cand ] );
    if (ref($usage) eq 'HASH' && %{$usage}) {
        $chunk{usageMetadata} = {
            promptTokenCount     => $usage->{prompt_tokens}     // 0,
            candidatesTokenCount => $usage->{completion_tokens} // 0,
            totalTokenCount      => $usage->{total_tokens}      // 0,
        };
    }
    return \%chunk;
}

sub format_error {
    my ($self, $status, $message, $status_text) = @_;
    return {
        error => {
            code    => $status,
            message => $message     // 'request failed',
            status  => $status_text // ($status == 429 ? 'RESOURCE_EXHAUSTED' : $status == 503 ? 'UNAVAILABLE' : 'INVALID_ARGUMENT'),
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

PDL::ML::Serve::Adapter::Gemini - Convert between the Gemini API and plain Perl data

=head1 SYNOPSIS

    use PDL::ML::Serve::Adapter::Gemini;

    my $adapter = PDL::ML::Serve::Adapter::Gemini->new;
    my ($messages, $options) = $adapter->request_to_internal($request);
    my $response = $adapter->internal_to_response($text);

=head1 DESCRIPTION

Reads requests and builds responses in the form of the Gemini C<generateContent>
API. Everything is a decoded Perl structure: the caller handles JSON and HTTP.

=head1 METHODS
>>>>>>> upstream/main

=head2 new

=for ref

<<<<<<< HEAD
C<new> in L<PDL::ML::Serve::Adapter::Gemini> (PDL::ML::Serve::Adapter::Gemini public interface).
=======
Make an adapter.

=for usage

    my $adapter = PDL::ML::Serve::Adapter::Gemini->new;

Arguments are stored in the object but not used.
>>>>>>> upstream/main

=head2 request_to_internal

=for ref

<<<<<<< HEAD
C<request_to_internal> in L<PDL::ML::Serve::Adapter::Gemini> (PDL::ML::Serve::Adapter::Gemini public interface).
=======
Take the messages and options out of a request.

=for usage

    my ($payload, $options) = $adapter->request_to_internal($request);

The request is a hashref, or a hashref with the request under C<request>.
C<$payload> is an arrayref of messages with C<role> and C<parts>, made from
C<contents>. The C<systemInstruction> comes first, with the role C<system>. Roles
are in lower case, and a missing one is C<user>. Without C<contents>, the payload
is the string in C<prompt>, or an empty string.

C<$options> is a hashref with those of C<max_tokens>, C<temperature>, C<top_p>,
and C<top_k> that C<generationConfig> sets. It has a C<response_format> if there
is a C<responseSchema>, or if the C<responseMimeType> is C<application/json>. Its
C<mode> is C<json_schema>, with the normalized C<schema> and C<strict> set to 1,
or C<json_object>.

Dies if L<PDL::ML::Serve::Schema/new> does not accept the schema.
>>>>>>> upstream/main

=head2 internal_to_response

=for ref

<<<<<<< HEAD
C<internal_to_response> in L<PDL::ML::Serve::Adapter::Gemini> (PDL::ML::Serve::Adapter::Gemini public interface).
=======
Build the response for a complete answer.

=for usage

    my $response = $adapter->internal_to_response($text, {
        prompt_tokens     => 12,
        completion_tokens => 30,
        total_tokens      => 42,
    });

Returns a hashref with one candidate, whose C<finishReason> is always C<STOP>.
Token counts that are not given are 0.
>>>>>>> upstream/main

=head2 internal_to_stream_chunk

=for ref

<<<<<<< HEAD
C<internal_to_stream_chunk> in L<PDL::ML::Serve::Adapter::Gemini> (PDL::ML::Serve::Adapter::Gemini public interface).
=======
Build one piece of a streamed answer.

=for usage

    my $chunk = $adapter->internal_to_stream_chunk($text, $usage, $is_final);

Returns a hashref with one candidate. The C<finishReason> is C<STOP> if
C<$is_final> is true, and is left out otherwise. C<$usage> is a hashref as for
L</internal_to_response>. Without it there is no C<usageMetadata>.
>>>>>>> upstream/main

=head2 format_error

=for ref

<<<<<<< HEAD
C<format_error> in L<PDL::ML::Serve::Adapter::Gemini> (PDL::ML::Serve::Adapter::Gemini public interface).
=======
Build the response for a request that failed.

=for usage

    my $response = $adapter->format_error(429, 'waiting queue full');
    my $response = $adapter->format_error(500, 'model failed', 'INTERNAL');

The arguments are the HTTP status, a message, and the name of the status. The
message is C<request failed> by default. The name is C<RESOURCE_EXHAUSTED> for
429, C<UNAVAILABLE> for 503, and C<INVALID_ARGUMENT> for everything else, so give
it for other server errors.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.
>>>>>>> upstream/main

=cut
