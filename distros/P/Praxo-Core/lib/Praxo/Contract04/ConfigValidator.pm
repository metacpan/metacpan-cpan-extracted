package Praxo::Contract04::ConfigValidator;

use strict;
use warnings;
use Praxo::Json ();
use Praxo::Contract04::StrictJson ();
use Praxo::Contract04::ConfigSchema ();

our $VERSION = '0.21.0';
use constant SUPPORTED_CONTRACT => '0.4.0';
use constant LEGACY_CONTRACT => '0.3.0';
use constant MAX_INPUT_BYTES => Praxo::Contract04::StrictJson::MAX_BYTES;
use constant MAX_PORTABLE_INT => Praxo::Contract04::ConfigSchema::MAX_PORTABLE_INT;

my %STAGE_ORDER = (parse => 0, schema => 1, semantics => 2, binding => 3);

sub parse_bytes {
    my ($bytes) = @_;
    return Praxo::Contract04::StrictJson::load_document_bytes($bytes);
}

sub validate_document {
    my ($document, $host_allow_no_policy) = @_;
    my $schema = Praxo::Contract04::ConfigSchema::schema_diagnostics($document);
    my @diags = @$schema;
    if (!@$schema && ref($document) eq 'HASH') {
        push @diags, @{ semantic_diagnostics($document, $host_allow_no_policy) };
        my $cv = $document->{contractVersion};
        if (defined($cv) && !ref($cv) && $cv ne SUPPORTED_CONTRACT) {
            push @diags, {
                stage => 'semantics', code => 'CONFIG_CONTRACT_UNSUPPORTED',
                path => ['contractVersion'],
                message => 'execution contract is not supported by this implementation',
            };
        }
    }
    return sort_diagnostics(\@diags);
}

sub validate_bytes {
    my ($bytes, $host_allow_no_policy) = @_;
    my $document;
    eval { $document = parse_bytes($bytes); 1 } or do {
        my $error = $@;
        return [document_parse_diag($error)];
    };
    return validate_document($document, $host_allow_no_policy);
}

sub document_parse_diag {
    my ($error) = @_;
    if (ref($error) && eval { $error->can('code') } && eval { $error->can('message') }) {
        return { stage => 'parse', code => $error->code, path => [], message => $error->message };
    }
    return { stage => 'parse', code => 'CONFIG_JSON_INVALID', path => [], message => 'configuration is not valid JSON' };
}

sub validate_file {
    my ($path, $host_allow_no_policy) = @_;
    if (!defined($path) || !open(my $fh, '<:raw', $path)) {
        return [{ stage => 'parse', code => 'CONFIG_JSON_INVALID', path => [], message => 'unable to read configuration file' }];
    } else {
        close $fh;
    }
    open(my $in, '<:raw', $path) or return [{ stage => 'parse', code => 'CONFIG_JSON_INVALID', path => [], message => 'unable to read configuration file' }];
    my $data = '';
    read($in, $data, MAX_INPUT_BYTES + 1);
    close $in;
    return validate_bytes($data, $host_allow_no_policy);
}

