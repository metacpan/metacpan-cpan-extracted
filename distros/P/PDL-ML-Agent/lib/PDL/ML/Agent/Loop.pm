package PDL::ML::Agent::Loop;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Time::HiRes qw(time);
use JSON::PP qw(encode_json);
use PDL::ML::Agent::Context;
use PDL::ML::Agent::ToolRegistry;

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    croak 'provider coderef or object required' unless defined $args{provider};
    return bless {
        provider  => $args{provider},
        tools     => $args{tools}     // PDL::ML::Agent::ToolRegistry->new,
        context   => $args{context}   // PDL::ML::Agent::Context->new,
        trace     => $args{trace},
        max_steps => $args{max_steps} // 12,
    }, $class;
}

sub run {
    my ($self, $prompt) = @_;
    $self->{context}->append({ role => 'user', content => $prompt });

    my $schemas = $self->{tools}->schemas;
    for my $step (1 .. $self->{max_steps}) {
        my $t0   = time();
        my ($resp, $err);
        {
            local $@;
            $resp = eval {
                ref($self->{provider}) eq 'CODE'
                    ? $self->{provider}->($self->{context}->messages, $schemas)
                    : $self->{provider}->chat($self->{context}->messages, tools => $schemas);
            };
            $err = $@;
        }
        my $dt = time() - $t0;
        if ($err) {
            $self->{trace}->record(step => $step, latency_s => $dt, error => '' . $err)
                if $self->{trace};
            croak $err;
        }

        $self->{trace}->record(
            step       => $step,
            latency_s  => $dt,
            tool_calls => scalar(@{ $resp->{tool_calls} // [] }),
        ) if $self->{trace};

        my $calls = $resp->{tool_calls};
        if (!$calls || !@$calls) {
            my $answer = $resp->{text} // '';
            $self->{context}->append({ role => 'assistant', content => $answer });
            return { status => 'completed', steps => $step, text => $answer };
        }

        $self->{context}->append({ role => 'assistant', content => $resp->{text} // '', tool_calls => $calls });
        for my $call (@$calls) {
            my $res = $self->{tools}->execute($call->{name}, $call->{arguments}, $self->{context});
            $self->{context}->append({
                role         => 'tool',
                tool_call_id => $call->{id} // $call->{name},
                name         => $call->{name},
                content      => encode_json($res),
            });
        }
    }

    return { status => 'max_steps_exceeded', steps => $self->{max_steps}, text => '' };
}

1;

=pod

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::Agent::Loop> (PDL::ML::Agent::Loop public interface).

=head2 run

=for ref

C<run> in L<PDL::ML::Agent::Loop> (PDL::ML::Agent::Loop public interface).

=cut
