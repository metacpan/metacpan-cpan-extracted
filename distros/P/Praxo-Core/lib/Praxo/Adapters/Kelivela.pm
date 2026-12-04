package Praxo::Adapters::Kelivela;

use strict;
use warnings;
use Praxo::Agent ();

sub open {
    my ($class, $endpoint, $token, $template_id, $template_version, $key) = @_;
    die 'idempotencyKey is required' unless defined $key && length $key;
    my $client = KelivelaOpen->new($endpoint, $token);
    my $sandbox = $client->create_sandbox($key, {
        templateId => $template_id,
        templateVersion => $template_version,
        ttlSeconds => 60,
        capabilities => ['files.read', 'files.write', 'commands.execute'],
        requirements => { network => 'deny', isolation => 'none' },
    });
    $sandbox = $client->wait_sandbox($sandbox->{id}, 30, 0);
    die "kelivela: sandbox is $sandbox->{state}" unless $sandbox->{state} eq 'ready';
    return bless { client => $client, sandbox => $sandbox, cleanup => 'destroy' }, $class;
}

sub attach {
    my ($class, $endpoint, $token, $sandbox_id, $cleanup) = @_;
    my $client = KelivelaOpen->new($endpoint, $token);
    return bless {
        client => $client,
        sandbox => $client->attach_sandbox($sandbox_id),
        cleanup => $cleanup || 'destroy',
    }, $class;
}

sub tools {
    my ($self) = @_;
    my $client = $self->{client};
    my $id = $self->{sandbox}{id};
    return (
        Praxo::Agent::FuncTool->new('fs.read', 'Read a UTF-8 file from the remote sandbox.',
            sub {
                my ($args) = @_;
                my ($data) = $client->read_file($id, $args->{path});
                return { path => $args->{path}, content => $data };
            }),
        Praxo::Agent::FuncTool->new('fs.write', 'Write a UTF-8 file in the remote sandbox.',
            sub {
                my ($args) = @_;
                return $client->write_file($id, $args->{path}, $args->{content});
            }),
        Praxo::Agent::FuncTool->new('fs.list', 'List files in a remote sandbox directory.',
            sub {
                my ($args) = @_;
                return { entries => $client->list_entries($id, $args->{path} // '') };
            }),
        Praxo::Agent::FuncTool->new('fs.delete', 'Delete a file or directory in the remote sandbox.',
            sub {
                my ($args) = @_;
                $client->delete_file($id, $args->{path}, $args->{recursive} ? 1 : 0);
                return { path => $args->{path}, status => 'deleted' };
            }),
        Praxo::Agent::FuncTool->new('fs.execute', 'Execute a command in the remote sandbox.',
            sub {
                my ($args) = @_;
                my %body = (kind => 'command', argv => $args->{command},
                    timeoutMs => $args->{timeoutMs} // 30000);
                $body{dir} = $args->{cwd} if defined $args->{cwd} && length $args->{cwd};
                my $operation = $client->submit_operation($id, sprintf('%016x', int(rand(2**32))), \%body);
                my $result = $client->wait_operation($operation->{id}, 35);
                return {
                    exitCode => $result->{exitCode} // 0,
                    stdout => $result->{stdout} // '',
                    stderr => $result->{stderr} // '',
                };
            })
    );
}

sub close {
    my ($self) = @_;
    return $self->{sandbox} if $self->{cleanup} eq 'detach';
    $self->{client}->close_sandbox($self->{sandbox}{id}, sprintf('%016x', int(rand(2**32))));
    return $self->{client}->wait_sandbox_closed($self->{sandbox}{id}, 30);
}

1;