sub sort_diagnostics {
    my ($diags) = @_;
    return [ sort {
        ($STAGE_ORDER{$a->{stage}} // 9) <=> ($STAGE_ORDER{$b->{stage}} // 9)
            || join('.', @{ $a->{path} // [] }) cmp join('.', @{ $b->{path} // [] })
            || $a->{code} cmp $b->{code}
    } @$diags ];
}

sub binding_is_safe {
    my ($value) = @_;
    return 0 unless defined($value) && !ref($value) && length($value);
    return 0 if substr($value, 0, 1) eq '.';
    for my $bad ('://', '/', '\\', ' ', "\t", "\n", "\r") {
        return 0 if index($value, $bad) >= 0;
    }
    return 1;
}

sub semantic_diagnostics {
    my ($document, $host_allow_no_policy) = @_;
    my @out;
    my $add = sub {
        my ($code, $path, $message) = @_;
        push @out, { stage => 'semantics', code => $code, path => [@$path], message => $message };
    };
    my $agent = ref($document->{agent}) eq 'HASH' ? $document->{agent} : {};
    my $gov = ref($agent->{governance}) eq 'HASH' ? $agent->{governance} : {};
    my $policy = ref($gov->{policy}) eq 'HASH' ? $gov->{policy} : undef;
    if (!defined $policy) {
        $add->('CONFIG_POLICY_REQUIRED', ['agent', 'governance', 'policy'],
            'policy must be explicitly configured or explicitly opted out');
    }
    if (defined $policy && defined($policy->{mode}) && !ref($policy->{mode})
        && $policy->{mode} eq 'none' && !$host_allow_no_policy) {
        $add->('CONFIG_POLICY_NOT_PERMITTED', ['agent', 'governance', 'policy', 'mode'],
            'no-policy mode requires a trusted host opt-in');
    }
    my $p_binding = $policy ? $policy->{binding} : undef;
    if (defined($p_binding) && !ref($p_binding) && length($p_binding) && !binding_is_safe($p_binding)) {
        $add->('CONFIG_BINDING_INVALID', ['agent', 'governance', 'policy', 'binding'],
            'binding must be a stable identifier, not a URL or path');
    }

    my %declared;
    my %duplicates;
    my $tools = ref($agent->{tools}) eq 'ARRAY' ? $agent->{tools} : [];
    for my $i (0 .. $#$tools) {
        my $entry = ref($tools->[$i]) eq 'HASH' ? $tools->[$i] : {};
        my $name = $entry->{name};
        if (defined($name) && !ref($name)) {
            if (exists $declared{$name}) { $duplicates{$name} = 1 } else { $declared{$name} = $i }
        }
        my $b = $entry->{binding};
        if (defined($b) && !ref($b) && length($b) && !binding_is_safe($b)) {
            $add->('CONFIG_BINDING_INVALID', ['agent', 'tools', $i, 'binding'],
                'binding must be a stable identifier, not a URL or path');
        }
    }
    for my $name (sort keys %duplicates) {
        $add->('CONFIG_DUPLICATE_TOOL', ['agent', 'tools'], 'duplicate tool name');
    }

    my $scope = ref($gov->{toolScope}) eq 'HASH' ? $gov->{toolScope} : {};
    if (defined($scope->{mode}) && !ref($scope->{mode}) && $scope->{mode} eq 'named'
        && ref($scope->{names}) eq 'ARRAY') {
        for my $i (0 .. $#{ $scope->{names} }) {
            my $name = $scope->{names}[$i];
            if (defined($name) && !ref($name) && !exists $declared{$name}) {
                $add->('CONFIG_SCOPE_UNKNOWN_TOOL',
                    ['agent', 'governance', 'toolScope', 'names', $i],
                    'named scope references an undeclared tool');
            }
        }
    }

    my %ext_ids;
    my $dup_ext = 0;
    for my $entry (@{ ref($document->{extensions}) eq 'ARRAY' ? $document->{extensions} : [] }) {
        next unless ref($entry) eq 'HASH';
        my $id = $entry->{id};
        next unless defined($id) && !ref($id);
        $dup_ext = 1 if $ext_ids{$id}++;
    }
    $add->('CONFIG_DUPLICATE_EXTENSION', ['extensions'], 'duplicate extension id') if $dup_ext;

    my %server_ids;
    my $dup_server = 0;
    my $servers = ref($document->{mcpServers}) eq 'ARRAY' ? $document->{mcpServers} : [];
    for my $i (0 .. $#$servers) {
        my $server = ref($servers->[$i]) eq 'HASH' ? $servers->[$i] : {};
        my $id = $server->{id};
        if (defined($id) && !ref($id)) {
            $dup_server = 1 if $server_ids{$id}++;
        }
        my $b = $server->{binding};
        if (defined($b) && !ref($b) && length($b) && !binding_is_safe($b)) {
            $add->('CONFIG_BINDING_INVALID', ['mcpServers', $i, 'binding'],
                'binding must be a stable identifier, not a URL or path');
        }
    }
    $add->('CONFIG_DUPLICATE_MCP_SERVER', ['mcpServers'], 'duplicate MCP server id') if $dup_server;
    return \@out;
}

1;

=head1 NAME

Praxo::Contract04::ConfigValidator - Combined strict parse, schema and semantic diagnostics for 0.4.0

=cut
