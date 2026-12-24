package Praxo::Experimental::PortableConfig;

use strict;
use warnings;
use Encode ();
use JSON::PP ();
use Exporter 'import';
use Praxo::Agent ();
use Praxo::Candidate::Options ();
use Praxo::Json ();
use Praxo::Models ();

our @EXPORT_OK = qw(validate validate_file load);

my $API_VERSION = 'praxo.config/v1';
my $MAX_PORTABLE_INT = 2_147_483_647;
my $MAX_INPUT_BYTES = 1 << 20;
my $MAX_DEPTH = 64;

sub _diag {
    my ($stage, $code, $path, $message) = @_;
    return { stage => $stage, code => $code, path => $path, message => $message };
}

sub _error {
    my (@diagnostics) = @_;
    return { diagnostics => \@diagnostics };
}

sub _nonempty { defined $_[0] && !ref($_[0]) && length($_[0]) }

sub _has {
    my ($hash, $key) = @_;
    return ref($hash) eq 'HASH' && exists $hash->{$key};
}

sub _portable_int {
    my ($value) = @_;
    return 0 unless defined($value) && !ref($value);
    return 0 unless "$value" =~ /^[0-9]+$/;
    return $value >= 1 && $value <= $MAX_PORTABLE_INT;
}

sub _binding_safe {
    my ($value) = @_;
    return 0 unless _nonempty($value);
    return 0 if substr($value, 0, 1) eq '.';
    return 0 if index($value, '://') >= 0;
    return 0 if index($value, '/') >= 0;
    return 0 if index($value, '\\') >= 0;
    return 0 if index($value, ' ') >= 0;
    return 0 if index($value, "\t") >= 0;
    return 0 if index($value, "\n") >= 0;
    return 1;
}

sub _has_null {
    my ($value) = @_;
    return 1 unless defined $value;
    if (ref($value) eq 'HASH') {
        for my $item (values %$value) {
            return 1 if _has_null($item);
        }
    } elsif (ref($value) eq 'ARRAY') {
        for my $item (@$value) {
            return 1 if _has_null($item);
        }
    }
    return 0;
}

sub _has_nonfinite {
    my ($value) = @_;
    return 1 if !ref($value) && defined($value) && "$value" =~ /^(?:inf|-inf|nan)$/i;
    if (ref($value) eq 'HASH') {
        for my $item (values %$value) {
            return 1 if _has_nonfinite($item);
        }
    } elsif (ref($value) eq 'ARRAY') {
        for my $item (@$value) {
            return 1 if _has_nonfinite($item);
        }
    }
    return 0;
}

sub _scan {
    my ($text) = @_;
    my @stack;
    my $index = 0;
    my $length = length($text);
    my $finished = 0;
    while ($index < $length) {
        my $character = substr($text, $index, 1);
        if ($finished) {
            return 'trailing' unless $character =~ /\s/;
            $index++;
            next;
        }
        if ($character eq '"') {
            my $start = $index;
            my $finish = $index + 1;
            while ($finish < $length) {
                my $current = substr($text, $finish, 1);
                if ($current eq '\\') { $finish += 2; next; }
                last if $current eq '"';
                $finish++;
            }
            return 'ok' if $finish >= $length;
            my $raw = substr($text, $start, $finish - $start + 1);
            my $decoded = eval { JSON::PP->new->allow_nonref->decode($raw) };
            return 'ok' if $@ || ref($decoded);
            $index = $finish + 1;
            if (@stack) {
                my $top = $stack[-1];
                if ($top->{object} && $top->{expect}) {
                    my $lookahead = $index;
                    $lookahead++ while $lookahead < $length
                        && substr($text, $lookahead, 1) =~ /\s/;
                    if ($lookahead < $length && substr($text, $lookahead, 1) eq ':') {
                        return 'duplicate' if $top->{keys}{$decoded};
                        $top->{keys}{$decoded} = 1;
                        $top->{expect} = 0;
                    }
                }
            }
            next;
        }
        if ($character eq '{') {
            push @stack, { object => 1, keys => {}, expect => 1 };
        } elsif ($character eq '[') {
            push @stack, { object => 0, keys => {}, expect => 0 };
        } elsif ($character eq '}' || $character eq ']') {
            pop @stack;
            $finished = 1 unless @stack;
        } elsif ($character eq ',') {
            $stack[-1]{expect} = 1 if @stack && $stack[-1]{object};
        }
        $index++;
    }
    return 'ok';
}

