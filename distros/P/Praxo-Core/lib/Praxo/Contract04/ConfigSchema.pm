package Praxo::Contract04::ConfigSchema;

use strict;
use warnings;
use Praxo::Json ();
use Praxo::Contract04::StrictJson ();

our $VERSION = '0.21.0';
use constant MAX_PORTABLE_INT => 2_147_483_647;
use constant API_VERSION => 'praxo.config/v1';
use constant MCP_ID => qr/\A[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+\z/;
use constant EXTENSION_ID => qr/\A[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+\z/;

sub schema_diagnostics {
    my ($document) = @_;
    my @out;
    if (ref($document) ne 'HASH') {
        push @out, _diag([], 'root must be an object');
        return \@out;
    }
    _check_root(\@out, $document);
    _check_agent(\@out, $document->{agent}) if exists $document->{agent};
    _check_extensions(\@out, $document->{extensions}) if exists $document->{extensions};
    _check_mcp_servers(\@out, $document->{mcpServers}) if exists $document->{mcpServers};
    return \@out;
}

sub portable_int {
    my ($value, $min) = @_;
    $min = 0 unless defined $min;
    return Praxo::Contract04::StrictJson::is_portable_int($value, $min) ? 1 : 0;
}

sub _diag {
    my ($path, $message) = @_;
    return {
        stage => 'schema', code => 'CONFIG_SCHEMA_INVALID',
        path => [ @$path ], message => $message,
    };
}

sub _add {
    my ($out, $path, $message) = @_;
    push @$out, _diag($path, $message);
}

sub _nonempty {
    my ($value) = @_;
    return defined($value) && !ref($value) && length($value) > 0 ? 1 : 0;
}

sub _check_keys {
    my ($out, $obj, $allowed, $required, $path) = @_;
    my %allowed = map { $_ => 1 } @$allowed;
    for my $key (@$required) {
        _add($out, [ @$path, $key ], 'required field is missing') unless exists $obj->{$key};
    }
    for my $key (sort keys %$obj) {
        _add($out, [ @$path, $key ], 'unknown field') unless $allowed{$key};
    }
}

sub _check_root {
    my ($out, $doc) = @_;
    _check_keys($out, $doc,
        [qw(apiVersion contractVersion agent extensions mcpServers)],
        [qw(apiVersion contractVersion agent)], []);
    _add($out, ['apiVersion'], 'unsupported apiVersion')
        unless defined($doc->{apiVersion}) && !ref($doc->{apiVersion})
            && $doc->{apiVersion} eq API_VERSION;
    my $cv = $doc->{contractVersion};
    _add($out, ['contractVersion'], 'contractVersion must be a semantic version string')
        unless defined($cv) && !ref($cv) && $cv =~ /\A[0-9]+\.[0-9]+\.[0-9]+\z/;
}

sub _check_agent {
    my ($out, $agent) = @_;
    unless (ref($agent) eq 'HASH') {
        _add($out, ['agent'], 'agent must be an object');
        return;
    }
    _check_keys($out, $agent, [qw(model governance tools limits requirements)],
        [qw(model governance)], ['agent']);
    _check_model($out, $agent->{model}) if exists $agent->{model};
    _check_governance($out, $agent->{governance}) if exists $agent->{governance};
    _check_tools($out, $agent->{tools}) if exists $agent->{tools};
    _check_limits($out, $agent->{limits}) if exists $agent->{limits};
    _check_requirements($out, $agent->{requirements}) if exists $agent->{requirements};
}

sub _check_model {
    my ($out, $model) = @_;
    my $path = ['agent', 'model'];
    unless (ref($model) eq 'HASH') {
        _add($out, $path, 'model must be an object');
        return;
    }
    _check_keys($out, $model, [qw(adapter model baseUrl credentials timeoutMs)],
        [qw(adapter model)], $path);
    for my $field (qw(adapter model)) {
        _add($out, [@$path, $field], "$field must be a non-empty string")
            unless _nonempty($model->{$field});
    }
    if (exists $model->{baseUrl}) {
        _add($out, [@$path, 'baseUrl'], 'baseUrl must be an http(s) uri')
            unless _valid_base_url($model->{baseUrl});
    }
    _check_credentials($out, $model->{credentials}, [@$path, 'credentials'])
        if exists $model->{credentials};
    _add($out, [@$path, 'timeoutMs'], 'timeoutMs outside range')
        if exists $model->{timeoutMs} && !portable_int($model->{timeoutMs}, 1);
}

sub _valid_base_url {
    my ($value) = @_;
    return 0 unless _nonempty($value);
    return 0 unless $value =~ m{\Ahttps?://}i;
    return 0 if $value =~ /[\s\x00-\x1f]/;
    return $value =~ m{\Ahttps?://[^\s/?#]+}i ? 1 : 0;
}

sub _check_credentials {
    my ($out, $credentials, $path) = @_;
    unless (ref($credentials) eq 'HASH') {
        _add($out, $path, 'credentials must be an object');
        return;
    }
    _check_keys($out, $credentials, ['apiKeyEnv'], ['apiKeyEnv'], $path);
    my $key = $credentials->{apiKeyEnv};
    _add($out, [@$path, 'apiKeyEnv'], 'apiKeyEnv must be an environment variable name')
        unless defined($key) && !ref($key) && $key =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
}

sub _check_governance {
    my ($out, $governance) = @_;
    my $path = ['agent', 'governance'];
    unless (ref($governance) eq 'HASH') {
        _add($out, $path, 'governance must be an object');
        return;
    }
    _check_keys($out, $governance, [qw(policy toolScope)], ['toolScope'], $path);
    _check_policy($out, $governance->{policy}, [@$path, 'policy']) if exists $governance->{policy};
    _check_tool_scope($out, $governance->{toolScope}, [@$path, 'toolScope']) if exists $governance->{toolScope};
}

sub _check_policy {
    my ($out, $policy, $path) = @_;
    unless (ref($policy) eq 'HASH') {
        _add($out, $path, 'policy must be an object');
        return;
    }
    _check_keys($out, $policy, [qw(mode binding)], ['mode'], $path);
    my $mode = $policy->{mode};
    my $mode_ok = defined($mode) && !ref($mode) && ($mode eq 'required' || $mode eq 'none');
    _add($out, [@$path, 'mode'], 'unsupported policy mode') unless $mode_ok;
    _add($out, [@$path, 'binding'], 'binding must be a non-empty string')
        if exists($policy->{binding}) && !_nonempty($policy->{binding});
    if (defined($mode) && !ref($mode) && $mode eq 'required') {
        _add($out, [@$path, 'binding'], 'required policy needs a binding')
            unless exists $policy->{binding};
    } elsif (exists $policy->{binding}) {
        _add($out, [@$path, 'binding'], 'binding is not permitted for this policy mode');
    }
}

sub _check_tool_scope {
    my ($out, $scope, $path) = @_;
    unless (ref($scope) eq 'HASH') {
        _add($out, $path, 'toolScope must be an object');
        return;
    }
    _check_keys($out, $scope, [qw(mode names)], ['mode'], $path);
    my $mode = $scope->{mode};
    my $mode_ok = defined($mode) && !ref($mode)
        && ($mode eq 'none' || $mode eq 'named' || $mode eq 'all-registered');
    _add($out, [@$path, 'mode'], 'unsupported tool scope mode') unless $mode_ok;
    if (exists $scope->{names}) {
        my $names = $scope->{names};
        my $valid = ref($names) eq 'ARRAY' && @$names ? 1 : 0;
        if ($valid) {
            my %seen;
            for my $name (@$names) {
                $valid = 0 if !_nonempty($name) || $seen{$name}++;
            }
        }
        _add($out, [@$path, 'names'], 'names must be a non-empty unique array of strings')
            unless $valid;
    }
    if (defined($mode) && !ref($mode) && $mode eq 'named') {
        _add($out, [@$path, 'names'], 'named scope requires names') unless exists $scope->{names};
    } elsif (exists $scope->{names}) {
        _add($out, [@$path, 'names'], 'names are not permitted for this scope mode');
    }
}

sub _check_tools {
    my ($out, $tools) = @_;
    my $path = ['agent', 'tools'];
    unless (ref($tools) eq 'ARRAY') {
        _add($out, $path, 'tools must be an array');
        return;
    }
    for my $i (0 .. $#$tools) {
        my $item = $tools->[$i];
        my $epath = [@$path, $i];
        unless (ref($item) eq 'HASH') {
            _add($out, $epath, 'tool entry must be an object');
            next;
        }
        _check_keys($out, $item, [qw(name binding)], [qw(name binding)], $epath);
        for my $field (qw(name binding)) {
            _add($out, [@$epath, $field], "$field must be a non-empty string")
                unless _nonempty($item->{$field});
        }
    }
}

sub _check_limits {
    my ($out, $limits) = @_;
    my $path = ['agent', 'limits'];
    unless (ref($limits) eq 'HASH') {
        _add($out, $path, 'limits must be an object');
        return;
    }
    _check_keys($out, $limits, ['maxSteps'], [], $path);
    _add($out, [@$path, 'maxSteps'], 'maxSteps outside range')
        if exists($limits->{maxSteps}) && !portable_int($limits->{maxSteps}, 1);
}

sub _check_requirements {
    my ($out, $reqs) = @_;
    my $path = ['agent', 'requirements'];
    unless (ref($reqs) eq 'ARRAY') {
        _add($out, $path, 'requirements must be an array');
        return;
    }
    my %seen;
    for my $i (0 .. $#$reqs) {
        my $r = $reqs->[$i];
        unless (defined($r) && !ref($r) && $r =~ /\A[a-z0-9][a-z0-9.-]*\z/) {
            _add($out, [@$path, $i], 'invalid capability identifier');
            next;
        }
        _add($out, [$path->[0], $path->[1]], 'requirements must be unique') if $seen{$r}++;
    }
}

sub _check_extensions {
    my ($out, $extensions) = @_;
    my $path = ['extensions'];
    unless (ref($extensions) eq 'ARRAY') {
        _add($out, $path, 'extensions must be an array');
        return;
    }
    for my $i (0 .. $#$extensions) {
        my $ext = $extensions->[$i];
        my $epath = [@$path, $i];
        unless (ref($ext) eq 'HASH') {
            _add($out, $epath, 'extension must be an object');
            next;
        }
        _check_keys($out, $ext, [qw(id required config)], ['id'], $epath);
        my $id = $ext->{id};
        _add($out, [@$epath, 'id'], 'invalid extension id')
            unless defined($id) && !ref($id) && $id =~ EXTENSION_ID;
        _add($out, [@$epath, 'required'], 'required must be a boolean')
            if exists($ext->{required}) && !Praxo::Json::is_bool($ext->{required});
        _add($out, [@$epath, 'config'], 'extension config must be an object')
            if exists($ext->{config}) && ref($ext->{config}) ne 'HASH';
    }
}

sub _check_mcp_servers {
    my ($out, $servers) = @_;
    my $path = ['mcpServers'];
    unless (ref($servers) eq 'ARRAY') {
        _add($out, $path, 'mcpServers must be an array');
        return;
    }
    my %allowed_caps = map { $_ => 1 } qw(tools.list tools.call tools.read);
    for my $i (0 .. $#$servers) {
        my $server = $servers->[$i];
        my $epath = [@$path, $i];
        unless (ref($server) eq 'HASH') {
            _add($out, $epath, 'MCP server must be an object');
            next;
        }
        _check_keys($out, $server, [qw(id transport required capabilities binding)],
            [qw(id transport binding)], $epath);
        my $id = $server->{id};
        _add($out, [@$epath, 'id'], 'invalid MCP server id')
            unless defined($id) && !ref($id) && $id =~ MCP_ID;
        _add($out, [@$epath, 'transport'], 'transport must be host-bound')
            unless defined($server->{transport}) && !ref($server->{transport})
                && $server->{transport} eq 'host-bound';
        _add($out, [@$epath, 'required'], 'required must be a boolean')
            if exists($server->{required}) && !Praxo::Json::is_bool($server->{required});
        _add($out, [@$epath, 'binding'], 'binding must be a non-empty string')
            unless _nonempty($server->{binding});
        next unless exists $server->{capabilities};
        my $caps = $server->{capabilities};
        my $valid = ref($caps) eq 'ARRAY' ? 1 : 0;
        if ($valid) {
            my %seen;
            for my $cap (@$caps) {
                if (!defined($cap) || ref($cap) || !$allowed_caps{$cap} || $seen{$cap}++) {
                    $valid = 0;
                }
            }
        }
        _add($out, [@$epath, 'capabilities'], 'unsupported or duplicate MCP capability')
            unless $valid;
    }
}

1;

=head1 NAME

Praxo::Contract04::ConfigSchema - Schema validation for praxo.config/v1 on contract 0.4.0

=cut
