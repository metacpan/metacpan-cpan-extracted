package PDL::ML::Serve::Adapter::OpenAI;

use 5.016;
use strict;
use warnings;

our $VERSION = '0.016';

my $_ID_SEQ = 0;

sub new {
    my ($class, %args) = @_;
    return bless {
        model => $args{model} // 'pdl-ml-local',
    }, $class;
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

1;