sub _parse {
    my ($data) = @_;
    my $text;
    eval { $text = Encode::decode('UTF-8', $data, Encode::FB_CROAK); 1 }
        or die _error(_diag('parse', 'CONFIG_JSON_INVALID_UTF8', [], 'input is not valid UTF-8'));
    die _error(_diag('parse', 'CONFIG_JSON_TOO_LARGE', [], 'configuration exceeds the input limit'))
        if length(Encode::encode('UTF-8', $text)) > $MAX_INPUT_BYTES;
    my $status = _scan($text);
    die _error(_diag('parse', 'CONFIG_JSON_DUPLICATE_KEY', [], 'duplicate JSON object key'))
        if $status eq 'duplicate';
    die _error(_diag('parse', 'CONFIG_JSON_TRAILING', [], 'trailing data after the JSON object'))
        if $status eq 'trailing';
    my $document = eval { JSON::PP->new->allow_nonref->max_depth($MAX_DEPTH)->decode($text) };
    if ($@) {
        my $code = $@ =~ /depth/i ? 'CONFIG_JSON_TOO_DEEP' : 'CONFIG_JSON_INVALID';
        die _error(_diag('parse', $code, [], 'configuration is not valid JSON'));
    }
    die _error(_diag('parse', 'CONFIG_JSON_NOT_OBJECT', [], 'configuration must be a JSON object'))
        unless ref($document) eq 'HASH';
    die _error(_diag('parse', 'CONFIG_JSON_INVALID', [], 'non-finite numbers are not supported'))
        if _has_nonfinite($document);
    return $document;
}

sub _unknown {
    my ($out, $value, $allowed, $path) = @_;
    return unless ref($value) eq 'HASH';
    for my $key (keys %$value) {
        next if $allowed->{$key};
        push @$out, _diag('schema', 'CONFIG_SCHEMA_INVALID', [@$path, $key], 'unknown field');
    }
}

sub _schema_add {
    my ($out, $path, $message) = @_;
    push @$out, _diag('schema', 'CONFIG_SCHEMA_INVALID', $path, $message);
}

