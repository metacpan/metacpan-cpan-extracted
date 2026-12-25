package PDL::ML::Serve::Adapter::OpenAI;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use JSON::PP ();
use PDL::ML::Serve::Schema;

our $VERSION = '0.017';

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
