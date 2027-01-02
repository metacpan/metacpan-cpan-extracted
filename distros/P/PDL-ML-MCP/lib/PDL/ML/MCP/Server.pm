package PDL::ML::MCP::Server;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use IO::Handle;
use JSON::PP qw(encode_json decode_json);

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    return bless {
        name    => $args{name}    // 'pdl-ml-mcp',
        version => $args{version} // $VERSION,
        tools   => {},
    }, $class;
}

sub register_tool {
    my ($self, %spec) = @_;
    my $name = $spec{name} or croak 'tool name required';
    my $cb   = $spec{cb}   or croak 'tool cb coderef required';
    $self->{tools}{$name} = {
        name        => $name,
        description => $spec{description} // '',
        inputSchema => $spec{input_schema} // { type => 'object', properties => {} },
        cb          => $cb,
    };
    return $self;
}

sub handle_message {
    my ($self, $msg) = @_;
    $msg = decode_json($msg) unless ref($msg) eq 'HASH';
    my $is_notification = !exists $msg->{id};
    my $id              = $msg->{id};
    my $method          = $msg->{method} // '';
    my $params          = $msg->{params} // {};

    # JSON-RPC 2.0 notifications (e.g. notifications/initialized) must not receive a response
    return if $is_notification;

    if ($method eq 'initialize') {
        return {
            jsonrpc => '2.0',
            id      => $id,
            result  => {
                protocolVersion => '2024-11-05',
                capabilities    => { tools => {} },
                serverInfo      => { name => $self->{name}, version => $self->{version} },
            },
        };
    }

    if ($method eq 'tools/list') {
        my @list = map {
            my $t = $self->{tools}{$_};
            {
                name        => $t->{name},
                description => $t->{description},
                inputSchema => $t->{inputSchema},
            };
        } sort keys %{ $self->{tools} };
        return {
            jsonrpc => '2.0',
            id      => $id,
            result  => { tools => \@list },
        };
    }

    if ($method eq 'tools/call') {
        my $name = $params->{name} // '';
        my $tool = $self->{tools}{$name};
        if (!$tool) {
            return {
                jsonrpc => '2.0',
                id      => $id,
                error   => { code => -32602, message => "Unknown tool '$name'" },
            };
        }
        my ($out, $err);
        {
            local $@;
            $out = eval { $tool->{cb}->($params->{arguments} // {}) };
            $err = $@;
        }
        if ($err) {
            return {
                jsonrpc => '2.0',
                id      => $id,
                error   => { code => -32000, message => '' . $err },
            };
        }
        my $text = ref($out) ? encode_json($out) : ($out // '');
        return {
            jsonrpc => '2.0',
            id      => $id,
            result  => { content => [ { type => 'text', text => $text } ] },
        };
    }

    return {
        jsonrpc => '2.0',
        id      => $id,
        error   => { code => -32601, message => "Method not found: $method" },
    };
}

sub run_stdio {
    my ($self, $in_fh, $out_fh) = @_;
    $in_fh  //= \*STDIN;
    $out_fh //= \*STDOUT;
    $out_fh->autoflush(1);
    while (my $line = <$in_fh>) {
        next unless $line =~ /\S/;
        my ($resp, $err);
        {
            local $@;
            $resp = eval { $self->handle_message($line) };
            $err  = $@;
        }
        if ($err) {
            $resp = { jsonrpc => '2.0', id => undef, error => { code => -32700, message => '' . $err } };
        }
        print {$out_fh} encode_json($resp) . "\n" if defined $resp;
    }
    return 1;
}

1;

__END__

=head1 NAME

PDL::ML::MCP::Server - Pure-Perl Model Context Protocol (MCP) stdio server for PDL::ML

=head1 SYNOPSIS

    use PDL::ML::MCP::Server;

    my $srv = PDL::ML::MCP::Server->new(name => 'pdl-ml-mcp', version => '0.001');
    $srv->register_tool(
        name         => 'add',
        description  => 'Add two numbers',
        input_schema => { type => 'object', properties => { a => { type => 'number' }, b => { type => 'number' } } },
        cb           => sub { my ($args) = @_; return $args->{a} + $args->{b}; },
    );
    $srv->run_stdio;  # reads JSON-RPC 2.0 lines from STDIN, writes to STDOUT

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::MCP::Server> (Pure-Perl Model Context Protocol (MCP) stdio server for PDL::ML).

=head2 register_tool

=for ref

C<register_tool> in L<PDL::ML::MCP::Server> (Pure-Perl Model Context Protocol (MCP) stdio server for PDL::ML).

=head2 handle_message

=for ref

C<handle_message> in L<PDL::ML::MCP::Server> (Pure-Perl Model Context Protocol (MCP) stdio server for PDL::ML).

=head2 run_stdio

=for ref

C<run_stdio> in L<PDL::ML::MCP::Server> (Pure-Perl Model Context Protocol (MCP) stdio server for PDL::ML).

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