sub _schema {
    my ($document) = @_;
    my $out = [];
    _unknown($out, $document,
        { apiVersion => 1, contractVersion => 1, agent => 1, extensions => 1, mcpServers => 1 }, []);
    _schema_add($out, [], 'null is not a supported value') if _has_null($document);
    _schema_add($out, ['apiVersion'], 'unsupported apiVersion')
        unless defined($document->{apiVersion}) && $document->{apiVersion} eq $API_VERSION;
    _schema_add($out, ['contractVersion'], 'contractVersion must be a semantic version')
        unless defined($document->{contractVersion}) && !ref($document->{contractVersion})
            && $document->{contractVersion} =~ /^[0-9]+\.[0-9]+\.[0-9]+$/;
    my $agent = $document->{agent};
    unless (ref($agent) eq 'HASH') {
        _schema_add($out, ['agent'], 'agent is required');
        return $out;
    }
    _unknown($out, $agent,
        { model => 1, governance => 1, tools => 1, limits => 1, requirements => 1 }, ['agent']);

    my $model = ref($agent->{model}) eq 'HASH' ? $agent->{model} : {};
    _schema_add($out, ['agent', 'model'], 'model is required')
        unless ref($agent->{model}) eq 'HASH';
    _unknown($out, $model,
        { adapter => 1, model => 1, baseUrl => 1, credentials => 1, timeoutMs => 1 },
        ['agent', 'model']);
    _schema_add($out, ['agent', 'model', 'adapter'], 'adapter is required')
        unless _nonempty($model->{adapter});
    _schema_add($out, ['agent', 'model', 'model'], 'model is required')
        unless _nonempty($model->{model});
    if (_has($model, 'baseUrl')) {
        my $base = $model->{baseUrl};
        _schema_add($out, ['agent', 'model', 'baseUrl'], 'baseUrl must be an HTTP(S) URL')
            unless _nonempty($base)
                && (substr($base, 0, 7) eq 'http://' || substr($base, 0, 8) eq 'https://');
    }
    if (_has($model, 'credentials')) {
        my $credentials = $model->{credentials};
        if (ref($credentials) ne 'HASH') {
            _schema_add($out, ['agent', 'model', 'credentials'], 'credentials must be an object');
        } else {
            _unknown($out, $credentials, { apiKeyEnv => 1 }, ['agent', 'model', 'credentials']);
            _schema_add($out, ['agent', 'model', 'credentials', 'apiKeyEnv'],
                'apiKeyEnv must be an environment variable name')
                unless defined($credentials->{apiKeyEnv}) && !ref($credentials->{apiKeyEnv})
                    && $credentials->{apiKeyEnv} =~ /^[A-Za-z_][A-Za-z0-9_]*$/;
        }
    }
    if (_has($model, 'timeoutMs') && !_portable_int($model->{timeoutMs})) {
        _schema_add($out, ['agent', 'model', 'timeoutMs'], 'timeoutMs is outside the portable range');
    }

    my $governance = ref($agent->{governance}) eq 'HASH' ? $agent->{governance} : {};
    _schema_add($out, ['agent', 'governance'], 'governance is required')
        unless ref($agent->{governance}) eq 'HASH';
    _unknown($out, $governance, { policy => 1, toolScope => 1 }, ['agent', 'governance']);
    if (_has($governance, 'policy')) {
        my $policy = $governance->{policy};
        if (ref($policy) ne 'HASH') {
            _schema_add($out, ['agent', 'governance', 'policy'], 'policy must be an object');
        } else {
            _unknown($out, $policy, { mode => 1, binding => 1 }, ['agent', 'governance', 'policy']);
            if (defined($policy->{mode}) && $policy->{mode} eq 'required') {
                _schema_add($out, ['agent', 'governance', 'policy', 'binding'],
                    'required policy needs a binding') unless _nonempty($policy->{binding});
            } elsif (defined($policy->{mode}) && $policy->{mode} eq 'none') {
                _schema_add($out, ['agent', 'governance', 'policy', 'binding'],
                    'no-policy mode must not set a binding') if _nonempty($policy->{binding});
            } else {
                _schema_add($out, ['agent', 'governance', 'policy', 'mode'], 'unsupported policy mode');
            }
        }
    }
    my $scope = ref($governance->{toolScope}) eq 'HASH' ? $governance->{toolScope} : {};
    _schema_add($out, ['agent', 'governance', 'toolScope'], 'toolScope is required')
        unless ref($governance->{toolScope}) eq 'HASH';
    _unknown($out, $scope, { mode => 1, names => 1 }, ['agent', 'governance', 'toolScope']);
    if (defined($scope->{mode}) && ($scope->{mode} eq 'none' || $scope->{mode} eq 'all-registered')) {
        if (ref($scope->{names}) eq 'ARRAY' && @{ $scope->{names} }) {
            _schema_add($out, ['agent', 'governance', 'toolScope', 'names'],
                'names are not valid for this scope mode');
        }
    } elsif (defined($scope->{mode}) && $scope->{mode} eq 'named') {
        my $valid = ref($scope->{names}) eq 'ARRAY' && @{ $scope->{names} };
        if ($valid) {
            my %seen;
            for my $name (@{ $scope->{names} }) {
                $valid = 0 unless _nonempty($name) && !$seen{$name};
                $seen{$name} = 1;
            }
        }
        _schema_add($out, ['agent', 'governance', 'toolScope', 'names'],
            'named scope needs non-empty unique names') unless $valid;
    } else {
        _schema_add($out, ['agent', 'governance', 'toolScope', 'mode'],
            'unsupported tool scope mode');
    }

    if (_has($agent, 'tools')) {
        my $tools = $agent->{tools};
        if (ref($tools) ne 'ARRAY') {
            _schema_add($out, ['agent', 'tools'], 'tools must be an array');
        } else {
            for my $index (0 .. $#$tools) {
                my $path = ['agent', 'tools', "$index"];
                my $item = $tools->[$index];
                if (ref($item) ne 'HASH') {
                    _schema_add($out, $path, 'tool entry must be an object');
                    next;
                }
                _unknown($out, $item, { name => 1, binding => 1 }, $path);
                _schema_add($out, [@$path, 'name'], 'tool name is required')
                    unless _nonempty($item->{name});
                _schema_add($out, [@$path, 'binding'], 'tool binding is required')
                    unless _nonempty($item->{binding});
            }
        }
    }
    if (_has($agent, 'limits')) {
        my $limits = $agent->{limits};
        if (ref($limits) ne 'HASH') {
            _schema_add($out, ['agent', 'limits'], 'limits must be an object');
        } else {
            _unknown($out, $limits, { maxSteps => 1 }, ['agent', 'limits']);
            if (_has($limits, 'maxSteps') && !_portable_int($limits->{maxSteps})) {
                _schema_add($out, ['agent', 'limits', 'maxSteps'],
                    'maxSteps is outside the portable range');
            }
        }
    }
    if (_has($agent, 'requirements')) {
        my $requirements = $agent->{requirements};
        if (ref($requirements) ne 'ARRAY') {
            _schema_add($out, ['agent', 'requirements'], 'requirements must be an array');
        } else {
            my %seen;
            for my $index (0 .. $#$requirements) {
                my $path = ['agent', 'requirements', "$index"];
                my $requirement = $requirements->[$index];
                unless (defined($requirement) && !ref($requirement)
                    && $requirement =~ /^[a-z0-9][a-z0-9.\-]*$/) {
                    _schema_add($out, $path, 'invalid capability identifier');
                    next;
                }
                _schema_add($out, $path, 'duplicate capability identifier') if $seen{$requirement};
                $seen{$requirement} = 1;
            }
        }
    }
    if (_has($document, 'extensions')) {
        my $extensions = $document->{extensions};
        if (ref($extensions) ne 'ARRAY') {
            _schema_add($out, ['extensions'], 'extensions must be an array');
        } else {
            for my $index (0 .. $#$extensions) {
                my $path = ['extensions', "$index"];
                my $extension = $extensions->[$index];
                if (ref($extension) ne 'HASH') {
                    _schema_add($out, $path, 'extension entry must be an object');
                    next;
                }
                _unknown($out, $extension, { id => 1, required => 1, config => 1 }, $path);
                my $id = $extension->{id};
                my $valid = defined($id) && !ref($id)
                    && $id =~ /^[a-z][a-z0-9\-]*(\.[a-z0-9][a-z0-9\-]*)+\.v[0-9]+$/;
                _schema_add($out, [@$path, 'id'],
                    'extension id must be a versioned stable identifier') unless $valid;
                if (_has($extension, 'required') && !Praxo::Json::is_bool($extension->{required})) {
                    _schema_add($out, [@$path, 'required'], 'required must be a boolean');
                }
                if (_has($extension, 'config') && ref($extension->{config}) ne 'HASH') {
                    _schema_add($out, [@$path, 'config'], 'extension config must be a JSON object');
                }
            }
        }
    }
    if (_has($document, 'mcpServers')) {
        my $servers = $document->{mcpServers};
        if (ref($servers) ne 'ARRAY') {
            _schema_add($out, ['mcpServers'], 'mcpServers must be an array');
        } else {
            my %allowed_caps = map { $_ => 1 } qw(tools.list tools.call tools.read);
            for my $index (0 .. $#$servers) {
                my $path = ['mcpServers', "$index"];
                my $server = $servers->[$index];
                if (ref($server) ne 'HASH') {
                    _schema_add($out, $path, 'MCP server entry must be an object');
                    next;
                }
                _unknown($out, $server,
                    { id => 1, transport => 1, required => 1, capabilities => 1, binding => 1 }, $path);
                my $id = $server->{id};
                unless (defined($id) && !ref($id)
                    && $id =~ /^[a-z][a-z0-9\-]*(\.[a-z0-9][a-z0-9\-]*)+\.v[0-9]+$/) {
                    _schema_add($out, [@$path, 'id'],
                        'MCP server id must be a versioned stable identifier');
                }
                unless (defined($server->{transport}) && !ref($server->{transport})
                    && $server->{transport} eq 'host-bound') {
                    _schema_add($out, [@$path, 'transport'],
                        'only host-bound MCP transport is supported');
                }
                if (_has($server, 'required') && !Praxo::Json::is_bool($server->{required})) {
                    _schema_add($out, [@$path, 'required'], 'required must be a boolean');
                }
                unless (_nonempty($server->{binding})) {
                    _schema_add($out, [@$path, 'binding'], 'MCP server binding is required');
                }
                if (_has($server, 'capabilities')) {
                    my $caps = $server->{capabilities};
                    if (ref($caps) ne 'ARRAY') {
                        _schema_add($out, [@$path, 'capabilities'], 'capabilities must be an array');
                    } else {
                        my %seen;
                        for my $cap_index (0 .. $#$caps) {
                            my $cap_path = [@$path, 'capabilities', "$cap_index"];
                            my $cap = $caps->[$cap_index];
                            unless (defined($cap) && !ref($cap) && $allowed_caps{$cap}) {
                                _schema_add($out, $cap_path, 'unsupported MCP capability');
                            } elsif ($seen{$cap}++) {
                                _schema_add($out, $cap_path, 'duplicate MCP capability');
                            }
                        }
                    }
                }
            }
        }
    }
    return $out;
}

