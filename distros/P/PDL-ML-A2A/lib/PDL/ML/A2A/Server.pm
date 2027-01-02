package PDL::ML::A2A::Server;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use JSON::PP qw(decode_json);

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    return bless {
        agent_card => $args{agent_card},
        handler    => $args{handler} // sub { my ($task) = @_; return { text => 'ok' }; },
        tasks      => {},
        next_id    => 1,
    }, $class;
}

sub agent_card { $_[0]->{agent_card} }

sub handle_message {
    my ($self, $msg) = @_;
    if (ref($msg) ne 'HASH') {
        my $err;
        {
            local $@;
            $msg = eval { decode_json($msg) };
            $err = $@;
        }
        return { jsonrpc => '2.0', id => undef, error => { code => -32700, message => '' . $err } }
            if $err || ref($msg) ne 'HASH';
    }
    my $id     = $msg->{id};
    my $method = $msg->{method} // '';
    my $params = $msg->{params} // {};

    if ($method eq 'tasks/send') {
        my $task_id = $params->{id} // ('task-' . $self->{next_id}++);
        my $task = {
            id       => $task_id,
            status   => { state => 'working' },
            message  => $params->{message} // {},
            artifacts => [],
        };
        $self->{tasks}{$task_id} = $task;

        my ($out, $err);
        {
            local $@;
            $out = eval { $self->{handler}->($task) };
            $err = $@;
        }
        if ($err) {
            $task->{status} = { state => 'failed', message => '' . $err };
        } else {
            my $text = ref($out) eq 'HASH' ? ($out->{text} // '') : ($out // '');
            push @{ $task->{artifacts} }, { parts => [ { type => 'text', text => $text } ] };
            $task->{status} = { state => 'completed' };
        }
        return { jsonrpc => '2.0', id => $id, result => $task };
    }

    if ($method eq 'tasks/get') {
        my $tid  = $params->{id} // '';
        my $task = $self->{tasks}{$tid};
        return $task
            ? { jsonrpc => '2.0', id => $id, result => $task }
            : { jsonrpc => '2.0', id => $id, error => { code => -32001, message => "Task not found: $tid" } };
    }

    if ($method eq 'tasks/cancel') {
        my $tid  = $params->{id} // '';
        my $task = $self->{tasks}{$tid};
        return { jsonrpc => '2.0', id => $id, error => { code => -32001, message => "Task not found: $tid" } }
            unless $task;
        my $st = $task->{status}{state} // '';
        if ($st eq 'completed' || $st eq 'failed') {
            return { jsonrpc => '2.0', id => $id, error => { code => -32002, message => "Task '$tid' is already $st" } };
        }
        $task->{status} = { state => 'canceled' };
        return { jsonrpc => '2.0', id => $id, result => $task };
    }

    return {
        jsonrpc => '2.0',
        id      => $id,
        error   => { code => -32601, message => "Method not found: $method" },
    };
}

1;

=pod

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::A2A::Server> (PDL::ML::A2A::Server public interface).

=head2 agent_card

=for ref

C<agent_card> in L<PDL::ML::A2A::Server> (PDL::ML::A2A::Server public interface).

=head2 handle_message

=for ref

C<handle_message> in L<PDL::ML::A2A::Server> (PDL::ML::A2A::Server public interface).

=cut
