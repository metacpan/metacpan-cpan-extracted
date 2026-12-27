package Praxo::Experimental::PortableConfig;

use strict;
use warnings;

sub load {
    my ($data, $bindings, $options) = @_;
    $options ||= {};
    my $diagnostics = validate($data, $options);
    die _error(@$diagnostics) if @$diagnostics;
    my $document = _parse($data);
    die _failure('CONFIG_CONTRACT_UNSUPPORTED', ['contractVersion'], 'legacy loader requires 0.3.0')
        unless $document->{contractVersion} eq '0.3.0';
    my $agent = $document->{agent};
    my $report = { extensions => [], skipped_extensions => [],
        mcp_servers => [], skipped_mcp_servers => [] };
    my $resolver = $bindings->{mcp_server} // sub { undef };
    my $servers = $document->{mcpServers} // [];
    for my $index (0 .. $#$servers) {
        my $server = $servers->[$index];
        my $required = !_has($server, 'required') || $server->{required};
        my $instance = $resolver->($server->{id}, $server->{binding});
        my $matched = ref($instance) eq 'HASH'
            && defined($instance->{id}) && $instance->{id} eq $server->{id}
            && defined($instance->{binding}) && $instance->{binding} eq $server->{binding};
        if (!$matched) {
            die _binding_failure('CONFIG_BINDING_UNRESOLVED', ['mcpServers', "$index"],
                'MCP server binding is not supplied by the host') if $required;
            push @{ $report->{skipped_mcp_servers} }, $server->{id};
            next;
        }
        my %supplied = map { $_ => 1 } @{ $instance->{capabilities} // [] };
        my $missing = grep { !$supplied{$_} } @{ $server->{capabilities} // [] };
        if ($missing) {
            die _binding_failure('CONFIG_BINDING_UNRESOLVED', ['mcpServers', "$index", 'capabilities'],
                'MCP server capability is not supplied by the host') if $required;
            push @{ $report->{skipped_mcp_servers} }, $server->{id};
            next;
        }
        push @{ $report->{mcp_servers} }, $server->{id};
    }
    for my $requirement (@{ $agent->{requirements} // [] }) {
        die _failure('CONFIG_CAPABILITY_UNSUPPORTED', ['agent', 'requirements'],
            'mandatory capability is not supported by the selected implementation')
            unless $bindings->{supports_capability}->($requirement);
    }
    my @pending_extensions;
    for my $extension (@{ $document->{extensions} // [] }) {
        my $id = $extension->{id};
        my $required = !_has($extension, 'required') || $extension->{required};
        if (!$bindings->{supports_extension}->($id)) {
            die _failure('CONFIG_EXTENSION_UNSUPPORTED', ['extensions'],
                'required extension is not supported by the selected implementation') if $required;
            push @{ $report->{skipped_extensions} }, $id;
            next;
        }
        push @pending_extensions, [$id, $extension->{config} // {}];
    }
    my $model = $bindings->{model}->($agent->{model}{adapter}, $agent->{model}{model});
    my $registry = Praxo::Agent::ToolRegistry->new();
    for my $item (@{ $agent->{tools} // [] }) {
        my $tool = $bindings->{tool}->($item->{name}, $item->{binding});
        die _failure('CONFIG_BINDING_UNRESOLVED', ['agent', 'tools'],
            'declared tool binding is not supplied by the host') unless $tool->name eq $item->{name};
        $registry->register($tool);
    }
    my $governance = $agent->{governance};
    my $policy_spec = $governance->{policy};
    my $policy;
    if (ref($policy_spec) eq 'HASH' && defined($policy_spec->{mode}) && $policy_spec->{mode} eq 'required') {
        $policy = $bindings->{policy}->($policy_spec->{binding});
        die _failure('CONFIG_BINDING_UNRESOLVED', ['agent', 'governance', 'policy'],
            'policy binding is not supplied by the host') unless $policy;
    }
    for my $entry (@pending_extensions) {
        my ($id, $config) = @$entry;
        my $ok = eval { $bindings->{extension}->($id, $config); 1 };
        die _failure('CONFIG_EXTENSION_UNRESOLVED', ['extensions'],
            'extension binding is not supplied by the host') unless $ok;
        push @{ $report->{extensions} }, $id;
    }
    my $result = Praxo::Candidate::Options->new($model);
    $result->{tools} = $registry;
    $result->{policy} = $policy;
    my $scope = $governance->{toolScope};
    if ($scope->{mode} eq 'none') {
        $result->{allowed_tools} = [];
    } elsif ($scope->{mode} eq 'named') {
        $result->{allowed_tools} = [ @{ $scope->{names} } ];
    } else {
        $result->{allowed_tools} = undef;
        $result->{allow_all_tools} = 1;
    }
    $result->{allow_no_policy} = ref($policy_spec) eq 'HASH'
        && defined($policy_spec->{mode}) && $policy_spec->{mode} eq 'none' ? 1 : 0;
    my $limit = $agent->{limits} && defined($agent->{limits}{maxSteps}) ? $agent->{limits}{maxSteps} : 8;
    die _failure('CONFIG_LIMIT_EXCEEDS_CEILING', ['agent', 'limits', 'maxSteps'],
        'maxSteps exceeds the host ceiling')
        if defined($options->{max_steps_ceiling}) && $limit > $options->{max_steps_ceiling};
    $result->{max_steps} = $limit;
    return { options => $result, report => $report };
}

1;