sub _semantic_add {
    my ($out, $code, $path, $message) = @_;
    push @$out, _diag('semantics', $code, $path, $message);
}

sub _semantics {
    my ($document, $allow_no_policy) = @_;
    my $out = [];
    my $agent = ref($document->{agent}) eq 'HASH' ? $document->{agent} : {};
    my $governance = ref($agent->{governance}) eq 'HASH' ? $agent->{governance} : {};
    my $policy = $governance->{policy};
    if (ref($policy) ne 'HASH') {
        _semantic_add($out, 'CONFIG_POLICY_REQUIRED', ['agent', 'governance', 'policy'],
            'policy must be explicitly configured or explicitly opted out');
    } else {
        if (defined($policy->{mode}) && $policy->{mode} eq 'none' && !$allow_no_policy) {
            _semantic_add($out, 'CONFIG_POLICY_NOT_PERMITTED',
                ['agent', 'governance', 'policy', 'mode'],
                'no-policy mode requires a trusted host opt-in');
        }
        if (_nonempty($policy->{binding}) && !_binding_safe($policy->{binding})) {
            _semantic_add($out, 'CONFIG_BINDING_INVALID',
                ['agent', 'governance', 'policy', 'binding'],
                'binding must be a stable identifier, not a URL or path');
        }
    }
    my %declared;
    my $tools = ref($agent->{tools}) eq 'ARRAY' ? $agent->{tools} : [];
    for my $index (0 .. $#$tools) {
        my $tool = $tools->[$index];
        next unless ref($tool) eq 'HASH';
        $declared{ $tool->{name} } = 1 if _nonempty($tool->{name});
        if (_nonempty($tool->{binding}) && !_binding_safe($tool->{binding})) {
            _semantic_add($out, 'CONFIG_BINDING_INVALID',
                ['agent', 'tools', "$index", 'binding'],
                'binding must be a stable identifier, not a URL or path');
        }
    }
    my %counts;
    for my $tool (@$tools) {
        next unless ref($tool) eq 'HASH' && _nonempty($tool->{name});
        $counts{ $tool->{name} }++;
    }
    for my $name (keys %counts) {
        if ($counts{$name} > 1) {
            _semantic_add($out, 'CONFIG_DUPLICATE_TOOL', ['agent', 'tools'],
                'duplicate tool name');
        }
    }
    my $scope = $governance->{toolScope};
    if (ref($scope) eq 'HASH' && defined($scope->{mode}) && $scope->{mode} eq 'named'
        && ref($scope->{names}) eq 'ARRAY') {
        for my $index (0 .. $#{ $scope->{names} }) {
            my $name = $scope->{names}[$index];
            if (_nonempty($name) && !$declared{$name}) {
                _semantic_add($out, 'CONFIG_SCOPE_UNKNOWN_TOOL',
                    ['agent', 'governance', 'toolScope', 'names', "$index"],
                    'named scope references an undeclared tool');
            }
        }
    }
    my $extensions = ref($document->{extensions}) eq 'ARRAY' ? $document->{extensions} : [];
    my %extension_counts;
    for my $extension (@$extensions) {
        next unless ref($extension) eq 'HASH' && _nonempty($extension->{id});
        $extension_counts{ $extension->{id} }++;
    }
    for my $id (keys %extension_counts) {
        if ($extension_counts{$id} > 1) {
            _semantic_add($out, 'CONFIG_DUPLICATE_EXTENSION', ['extensions'],
                'duplicate extension id');
        }
    }
    my $servers = ref($document->{mcpServers}) eq 'ARRAY' ? $document->{mcpServers} : [];
    my %server_counts;
    for my $index (0 .. $#$servers) {
        my $server = $servers->[$index];
        next unless ref($server) eq 'HASH';
        $server_counts{ $server->{id} }++ if _nonempty($server->{id});
        if (_nonempty($server->{binding}) && !_binding_safe($server->{binding})) {
            _semantic_add($out, 'CONFIG_BINDING_INVALID',
                ['mcpServers', "$index", 'binding'],
                'binding must be a stable identifier, not a URL or path');
        }
    }
    for my $id (keys %server_counts) {
        if ($server_counts{$id} > 1) {
            _semantic_add($out, 'CONFIG_DUPLICATE_MCP_SERVER', ['mcpServers'],
                'duplicate MCP server id');
        }
    }
    return $out;
}

