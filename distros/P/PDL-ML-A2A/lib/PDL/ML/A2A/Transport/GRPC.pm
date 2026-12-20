package PDL::ML::A2A::Transport::GRPC;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use JSON::PP qw(decode_json);

our $VERSION = '0.001';

sub new {
    my ($class, %args) = @_;
    croak 'server => $a2a_server is required' unless defined $args{server};
    return bless {
        server       => $args{server},
        service_name => $args{service_name} // 'a2a.v1.A2AService',
    }, $class;
}

sub service_name { $_[0]->{service_name} }

sub rpc_methods {
    my ($self) = @_;
    return {
        SendTask   => sub { $self->handle_unary('tasks/send', $_[0]) },
        GetTask    => sub { $self->handle_unary('tasks/get', $_[0]) },
        CancelTask => sub { $self->handle_unary('tasks/cancel', $_[0]) },
    };
}

sub handle_unary {
    my ($self, $method, $payload) = @_;
    my $params = ref($payload) eq 'HASH'
        ? $payload
        : (defined $payload && length $payload ? decode_json($payload) : {});
    my $resp = $self->{server}->handle_message({
        jsonrpc => '2.0',
        id      => 1,
        method  => $method,
        params  => $params,
    });
    if ($resp->{error}) {
        croak 'gRPC A2A error (' . ($resp->{error}{code} // -32000) . '): ' . ($resp->{error}{message} // 'unknown');
    }
    return $resp->{result};
}

sub register_with_grpc_server {
    my ($self, $grpc_server) = @_;
    croak 'grpc_server object required' unless defined $grpc_server;
    my $methods = $self->rpc_methods;
    for my $rpc (sort keys %$methods) {
        my $full = '/' . $self->{service_name} . '/' . $rpc;
        if ($grpc_server->can('register_method')) {
            $grpc_server->register_method($full, $methods->{$rpc});
        } elsif ($grpc_server->can('add_handler')) {
            $grpc_server->add_handler($full, $methods->{$rpc});
        } else {
            croak 'grpc_server must implement register_method or add_handler';
        }
    }
    return 1;
}

1;
