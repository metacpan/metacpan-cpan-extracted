package PDL::ML::Serve::Adapter::Gemini;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use PDL::ML::Serve::Schema;

our $VERSION = '0.017';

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
