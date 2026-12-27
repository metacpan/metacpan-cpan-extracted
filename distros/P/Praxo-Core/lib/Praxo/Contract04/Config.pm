package Praxo::Contract04::Config;

use strict;
use warnings;
use Praxo::Core ();
use Praxo::Agent ();
use Praxo::Candidate::Options ();
use Praxo::Candidate::Runner ();
use Praxo::Contract04::ConfigValidator ();
use Praxo::Contract04::StrictJson ();
use Praxo::Contract04::Assembly ();

sub _fail {
    my ($stage, $code, $message) = @_;
    die { diagnostics => [{ stage => $stage, code => $code, path => [], message => $message }] };
}

sub validate {
    my ($bytes, $options) = @_;
    return Praxo::Contract04::ConfigValidator::validate_bytes(
        $bytes, ($options // {})->{allow_no_policy});
}

sub load {
    my ($bytes, $bindings, $options) = @_;
    $options //= {};
    my $timeout = $options->{cleanup_timeout} // 2;
    _fail('semantics', 'CONFIG_LIMIT_EXCEEDS_CEILING', 'cleanup timeout must be 1..30 seconds')
        unless !ref($timeout) && "$timeout" =~ /\A[1-9][0-9]*\z/ && $timeout <= 30;
    my $diags = validate($bytes, $options);
    die { diagnostics => $diags } if @$diags;
    my $doc = Praxo::Contract04::StrictJson::to_plain(
        Praxo::Contract04::ConfigValidator::parse_bytes($bytes));
    _fail('semantics', 'CONFIG_CONTRACT_UNSUPPORTED', 'exact installed contract required')
        unless $doc->{contractVersion} eq ($options->{installed_contract} // Praxo::Core::spec_version());
    my $agent = $doc->{agent};
    for my $cap (@{ $agent->{requirements} // [] }) {
        _fail('semantics', 'CONFIG_CAPABILITY_UNSUPPORTED', 'mandatory capability unavailable')
            unless $bindings->{supports_capability} && $bindings->{supports_capability}->($cap);
    }
    my $limit = $agent->{limits}{maxSteps} // 8;
    _fail('semantics', 'CONFIG_LIMIT_EXCEEDS_CEILING', 'maxSteps exceeds host ceiling')
        if defined($options->{max_steps_ceiling}) && $limit > $options->{max_steps_ceiling};
    my $report = { extensions => [], skipped_extensions => [],
        mcp_servers => [], skipped_mcp_servers => [] };
    my @extensions;
    for my $extension (@{ $doc->{extensions} // [] }) {
        my $id = $extension->{id};
        if (!$bindings->{supports_extension} || !$bindings->{supports_extension}->($id)) {
            _fail('semantics', 'CONFIG_EXTENSION_UNSUPPORTED', 'required extension unavailable')
                if !exists($extension->{required}) || $extension->{required};
            push @{ $report->{skipped_extensions} }, $id;
            next;
        }
        _fail('binding', 'CONFIG_EXTENSION_UNRESOLVED', 'extension activation unavailable')
            unless $bindings->{extension};
        $bindings->{plan_extension}->($id, $extension->{config} // {}) if $bindings->{plan_extension};
        push @extensions, $extension;
    }
    my @servers;
    for my $server (@{ $doc->{mcpServers} // [] }) {
        my $bound = $bindings->{mcp_server}
            ? $bindings->{mcp_server}->($server->{id}, $server->{binding}) : undef;
        if (!defined $bound) {
            _fail('binding', 'CONFIG_BINDING_UNRESOLVED', 'required MCP binding absent')
                if !exists($server->{required}) || $server->{required};
            push @{ $report->{skipped_mcp_servers} }, $server->{id};
            next;
        }
        _fail('binding', 'CONFIG_BINDING_UNRESOLVED', 'MCP identity mismatch')
            unless ref($bound) eq 'HASH' && ($bound->{id} // '') eq $server->{id}
                && ($bound->{binding} // '') eq $server->{binding};
        my %caps = map { $_ => 1 } @{ $bound->{capabilities} // [] };
        for my $cap (@{ $server->{capabilities} // [] }) {
            _fail('binding', 'CONFIG_BINDING_UNRESOLVED', 'MCP capability mismatch') unless $caps{$cap};
        }
        push @servers, { %$bound };
    }
    my ($model, $registry, $policy);
    eval {
        $model = $bindings->{model}->($agent->{model}{adapter}, $agent->{model}{model});
        die 'model absent' unless $model;
        $registry = Praxo::Agent::ToolRegistry->new();
        for my $item (@{ $agent->{tools} // [] }) {
            my $tool = $bindings->{tool}->($item->{name}, $item->{binding});
            die 'tool mismatch' unless $tool && $tool->name eq $item->{name};
            $registry->register($tool);
        }
        my $spec = $agent->{governance}{policy};
        if ($spec->{mode} eq 'required') {
            $policy = $bindings->{policy}->($spec->{binding});
            die 'policy absent' unless ref($policy) eq 'CODE';
        }
        1;
    } or _fail('binding', 'CONFIG_BINDING_UNRESOLVED', 'host dependency unresolved');
    my $result = Praxo::Candidate::Options->new($model);
    $result->{tools} = $registry;
    $result->{policy} = $policy;
    $result->{allow_no_policy} = $policy ? 0 : 1;
    my $scope = $agent->{governance}{toolScope};
    $result->{allowed_tools} = $scope->{mode} eq 'none' ? []
        : $scope->{mode} eq 'named' ? [@{ $scope->{names} }]
        : [map { $_->{name} } @{ $agent->{tools} // [] }];
    $result->{max_steps} = $limit;
    my @leases;
    my $ok = eval {
        for my $server (@servers) {
            my $resource = $server->{open} ? $server->{open}->() : $server->{resource};
            push @leases, { resource => $resource, close => $server->{close},
                owned => $server->{owned} ? 1 : 0 };
            push @{ $report->{mcp_servers} }, $server->{id};
        }
        for my $extension (@extensions) {
            $bindings->{extension}->($extension->{id}, $extension->{config} // {});
            push @{ $report->{extensions} }, $extension->{id};
        }
        1;
    };
    if (!$ok) {
        my $primary = $@;
        Praxo::Contract04::Assembly::_close(\@leases, $options->{cleanup_timeout} // 2);
        die $primary if ref($primary) eq 'HASH';
        _fail('binding', 'CONFIG_EXTENSION_UNRESOLVED', 'activation failed');
    }
    return Praxo::Contract04::Assembly->new(
        Praxo::Candidate::Runner->new($result), $report, \@leases,
        $options->{cleanup_timeout} // 2);
}

1;
