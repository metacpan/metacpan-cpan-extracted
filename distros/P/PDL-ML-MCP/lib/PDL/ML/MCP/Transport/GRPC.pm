package PDL::ML::MCP::Transport::GRPC;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use JSON::PP qw(encode_json decode_json);

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    croak 'server => $mcp_server is required' unless defined $args{server};
    return bless {
        server       => $args{server},
        service_name => $args{service_name} // 'pdl.ml.mcp.v1.MCPService',
    }, $class;
}

sub service_name { $_[0]->{service_name} }

sub rpc_methods {
    my ($self) = @_;
    return {
        Initialize => sub { $self->handle_unary('initialize', $_[0]) },
        ListTools  => sub { $self->handle_unary('tools/list', $_[0]) },
        CallTool   => sub { $self->handle_unary('tools/call', $_[0]) },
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
        croak 'gRPC MCP error (' . ($resp->{error}{code} // -32000) . '): ' . ($resp->{error}{message} // 'unknown');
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

=pod

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::MCP::Transport::GRPC> (PDL::ML::MCP::Transport::GRPC public interface).

=head2 service_name

=for ref

C<service_name> in L<PDL::ML::MCP::Transport::GRPC> (PDL::ML::MCP::Transport::GRPC public interface).

=head2 rpc_methods

=for ref

C<rpc_methods> in L<PDL::ML::MCP::Transport::GRPC> (PDL::ML::MCP::Transport::GRPC public interface).

=head2 handle_unary

=for ref

C<handle_unary> in L<PDL::ML::MCP::Transport::GRPC> (PDL::ML::MCP::Transport::GRPC public interface).

=head2 register_with_grpc_server

=for ref

C<register_with_grpc_server> in L<PDL::ML::MCP::Transport::GRPC> (PDL::ML::MCP::Transport::GRPC public interface).

=cut
