use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Spec ();
use File::Temp qw(tempfile);
use Praxo::Agent ();
use Praxo::Candidate::Runner ();
use Praxo::Errors ();
use Praxo::Experimental::PortableConfig ();
use Praxo::Json ();
use Praxo::Models ();

sub portable_config_tests {
    my $root = File::Spec->catdir($FindBin::Bin, '..', '..', '..', 'spec', 'proposals', 'portable-config');
    if (!-f File::Spec->catfile($root, 'fixtures', 'manifest.json')) {
        print "portable config tests skipped: repository fixtures unavailable\n";
        return;
    }

    my $read = sub {
        my ($path) = @_;
        open my $handle, '<:raw', $path or die "read $path: $!";
        local $/;
        my $data = <$handle>;
        close $handle;
        return $data;
    };
    my $check = sub {
        my ($condition, $message) = @_;
        die $message unless $condition;
    };

    for my $manifest_name ('manifest.json', 'mcp-manifest.json') {
        my $manifest = Praxo::Json::parse($read->(File::Spec->catfile($root, 'fixtures', $manifest_name)));
        for my $case (@{ $manifest->{cases} }) {
            my $diagnostics = Praxo::Experimental::PortableConfig::validate_file(
                File::Spec->catfile($root, $case->{file}),
                { allow_no_policy => $case->{hostAllowNoPolicy} ? 1 : 0 },
            );
            my %keys;
            for my $item (@$diagnostics) {
                $keys{ $item->{stage} . '/' . $item->{code} } = 1;
            }
            $check->((@$diagnostics == 0) == ($case->{valid} ? 1 : 0),
                'portable config manifest ' . $case->{file} . ' ' . join(',', sort keys %keys));
            for my $expected (@{ $case->{expect} // [] }) {
                my $key = $expected->{stage} . '/' . $expected->{code};
                $check->($keys{$key}, 'portable config manifest ' . $case->{file} . ' missing ' . $key);
            }
        }
    }

    {
        package PortableScriptModel;
        sub new {
            my ($class, @responses) = @_;
            return bless { responses => [@responses], index => 0 }, $class;
        }
        sub generate {
            my ($self) = @_;
            return $self->{responses}[ $self->{index}++ ];
        }
    }

    my $allow = sub { Praxo::Models::decision(allowed => 1) };
    my $deny = sub {
        my ($action) = @_;
        return Praxo::Models::decision(
            allowed => $action->{kind} ne 'tool.invoke',
            reason => 'denied',
        );
    };
    my $response_content = sub {
        my ($text) = @_;
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant($text),
        );
    };
    my $response_tool = sub {
        my ($name) = @_;
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('', [
                Praxo::Models::tool_call(id => 'c1', name => $name, arguments => {}),
            ]),
        );
    };

    my $calls = 0;
    my $model = PortableScriptModel->new(
        $response_tool->('catalog.lookup'),
        $response_content->('done'),
    );
    my $tool = Praxo::Agent::FuncTool->new('catalog.lookup', 'catalog.lookup', sub {
        $calls++;
        return $_[0];
    });
    my %bindings = (
        model => sub { $model },
        tool => sub { $tool },
        policy => sub { $allow },
        supports_capability => sub { $_[0] eq 'final-tool-reauthorization' },
        supports_extension => sub { 0 },
        extension => sub { },
    );
    my $loaded = Praxo::Experimental::PortableConfig::load(
        $read->(File::Spec->catfile($root, 'example.catalog-read.json')), \%bindings,
    );
    my $runner = Praxo::Candidate::Runner->new($loaded->{options});
    my $result = $runner->run(Praxo::Models::session(id => 's'), 'go');
    $check->($result->{output} eq 'done', 'portable config tool loop output');
    $check->($calls == 1, 'portable config tool loop calls');

    my $denied_calls = 0;
    my $denied_model = PortableScriptModel->new(
        $response_tool->('catalog.lookup'),
        $response_content->('done'),
    );
    my $denied_tool = Praxo::Agent::FuncTool->new('catalog.lookup', 'catalog.lookup', sub {
        $denied_calls++;
        return $_[0];
    });
    my %denied_bindings = (
        model => sub { $denied_model },
        tool => sub { $denied_tool },
        policy => sub { $deny },
        supports_capability => sub { $_[0] eq 'final-tool-reauthorization' },
        supports_extension => sub { 0 },
        extension => sub { },
    );
    my $denied_loaded = Praxo::Experimental::PortableConfig::load(
        $read->(File::Spec->catfile($root, 'example.catalog-read.json')), \%denied_bindings,
    );
    my $ok = eval {
        Praxo::Candidate::Runner->new($denied_loaded->{options})
            ->run(Praxo::Models::session(id => 's'), 'go');
        1;
    };
    $check->(!$ok && Praxo::Errors::error_code($@) eq 'AGENT_POLICY_DENIED',
        'portable config policy denial');
    $check->($denied_calls == 0, 'portable config policy denial effects');

    my $extension_data = $read->(File::Spec->catfile($root, 'valid', 'with-extensions.json'));
    my $extension_bindings = sub {
        my ($supports) = @_;
        return {
            model => sub { Praxo::Agent::StaticModel->new('done') },
            tool => sub {
                Praxo::Agent::FuncTool->new('catalog.lookup', 'catalog.lookup', sub { $_[0] });
            },
            policy => sub { $allow },
            supports_capability => sub { 0 },
            supports_extension => $supports,
            extension => sub { },
        };
    };

    my $missing_ok = eval {
        Praxo::Experimental::PortableConfig::load(
            $extension_data,
            $extension_bindings->(sub { 0 }),
        );
        1;
    };
    my $missing_error = $@;
    $check->(!$missing_ok && ref($missing_error) eq 'HASH', 'portable config required extension');
    my $unsupported = 0;
    for my $item (@{ $missing_error->{diagnostics} // [] }) {
        $unsupported = 1 if $item->{code} eq 'CONFIG_EXTENSION_UNSUPPORTED';
    }
    $check->($unsupported, 'portable config required extension code');

    my $optional = Praxo::Experimental::PortableConfig::load(
        $extension_data,
        $extension_bindings->(sub { $_[0] eq 'middleware.pii-redaction.v1' }),
    );
    $check->($optional->{report}{extensions}[0] eq 'middleware.pii-redaction.v1',
        'portable config optional extension resolved');
    $check->($optional->{report}{skipped_extensions}[0] eq 'memory.vector.v1',
        'portable config optional extension skipped');

    my $resolved = Praxo::Experimental::PortableConfig::load(
        $extension_data,
        $extension_bindings->(sub {
            $_[0] eq 'middleware.pii-redaction.v1' || $_[0] eq 'memory.vector.v1';
        }),
    );
    $check->(@{ $resolved->{report}{skipped_extensions} } == 0,
        'portable config resolved extension skips none');
    $check->($resolved->{report}{extensions}[1] eq 'memory.vector.v1',
        'portable config resolved extension present');

    my $too_large = Praxo::Experimental::PortableConfig::validate(' ' x ((1 << 20) + 1));
    $check->((grep { $_->{code} eq 'CONFIG_JSON_TOO_LARGE' } @$too_large),
        'portable config input limit');
    my ($oversized_handle, $oversized_path) = tempfile();
    print {$oversized_handle} ' ' x ((1 << 20) + 1);
    close $oversized_handle;
    my $oversized_file = Praxo::Experimental::PortableConfig::validate_file($oversized_path);
    unlink $oversized_path;
    $check->((grep { $_->{code} eq 'CONFIG_JSON_TOO_LARGE' } @$oversized_file),
        'portable config file limit');
    my $deep = '{"agent":' . ('[' x 65) . (']' x 65) . '}';
    my $too_deep = Praxo::Experimental::PortableConfig::validate($deep);
    $check->((grep { $_->{code} eq 'CONFIG_JSON_TOO_DEEP' } @$too_deep),
        'portable config depth limit');
    my $no_limits = '{"apiVersion":"praxo.config/v1","contractVersion":"0.3.0",'
        . '"agent":{"model":{"adapter":"reference","model":"fixture"},'
        . '"governance":{"policy":{"mode":"none"},"toolScope":{"mode":"none"}}}}';
    my $ceiling_rejected = 0;
    eval {
        Praxo::Experimental::PortableConfig::load(
            $no_limits, \%bindings,
            { allow_no_policy => 1, max_steps_ceiling => 4 },
        );
        1;
    } or do {
        my $error = $@;
        if (ref($error) eq 'HASH') {
            for my $item (@{ $error->{diagnostics} // [] }) {
                $ceiling_rejected = 1 if $item->{code} eq 'CONFIG_LIMIT_EXCEEDS_CEILING';
            }
        }
    };
    $check->($ceiling_rejected, 'portable config default maxSteps ceiling');

    my $mcp_data = $read->(File::Spec->catfile($root, 'valid', 'with-mcp-servers.json'));
    my %mcp_bindings = %bindings;
    $mcp_bindings{mcp_server} = sub { undef };
    my $mcp_ok = eval {
        Praxo::Experimental::PortableConfig::load($mcp_data, \%mcp_bindings);
        1;
    };
    my $mcp_error = $@;
    my $mcp_rejected = 0;
    if (!$mcp_ok && ref($mcp_error) eq 'HASH') {
        for my $item (@{ $mcp_error->{diagnostics} // [] }) {
            $mcp_rejected = 1 if $item->{stage} eq 'binding'
                && $item->{code} eq 'CONFIG_BINDING_UNRESOLVED';
        }
    }
    $check->($mcp_rejected, 'portable config required MCP binding');
    $mcp_bindings{mcp_server} = sub {
        my ($id, $binding) = @_;
        return undef unless $id eq 'calendar.calendar-read.v1'
            && $binding eq 'calendar.remote.v1';
        return {
            id => $id, binding => $binding,
            capabilities => ['tools.list', 'tools.call'],
        };
    };
    my $mcp_loaded = Praxo::Experimental::PortableConfig::load($mcp_data, \%mcp_bindings);
    $check->($mcp_loaded->{report}{mcp_servers}[0] eq 'calendar.calendar-read.v1',
        'portable config MCP binding resolved');
    my $optional_mcp_data = $mcp_data;
    $optional_mcp_data =~ s/"required": true/"required": false/;
    my %optional_mcp_bindings = %bindings;
    $optional_mcp_bindings{mcp_server} = sub { undef };
    my $optional_mcp = Praxo::Experimental::PortableConfig::load(
        $optional_mcp_data, \%optional_mcp_bindings);
    $check->(@{ $optional_mcp->{report}{mcp_servers} } == 0,
        'portable config optional MCP skipped');
    $check->($optional_mcp->{report}{skipped_mcp_servers}[0] eq 'calendar.calendar-read.v1',
        'portable config optional MCP reported');
}

1;
