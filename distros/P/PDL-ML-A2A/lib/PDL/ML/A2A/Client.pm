package PDL::ML::A2A::Client;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use HTTP::Tiny;
use JSON::PP qw(encode_json decode_json);
use PDL::ML::A2A::AgentCard;

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    croak 'base_url is required' unless defined $args{base_url} && length $args{base_url};
    (my $base = $args{base_url}) =~ s{/$}{};
    return bless {
        base_url => $base,
        http     => $args{http} // HTTP::Tiny->new(timeout => 30, verify_SSL => 1),
        next_id  => 1,
    }, $class;
}

sub fetch_agent_card {
    my ($self) = @_;
    my $res = $self->{http}->get($self->{base_url} . '/.well-known/agent.json');
    croak 'Failed to fetch AgentCard: ' . $res->{status} unless $res->{success};
    return PDL::ML::A2A::AgentCard->from_json($res->{content});
}

sub rpc {
    my ($self, $method, $params) = @_;
    my $req = {
        jsonrpc => '2.0',
        id      => $self->{next_id}++,
        method  => $method,
        params  => $params // {},
    };
    my $res = $self->{http}->post($self->{base_url} . '/', {
        headers => { 'Content-Type' => 'application/json' },
        content => encode_json($req),
    });
    croak 'A2A HTTP error: ' . $res->{status} unless $res->{success};
    my $data = decode_json($res->{content});
    croak 'A2A RPC error: ' . ($data->{error}{message} // 'unknown') if $data->{error};
    return $data->{result};
}

sub send_task   { my ($self, $params) = @_; return $self->rpc('tasks/send', $params); }
sub get_task    { my ($self, $id)     = @_; return $self->rpc('tasks/get', { id => $id }); }
sub cancel_task { my ($self, $id)     = @_; return $self->rpc('tasks/cancel', { id => $id }); }

1;

=pod

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::A2A::Client> (PDL::ML::A2A::Client public interface).

=head2 fetch_agent_card

=for ref

C<fetch_agent_card> in L<PDL::ML::A2A::Client> (PDL::ML::A2A::Client public interface).

=head2 rpc

=for ref

C<rpc> in L<PDL::ML::A2A::Client> (PDL::ML::A2A::Client public interface).

=head2 send_task

=for ref

C<send_task> in L<PDL::ML::A2A::Client> (PDL::ML::A2A::Client public interface).

=head2 get_task

=for ref

C<get_task> in L<PDL::ML::A2A::Client> (PDL::ML::A2A::Client public interface).

=head2 cancel_task

=for ref

C<cancel_task> in L<PDL::ML::A2A::Client> (PDL::ML::A2A::Client public interface).

=cut