sub _stage_order {
    my ($stage) = @_;
    return $stage eq 'parse' ? 0
        : $stage eq 'schema' ? 1
        : $stage eq 'semantics' ? 2
        : $stage eq 'binding' ? 3
        : 4;
}

sub validate {
    my ($data, $options) = @_;
    $options ||= {};
    my $document;
    eval { $document = _parse($data); 1 } or do {
        my $error = $@;
        return $error->{diagnostics}
            if ref($error) eq 'HASH' && ref($error->{diagnostics}) eq 'ARRAY';
        return [_diag('parse', 'CONFIG_JSON_INVALID', [], 'configuration is not valid JSON')];
    };
    my @diagnostics = (
        @{ _schema($document) },
        @{ _semantics($document, $options->{allow_no_policy} ? 1 : 0) },
    );
    @diagnostics = sort {
        _stage_order($a->{stage}) <=> _stage_order($b->{stage})
            || join('.', @{ $a->{path} }) cmp join('.', @{ $b->{path} })
            || $a->{code} cmp $b->{code}
    } @diagnostics;
    return \@diagnostics;
}

sub validate_file {
    my ($path, $options) = @_;
    open my $handle, '<:raw', $path or die "read $path: $!";
    my $data = '';
    read($handle, $data, $MAX_INPUT_BYTES + 1);
    close $handle;
    return validate($data, $options);
}

sub _failure {
    my ($code, $path, $message) = @_;
    return _error(_diag('semantics', $code, $path, $message));
}

sub _binding_failure {
    my ($code, $path, $message) = @_;
    return _error(_diag('binding', $code, $path, $message));
}

sub load {
    my ($data, $bindings, $options) = @_;
    $options ||= {};
    my $diagnostics = validate($data, $options);
    die _error(@$diagnostics) if @$diagnostics;
    my $document = _parse($data);
    my $agent = $document->{agent};
    my $report = {
        extensions => [], skipped_extensions => [],
        mcp_servers => [], skipped_mcp_servers => [],
    };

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
            die _binding_failure('CONFIG_BINDING_UNRESOLVED',
                ['mcpServers', "$index"],
                'MCP server binding is not supplied by the host')
                if $required;
            push @{ $report->{skipped_mcp_servers} }, $server->{id};
            next;
        }
        my %supplied = map { $_ => 1 } @{ $instance->{capabilities} // [] };
        my $missing = 0;
        for my $capability (@{ $server->{capabilities} // [] }) {
            $missing = 1 unless $supplied{$capability};
        }
        if ($missing) {
            die _binding_failure('CONFIG_BINDING_UNRESOLVED',
                ['mcpServers', "$index", 'capabilities'],
                'MCP server capability is not supplied by the host')
                if $required;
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
            if ($required) {
                die _failure('CONFIG_EXTENSION_UNSUPPORTED', ['extensions'],
                    'required extension is not supported by the selected implementation');
            }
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
            'declared tool binding is not supplied by the host')
            unless $tool->name eq $item->{name};
        $registry->register($tool);
    }

    my $governance = $agent->{governance};
    my $policy_spec = $governance->{policy};
    my $policy;
    if (ref($policy_spec) eq 'HASH' && defined($policy_spec->{mode})
        && $policy_spec->{mode} eq 'required') {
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
    my $limit = $agent->{limits} && defined($agent->{limits}{maxSteps})
        ? $agent->{limits}{maxSteps} : 8;
    die _failure('CONFIG_LIMIT_EXCEEDS_CEILING', ['agent', 'limits', 'maxSteps'],
        'maxSteps exceeds the host ceiling')
        if defined($options->{max_steps_ceiling}) && $limit > $options->{max_steps_ceiling};
    $result->{max_steps} = $limit;
    return { options => $result, report => $report };
}

1;
