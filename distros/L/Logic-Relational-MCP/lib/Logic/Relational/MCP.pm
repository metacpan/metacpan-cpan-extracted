package Logic::Relational::MCP;

use v5.38;
use feature 'try';
no warnings 'experimental::try';
use builtin qw(blessed);
no warnings 'experimental::builtin';

use Carp                 qw(croak);
use JSON::PP             ();
use MCP::Server          ();
use MCP::Server::Context ();

our $VERSION = '0.13';

my $DEFAULT_PREFIX         = 'kb_';
my $DEFAULT_LIMIT          = 50;
my $DEFAULT_MAX_LIMIT      = 200;
my $DEFAULT_MAX_STEPS      = 50_000;
my $DEFAULT_MAX_TIMEOUT_MS = 5_000;
my $DEFAULT_HTTP_HOST      = '127.0.0.1';
my $DEFAULT_HTTP_PORT      = 3000;
my $DEFAULT_HTTP_PATH      = '/mcp';

my $JSON_CODER = JSON::PP->new->utf8->pretty->canonical;

sub _to_pretty_json ($data) {
    return $JSON_CODER->encode($data);
}

sub _tool_result ($tool, $data, $is_error = 0) {
    my $text = _to_pretty_json($data);
    my $res  = $tool->text_result($text, $is_error);
    $res->{structuredContent} = $data;
    return $res;
}

=head1 NAME

Logic::Relational::MCP - Model Context Protocol (MCP) server for Logic::Relational knowledge bases

=head1 VERSION

Version 0.13

=head1 SYNOPSIS

    use v5.38;
    use Logic::Relational::Syntax;
    use Logic::Relational::MCP;

    logic HospitalKB {
        description 'Hospital Staffing & Clinical Duty Roster';
        program_version '1.0.0';

        predicate role => (
            doc  => 'Clinical role classification (doctor, nurse, surgeon)',
            args => ['name', 'title'],
        );

        facts {
            role('Alice', 'doctor');
            role('Bob',   'nurse');
        }
    }

    # One-line stdio MCP server (for Claude Desktop, Cursor, LM Studio):
    Logic::Relational::MCP->serve('HospitalKB');

    # Or HTTP MCP server:
    Logic::Relational::MCP->serve(
        'HospitalKB',
        transport => 'http',
        port      => 3000,
    );

    # Or OO interface for Mojolicious mounting and custom domain tools:
    my $mcp = Logic::Relational::MCP->new(
        program        => 'HospitalKB',
        include_stdlib => 0,
        max_steps      => 20_000,
    );
    $mcp->to_stdio;

=head1 DESCRIPTION

C<Logic::Relational::MCP> wraps any L<Logic::Relational::Program> (or declarative
C<logic MyKB { ... }> package) and serves it as a standard Model Context Protocol
(MCP) server powered by L<MCP::Server>.

It uses the metadata, docstrings, schema reflection (C<describe>), and JSON-Datalog
query interface (C<query_data>) introduced in L<Logic::Relational> v0.04 to provide
read-only, safety-bounded relational querying to LLMs with minimal configuration.

=head1 METHODS

=head2 new

    my $mcp = Logic::Relational::MCP->new(
        program        => 'HospitalKB',   # package name or Logic::Relational::Program
        prefix         => 'kb_',          # tool name prefix (default: 'kb_')
        include_stdlib => 0,              # default: 0
        expose         => undef,          # optional arrayref allowlist
        hide           => undef,          # optional arrayref denylist
        default_limit  => 50,             # default row limit
        max_limit      => 200,            # hard ceiling on client-supplied limit
        max_steps      => 50_000,         # hard ceiling on resolution steps
        max_timeout_ms => 5_000,          # hard ceiling on wall-clock timeout (ms)
        read_only      => 1,              # default: 1 (enforced in v0.10)
        name           => undef,          # override MCP server name
        version        => undef,          # override MCP server version
        instructions   => undef,          # override MCP server instructions
        server         => undef,          # optional pre-built MCP::Server
    );

Constructs a new C<Logic::Relational::MCP> bridge instance and registers MCP tools,
resources, and prompts on the underlying L<MCP::Server>.

=head2 serve

    Logic::Relational::MCP->serve($program_or_package, %options);

Convenience class method that instantiates C<Logic::Relational::MCP> and starts the
requested transport loop. Supports C<transport =E<gt> 'stdio'> (default) or
C<transport =E<gt> 'http'> (with C<host>, C<port>, C<path>, and C<log_level>).

=head2 to_stdio

Starts the blocking MCP stdio transport loop (reads JSON-RPC from STDIN, writes to STDOUT).

=head2 to_action

    my $action = $mcp->to_action(\%options);

Returns a L<Mojolicious> route action subref for mounting the MCP endpoint in an
existing web application.

=head2 handle

    my $response = $mcp->handle($json_rpc_request, $context);

Dispatches a single JSON-RPC request in-process through the underlying L<MCP::Server>.
Useful for unit testing and embedded integrations.

=head2 filtered_describe

Returns the program's C<describe()> schema hashref filtered according to
C<include_stdlib>, C<expose>, and C<hide>, augmented with a C<capabilities> block.

=head2 is_predicate_visible

    my $bool = $mcp->is_predicate_visible($pred_name, $arity);

Returns true if the predicate is permitted by the server's C<expose>/C<hide> filters.

=head2 Accessors

C<program>, C<server>, C<prefix>, C<name>, C<version>, C<read_only>,
C<include_stdlib>, C<default_limit>, C<max_limit>, C<max_steps>,
C<max_timeout_ms>, C<expose>, C<hide>.

=cut

sub new ($class, %args) {
    my $raw_program = $args{program} // croak 'program parameter is required';
    my $program     = _resolve_program($raw_program);

    my $read_only = exists $args{read_only} ? ($args{read_only} ? 1 : 0) : 1;
    if (!$read_only) {
        croak "Mutations are not yet supported in Logic::Relational::MCP $VERSION; "
            . 'read_only must be true';
    }

    my $prefix         = $args{prefix} // $DEFAULT_PREFIX;
    my $include_stdlib = $args{include_stdlib} ? 1 : 0;

    my $expose = _validate_filter_list('expose', $args{expose});
    my $hide   = _validate_filter_list('hide',   $args{hide});

    my $max_limit = _validate_positive_int('max_limit', $args{max_limit} // $DEFAULT_MAX_LIMIT);
    my $default_limit =
        _validate_positive_int('default_limit', $args{default_limit} // $DEFAULT_LIMIT);
    my $prog_steps =
        (      defined $program->{max_steps}
            && !ref($program->{max_steps})
            && $program->{max_steps} =~ m{\A\d+\z}x
            && $program->{max_steps} >= 1)
        ? int($program->{max_steps})
        : undef;
    my $max_steps =
        _validate_positive_int('max_steps', $args{max_steps} // $prog_steps // $DEFAULT_MAX_STEPS);
    my $max_timeout_ms =
        _validate_positive_int('max_timeout_ms', $args{max_timeout_ms} // $DEFAULT_MAX_TIMEOUT_MS);

    if ($default_limit > $max_limit) {
        $default_limit = $max_limit;
    }

    my $name    = $args{name}    // $program->name            || 'LogicRelationalMCP';
    my $version = $args{version} // $program->program_version || '1.0.0';

    my $instructions = $args{instructions}
        // _build_default_instructions($program, $prefix, $name, $version);

    my $server;
    if (defined $args{server}) {
        if (!blessed($args{server}) || !$args{server}->isa('MCP::Server')) {
            croak 'server parameter must be an instance of MCP::Server';
        }
        $server = $args{server};
    } else {
        $server = MCP::Server->new(
            name         => $name,
            version      => $version,
            instructions => $instructions,
        );
    }

    my $self = bless {
        program        => $program,
        server         => $server,
        prefix         => $prefix,
        name           => $name,
        version        => $version,
        read_only      => $read_only,
        include_stdlib => $include_stdlib,
        expose         => $expose,
        hide           => $hide,
        expose_set     => _build_filter_set($expose),
        hide_set       => _build_filter_set($hide),
        default_limit  => $default_limit,
        max_limit      => $max_limit,
        max_steps      => $max_steps,
        max_timeout_ms => $max_timeout_ms,
    }, $class;

    $self->_register_tools;
    $self->_register_resources;
    $self->_register_prompts;

    return $self;
}

sub serve ($class, $program, %opts) {
    my $transport = delete $opts{transport} // 'stdio';
    my $host      = delete $opts{host}      // $DEFAULT_HTTP_HOST;
    my $port      = delete $opts{port}      // $DEFAULT_HTTP_PORT;
    my $path      = delete $opts{path}      // $DEFAULT_HTTP_PATH;
    my $log_level = delete $opts{log_level} // 'info';

    if ($transport ne 'stdio' && $transport ne 'http') {
        croak "Unsupported transport '$transport' (expected 'stdio' or 'http')";
    }

    my $self = $class->new(program => $program, %opts);

    if ($transport eq 'stdio') {
        return $self->to_stdio;
    }

    return $self->_run_http_daemon(
        host      => $host,
        port      => $port,
        path      => $path,
        log_level => $log_level,
    );
}

sub program        ($self) {return $self->{program};}
sub server         ($self) {return $self->{server};}
sub prefix         ($self) {return $self->{prefix};}
sub name           ($self) {return $self->{name};}
sub version        ($self) {return $self->{version};}
sub read_only      ($self) {return $self->{read_only};}
sub include_stdlib ($self) {return $self->{include_stdlib};}
sub default_limit  ($self) {return $self->{default_limit};}
sub max_limit      ($self) {return $self->{max_limit};}
sub max_steps      ($self) {return $self->{max_steps};}
sub max_timeout_ms ($self) {return $self->{max_timeout_ms};}
sub expose         ($self) {return $self->{expose};}
sub hide           ($self) {return $self->{hide};}

sub to_stdio ($self) {
    return $self->server->to_stdio;
}

sub to_action ($self, $options = {}) {
    return $self->server->to_action($options);
}

sub handle ($self, $request, $context = undef) {
    $context //= MCP::Server::Context->new(legacy => '2024-11-05');
    return $self->server->handle($request, $context);
}

sub is_predicate_visible ($self, $pred_name, $arity = undef) {
    return 0 if !defined $pred_name || !length $pred_name;

    my $key = defined $arity ? "$pred_name/$arity" : undef;

    if (my $expose_set = $self->{expose_set}) {
        my $allowed = $expose_set->{$pred_name}
            || (defined $key && $expose_set->{$key});
        return 0 if !$allowed;
    }

    if (my $hide_set = $self->{hide_set}) {
        my $hidden = $hide_set->{$pred_name}
            || (defined $key && $hide_set->{$key});
        return 0 if $hidden;
    }

    if ($self->program->can('predicate_metadata')) {
        my $meta = $self->program->predicate_metadata($pred_name, $arity);
        return 0 if $meta && $meta->{private};
    }

    return 1;
}

sub filtered_describe ($self) {
    my $raw = $self->program->describe(include_stdlib => $self->include_stdlib);
    my @kept =
        grep {$self->is_predicate_visible($_->{name}, $_->{arity})} @{ $raw->{predicates} // [] };

    return {
        name         => $self->name,
        version      => $self->version,
        description  => $raw->{description} // '',
        capabilities => {
            read_only => JSON::PP::true(),
            mutations => JSON::PP::false(),
            temporal  => JSON::PP::false(),
        },
        predicates => \@kept,
    };
}

sub _register_tools ($self) {
    $self->_register_describe_tool;
    $self->_register_query_tool;
    return 1;
}

sub _register_describe_tool ($self) {
    my $prefix = $self->prefix;
    my $server = $self->server;

    $server->tool(
        name        => "${prefix}describe",
        description => 'Inspect the knowledge base schema, metadata, capabilities, '
            . 'and declared predicate catalog. Optionally pass a predicate name '
            . 'or name/arity (e.g. "pred_name" or "pred_name/2") to inspect a single predicate.',
        input_schema => {
            type       => 'object',
            properties => {
                predicate => {
                    type        => 'string',
                    description => 'Optional predicate name or name/arity to inspect in detail.',
                },
            },
        },
        code => sub ($tool, $args) {
            return $self->_handle_describe_call($tool, $args // {});
        },
    );
    return 1;
}

sub _handle_describe_call ($self, $tool, $args) {
    try {
        my $desc   = $self->filtered_describe;
        my $target = $args->{predicate};

        if (defined $target && length $target) {
            my $catalog     = $desc->{predicates} // [];
            my $norm_target = $target =~ s{/\d+\z}{}rx;

            my ($found) = grep {
                my $pname = $_->{name} // '';
                $pname eq $target
                    || "$pname/$_->{arity}" eq $target
                    || ($target !~ m{/}x && $pname eq $norm_target)
            } @{$catalog};

            if ($found) {
                return _tool_result(
                    $tool,
                    {
                        ok        => 1,
                        predicate => $found,
                    },
                    0
                );
            }

            my @available = map {"$_->{name}/$_->{arity}"} @{$catalog};
            return _tool_result(
                $tool,
                {
                    ok         => 0,
                    error_code => 'UNKNOWN_PREDICATE',
                    error      => "Unknown predicate '$target'",
                    available  => \@available,
                },
                1
            );
        }

        return _tool_result($tool, $desc, 0);
    } catch ($e) {
        return _tool_result($tool, { ok => 0, error_code => 'EXECUTION_ERROR', error => "$e" }, 1);
    }
}

sub _register_query_tool ($self) {
    my $prefix = $self->prefix;
    my $server = $self->server;

    my $query_desc = <<"DESC";
Execute a read-only JSON-Datalog conjunctive query against the knowledge base.

EXAMPLES:
{"goals": [{"pred": "some_predicate", "args": ["\$x", "literal_value"]}], "select": ["\$x"]}
{"goals": [{"pred": "some_predicate", "args": ["\$x", "\$text"]}, {"op": "contains", "args": ["\$text", "keyword"]}], "select": ["\$x"]}
{"goals": [{"pred": "some_predicate", "args": ["\$item", "\$group", "\$num"]}], "group_by": ["\$group"], "aggregates": [{"fn": "count", "var": "\$item", "as": "cnt"}], "order_by": [{"var": "cnt", "dir": "desc"}], "limit": 5}

RULES:
- "goals" is a list of predicates or built-in operator filters evaluated in logical conjunction (AND).
- Variables start with "\$" (e.g. "\$x", "\$y"). Anonymous wildcards use "\$_".
- Literal constants are plain JSON strings, numbers, or booleans.
  Do NOT wrap string literals in extra inner quotes (pass "literal_value", NOT "\\"literal_value\\"").
- Negation uses {"not": {"pred": "...", "args": [...]}} or {"pred": "...", "args": [...], "negated": true}.
  All variables in negated goals must be bound by a positive goal.
- Built-in comparison and matching filters use {"op": "<op>", "args": [lhs, rhs]} where <op> is one of:
  =, !=, <, <=, >, >=, contains (case-insensitive substring), ilike (case-insensitive: % = any chars, _ = single char).
  Variables used in filter operators must be bound by a positive goal.
- Optional sorting/aggregation: use "order_by" ([{"var": "\$x", "dir": "desc"}]), "offset", "group_by" (["\$g"]), and "aggregates" ([{"fn": "count|count_distinct|sum|min|max|avg", "var": "\$x", "as": "alias"}]).
- "select" lists variables to project into result rows (defaults to all positive variables, or group_by + aggregate aliases when aggregating).
  Omit "select" for yes/no ground checks that have no variables.
- Call ${prefix}describe first to verify predicate names, arities, and ground_required arguments.
DESC
    $query_desc =~ s{\s*\z}{}x;

    $server->tool(
        name         => "${prefix}query",
        description  => $query_desc,
        input_schema => {
            type       => 'object',
            properties => {
                goals => {
                    type        => 'array',
                    description =>
'Conjunction of positive, negated, or built-in operator goal objects to prove.',
                    items => {
                        anyOf => [
                            {
                                type       => 'object',
                                properties => {
                                    pred => {
                                        type        => 'string',
                                        description => 'Predicate name for a direct goal.',
                                    },
                                    args => {
                                        type        => 'array',
                                        description =>
'Positional arguments: plain JSON literals (no extra inner quotes) or "$var" variables.',
                                    },
                                    negated => {
                                        type        => 'boolean',
                                        description => 'Optional inline negation flag.',
                                    },
                                },
                                required => ['pred', 'args'],
                            },
                            {
                                type       => 'object',
                                properties => {
                                    not => {
                                        type        => 'object',
                                        description => 'Nested negated goal object {pred, args}.',
                                        properties  => {
                                            pred => { type => 'string' },
                                            args => { type => 'array' },
                                        },
                                        required => ['pred', 'args'],
                                    },
                                },
                                required => ['not'],
                            },
                            {
                                type       => 'object',
                                properties => {
                                    op => {
                                        type => 'string',
                                        enum =>
                                            ['=', '!=', '<', '<=', '>', '>=', 'contains', 'ilike',],
                                        description =>
'Built-in comparison or case-insensitive string-matching operator.',
                                    },
                                    args => {
                                        type        => 'array',
                                        description =>
'Two operands [lhs, rhs]: "$var" variables or plain JSON literals.',
                                    },
                                },
                                required => ['op', 'args'],
                            },
                        ],
                    },
                },
                select => {
                    type        => 'array',
                    description =>
'Variables or aggregate aliases to project into output rows (e.g. ["$x", "$y"]). Omit for ground checks.',
                    items => { type => 'string' },
                },
                group_by => {
                    type        => 'array',
                    description =>
                        'Optional variables to group rows by before aggregation (e.g. ["$cat"]).',
                    items => { type => 'string' },
                },
                aggregates => {
                    type        => 'array',
                    description => 'Optional aggregate computations: [{fn, var?, as?}].',
                    items       => {
                        type       => 'object',
                        properties => {
                            fn => {
                                type => 'string',
                                enum => ['count', 'count_distinct', 'sum', 'min', 'max', 'avg'],
                                description => 'Aggregate function name.',
                            },
                            var => {
                                type        => 'string',
                                description => 'Variable to aggregate (optional for count).',
                            },
                            as => {
                                type        => 'string',
                                description => 'Output column alias name.',
                            },
                        },
                        required => ['fn'],
                    },
                },
                order_by => {
                    type        => 'array',
                    description => 'Optional sort order: [{var: "$x", dir: "asc"|"desc"}].',
                    items       => {
                        type       => 'object',
                        properties => {
                            var => {
                                type        => 'string',
                                description => 'Variable or aggregate alias to sort by.',
                            },
                            dir => {
                                type        => 'string',
                                enum        => ['asc', 'desc'],
                                description => 'Sort direction (default: asc).',
                            },
                        },
                        required => ['var'],
                    },
                },
                distinct => {
                    type        => 'boolean',
                    description => 'Deduplicate result rows (default: true).',
                },
                offset => {
                    type        => 'integer',
                    description =>
                        'Optional non-negative number of result rows to skip for pagination.',
                },
                limit => {
                    type        => 'integer',
                    description => 'Maximum rows to return (clamped to server max_limit: '
                        . $self->max_limit . ').',
                },
                timeout_ms => {
                    type        => 'integer',
                    description => 'Optional wall-clock timeout in milliseconds (clamped to '
                        . $self->max_timeout_ms . ').',
                },
            },
            required => ['goals'],
        },
        code => sub ($tool, $args) {
            return $self->_handle_query_call($tool, $args // {});
        },
    );
    return 1;
}

sub _handle_query_call ($self, $tool, $args) {
    try {
        my $hidden_err = $self->_check_goals_visibility($args->{goals});
        if ($hidden_err) {
            $self->_enrich_query_error($hidden_err, $args);
            return _tool_result($tool, $hidden_err, 1);
        }

        my $spec = $self->_sanitize_query_spec($args);
        my $res  = $self->program->query_data($spec);

        if (!$res->{ok}) {
            $self->_enrich_query_error($res, $spec);
        } elsif (!$res->{matched}) {
            my @hints;
            my $quoted = _find_quoted_literals($spec->{goals});
            if (@{$quoted}) {
                my $sample   = $quoted->[0];
                my $unquoted = $sample =~ s{\A["']|["']\z}{}grx;
                push @hints,
                    "Argument '$sample' contains literal surrounding quote characters. "
                    . "Pass plain JSON strings (e.g. \"$unquoted\") without inner quotes.";
            }
            if (_has_bare_underscore_arg($spec->{goals})) {
                push @hints,
                    "An argument is literal '_'. "
                    . "Use '\$_' (with a leading '\$') for an anonymous wildcard.";
            }
            if (_has_null_arg($spec->{goals})) {
                push @hints,
                    "An argument is JSON null. "
                    . "Use '\$_' (with a leading '\$') for an anonymous wildcard to match any value.";
            }
            if (@hints) {
                $res->{hint} = join(' ', @hints);
            }
        }

        return _tool_result($tool, $res, $res->{ok} ? 0 : 1);
    } catch ($e) {
        return _tool_result($tool, { ok => 0, error_code => 'EXECUTION_ERROR', error => "$e" }, 1);
    }
}

sub _enrich_query_error ($self, $res, $spec) {
    my $code = $res->{error_code} // '';
    return if $code ne 'UNKNOWN_PREDICATE' && $code ne 'ARITY_MISMATCH';

    my $desc    = $self->filtered_describe;
    my $catalog = $desc->{predicates} // [];

    if ($code eq 'UNKNOWN_PREDICATE') {
        my @available = map {"$_->{name}/$_->{arity}"} @{$catalog};
        $res->{available} = \@available;
        my $hint = 'Available predicates: ' . join(', ', @available) . '.';
        my ($bad_pred) =
            ($res->{error} // '') =~ m{Unknown\s+predicate\s+'([^'/]+)}x;
        if (defined $bad_pred && _is_builtin_op($bad_pred)) {
            $hint =
qq{Built-in operator '$bad_pred' must use {"op": "$bad_pred", "args": [lhs, rhs]}, not "pred". $hint};
        } elsif (($res->{error} // '') =~ m{'[^']*/\d+/\d+'}x) {
            $hint = "Pass bare predicate name without '/arity' suffix. $hint";
        }
        $res->{hint} = $hint;
        return;
    }

    if ($code eq 'ARITY_MISMATCH') {
        my ($pred_name) = ($res->{error} // '') =~ m{Predicate\s+'([^']+)'}x;
        if (defined $pred_name) {
            my @sigs;
            for my $p (@{$catalog}) {
                next if ($p->{name} // '') ne $pred_name;
                my @arg_names =
                    map {$_->{name} // 'arg'} @{ $p->{args} // [] };
                push @sigs, sprintf('%s/%d (%s)', $p->{name}, $p->{arity}, join(', ', @arg_names));
            }
            if (@sigs) {
                $res->{expected} = \@sigs;
                $res->{hint}     = 'Expected signature: ' . join(' or ', @sigs) . '.';
            }
        }
    }
    return;
}

sub _has_bare_underscore_arg ($goals) {
    return 0 if !defined $goals || ref($goals) ne 'ARRAY';

    for my $raw_goal (@{$goals}) {
        next if ref($raw_goal) ne 'HASH';
        my $inner =
            (exists $raw_goal->{not} && ref($raw_goal->{not}) eq 'HASH')
            ? $raw_goal->{not}
            : $raw_goal;
        next if exists $inner->{op};
        next if !defined $inner->{args} || ref($inner->{args}) ne 'ARRAY';

        for my $arg (@{ $inner->{args} }) {
            next     if !defined $arg || ref($arg);
            return 1 if $arg eq '_';
        }
    }
    return 0;
}

sub _has_null_arg ($goals) {
    return 0 if !defined $goals || ref($goals) ne 'ARRAY';

    for my $raw_goal (@{$goals}) {
        next if ref($raw_goal) ne 'HASH';
        my $inner =
            (exists $raw_goal->{not} && ref($raw_goal->{not}) eq 'HASH')
            ? $raw_goal->{not}
            : $raw_goal;
        next if exists $inner->{op};
        next if !defined $inner->{args} || ref($inner->{args}) ne 'ARRAY';

        for my $arg (@{ $inner->{args} }) {
            return 1 if !defined $arg;
        }
    }
    return 0;
}

sub _is_builtin_op ($name) {
    my %ops = map {$_ => 1} ('=', '!=', '<', '<=', '>', '>=', 'contains', 'ilike');
    return $ops{$name} ? 1 : 0;
}

sub _find_quoted_literals ($goals) {
    my @found;
    return \@found if !defined $goals || ref($goals) ne 'ARRAY';

    for my $raw_goal (@{$goals}) {
        next if ref($raw_goal) ne 'HASH';
        my $inner =
            (exists $raw_goal->{not} && ref($raw_goal->{not}) eq 'HASH')
            ? $raw_goal->{not}
            : $raw_goal;
        next if !defined $inner->{args} || ref($inner->{args}) ne 'ARRAY';

        for my $arg (@{ $inner->{args} }) {
            next if !defined $arg || ref($arg);
            if ($arg =~ m{\A (?: ".*" | '.*' ) \z}x && length($arg) >= 2) {
                push @found, $arg;
            }
        }
    }
    return \@found;
}

sub _check_goals_visibility ($self, $goals) {
    return undef if !defined $goals || ref($goals) ne 'ARRAY';

    my $idx = 0;
    for my $raw_goal (@{$goals}) {
        my $goal_idx = $idx++;
        next if ref($raw_goal) ne 'HASH';
        my $inner =
            (exists $raw_goal->{not} && ref($raw_goal->{not}) eq 'HASH')
            ? $raw_goal->{not}
            : $raw_goal;

        my $pred = $inner->{pred};
        next if !defined $pred || ref($pred) || !length $pred;

        my $arity =
            (defined $inner->{args} && ref($inner->{args}) eq 'ARRAY')
            ? scalar(@{ $inner->{args} })
            : undef;

        if (!$self->is_predicate_visible($pred, $arity)) {
            if (defined $arity) {
                my @expected = $self->_visible_arities_for($pred);
                if (@expected) {
                    my $exp_str = join(' or ', @expected);
                    return {
                        ok         => 0,
                        error_code => 'ARITY_MISMATCH',
                        error      =>
"Predicate '$pred' expects arity $exp_str, got $arity in goal #$goal_idx",
                        audit => { steps => 0, elapsed_ms => 0 },
                    };
                }
            }

            my $label = defined $arity ? "$pred/$arity" : $pred;
            return {
                ok         => 0,
                error_code => 'UNKNOWN_PREDICATE',
                error      => "Unknown predicate '$label'",
                audit      => { steps => 0, elapsed_ms => 0 },
            };
        }
    }
    return undef;
}

sub _visible_arities_for ($self, $pred) {
    my $desc = $self->filtered_describe;
    my @arities =
        sort {$a <=> $b}
        map  {$_->{arity}}
        grep {($_->{name} // '') eq $pred && defined $_->{arity}} @{ $desc->{predicates} // [] };
    return @arities;
}

sub _sanitize_query_spec ($self, $args) {
    my %spec;
    for my $k (qw(goals select group_by aggregates order_by offset distinct)) {
        $spec{$k} = $args->{$k} if exists $args->{$k};
    }

    # Clamp limit to [1, max_limit], falling back to default_limit
    my $limit = $self->default_limit;
    if (   defined $args->{limit}
        && !ref($args->{limit})
        && $args->{limit} =~ m{\A \d+ \z}x) {
        my $req = int($args->{limit});
        if ($req >= 1) {
            $limit = $req < $self->max_limit ? $req : $self->max_limit;
        }
    }
    $spec{limit} = $limit;

    # Strictly enforce max_steps ceiling (never allow 0 / unlimited from clients)
    my $steps = $self->max_steps;
    if (   defined $args->{max_steps}
        && !ref($args->{max_steps})
        && $args->{max_steps} =~ m{\A \d+ \z}x) {
        my $req = int($args->{max_steps});
        if ($req >= 1 && $req < $steps) {
            $steps = $req;
        }
    }
    $spec{max_steps} = $steps;

    # Strictly enforce timeout_ms ceiling
    my $timeout = $self->max_timeout_ms;
    if (   defined $args->{timeout_ms}
        && !ref($args->{timeout_ms})
        && $args->{timeout_ms} =~ m{\A \d+ \z}x) {
        my $req = int($args->{timeout_ms});
        if ($req >= 1 && $req < $timeout) {
            $timeout = $req;
        }
    }
    $spec{timeout_ms} = $timeout;

    return \%spec;
}

sub _kb_slug ($self) {
    my $slug = lc($self->name // 'kb');
    $slug =~ s{[^a-z0-9_]+}{_}gx;
    $slug =~ s{\A_+|_+\z}{}gx;
    return length($slug) ? $slug : 'kb';
}

sub _register_resources ($self) {
    my $server = $self->server;
    my $kb_id  = $self->_kb_slug;
    my $name   = $self->name;

    $server->resource(
        name        => "${kb_id}_schema",
        uri         => "logic://${kb_id}/schema",
        mime_type   => 'application/json',
        description => "Machine-readable schema and predicate catalog for $name",
        code        => sub ($r) {
            return $r->text_resource(_to_pretty_json($self->filtered_describe));
        },
    );

    $server->resource(
        name        => "${kb_id}_guide",
        uri         => "logic://${kb_id}/guide",
        mime_type   => 'text/markdown',
        description => "Auto-generated JSON-Datalog query authoring guide for $name",
        code        => sub ($r) {
            return $r->text_resource($self->_build_guide_markdown);
        },
    );

    return 1;
}

sub _build_guide_markdown ($self) {
    my $desc   = $self->filtered_describe;
    my $prefix = $self->prefix;
    my $name   = $desc->{name};
    my $ver    = $desc->{version};
    my $summary =
        length($desc->{description}) ? $desc->{description} . "\n\n" : '';

    my $example_block = $self->_build_example_query_json($desc->{predicates});

    return <<"MARKDOWN";
# Query Guide: $name (v$ver)

${summary}## Tools
- `${prefix}describe` — Inspect predicates, argument names, types, docstrings, and `ground_required` constraints.
- `${prefix}query` — Execute read-only JSON-Datalog conjunctive queries.

## Syntax Rules
- **Variables:** Strings beginning with `\$` (e.g. `\$name`, `\$dept`). Shared variables join across goals.
- **Wildcards:** Use `\$_` when an argument's value is not needed.
- **Literals:** Plain strings, numbers, or booleans match exact values.
- **Negation:** Use `{"not": {"pred": "...", "args": [...]}}`. Every variable inside a negated goal must be bound by a positive goal.
- **Built-in Filters (`op`):** Use `{"op": "<op>", "args": [lhs, rhs]}` with `=`, `!=`, `<`, `<=`, `>`, `>=`, `contains` (case-insensitive substring), or `ilike` (case-insensitive `%`/`_` wildcard). Variables must be bound by a positive goal.

## Example Query
```json
$example_block
```

## Server Guardrails
- Mode: **read-only**
- Max rows per query (`limit`): @{[ $self->max_limit ]} (default: @{[ $self->default_limit ]})
- Max resolution steps: @{[ $self->max_steps ]}
- Max timeout: @{[ $self->max_timeout_ms ]} ms
MARKDOWN
}

sub _build_example_query_json ($self, $predicates) {
    my $first =
        (ref($predicates) eq 'ARRAY' && @{$predicates})
        ? $predicates->[0]
        : undef;
    if (!$first) {
        return _to_pretty_json(
            {
                goals  => [{ pred => 'example_pred', args => ['$x'] }],
                select => ['$x'],
                limit  => 10,
            }
        );
    }

    my @arg_vars =
        map {'$' . ($_->{name} // 'x')} @{ $first->{args} // [] };
    if (!@arg_vars && ($first->{arity} // 0) > 0) {
        @arg_vars = map {'$arg' . $_} (0 .. $first->{arity} - 1);
    }

    my $json = _to_pretty_json(
        {
            goals  => [{ pred => $first->{name}, args => \@arg_vars }],
            select => \@arg_vars,
            limit  => 10,
        }
    );
    $json =~ s{\s*\z}{}x;
    return $json;
}

sub _register_prompts ($self) {
    my $server = $self->server;
    my $prefix = $self->prefix;
    my $name   = $self->name;

    $server->prompt(
        name        => 'consult_knowledge_base',
        description => "Workflow prompt for answering questions using the $name knowledge base.",
        arguments   => [
            {
                name        => 'question',
                description => 'The question to investigate using the knowledge base',
                required    => 1,
            },
        ],
        code => sub ($p, $args) {
            my $q    = $args->{question} // '';
            my $text = <<"PROMPT";
You have access to the '$name' Relational Logic Knowledge Base via MCP tools.
User Question: "$q"

Workflow:
1. Call `${prefix}describe` to discover the available predicates, argument names, and `ground_required` constraints.
2. Formulate a conjunctive JSON-Datalog query and execute it with `${prefix}query` (using `\$var` variables and `select` for the values you need).
3. Base your answer strictly on the returned query results. Do not guess or invent facts that are not supported by the knowledge base.
PROMPT
            $text =~ s{\s*\z}{}x;
            return $p->text_prompt($text);
        },
    );

    return 1;
}

sub _run_http_daemon ($self, %opts) {
    require Mojolicious;
    require Mojo::Server::Daemon;

    my $host = $opts{host};
    my $port = $opts{port};
    my $path = $opts{path};
    $path = "/$path" if $path !~ m{\A/}x;

    my $app = Mojolicious->new;
    $app->log->level($opts{log_level});

    $app->routes->any($path => $self->to_action);

    my $desc  = $self->filtered_describe;
    my $count = scalar @{ $desc->{predicates} };
    my $title = $self->name;
    my $ver   = $self->version;

    $app->routes->get(
        '/' => sub ($c) {
            return $c->render(text => "$title (v$ver) — Logic::Relational::MCP Server\n"
                    . "MCP Endpoint: $path\n"
                    . "Mode: read-only\n"
                    . "Exposed Predicates: $count\n",);
        }
    );

    my $listen = "http://$host:$port";
    print {*STDERR} "Starting $title MCP HTTP Server on $listen$path\n";

    my $daemon = Mojo::Server::Daemon->new(
        app    => $app,
        listen => [$listen],
    );
    return $daemon->run;
}

sub _resolve_program ($target) {
    if (blessed($target)) {
        if ($target->isa('Logic::Relational::Program')) {
            return $target;
        }
        croak 'program must be a Logic::Relational::Program instance or logic package name';
    }

    if (ref($target) || !length($target)) {
        croak 'program must be a Logic::Relational::Program instance or logic package name';
    }

    if ($target !~ m{\A [a-zA-Z_]\w*(?:::[a-zA-Z_]\w*)* \z}x) {
        croak "Invalid logic package name '$target'";
    }

    if (!$target->can('program')) {
        my $mod_file = $target =~ s{::}{/}grx . '.pm';
        try {
            require $mod_file;
        } catch ($e) {
            croak "Could not load logic package '$target': $e";
        }
    }

    if (!$target->can('program')) {
        croak "Package '$target' does not provide a ->program method";
    }

    my $prog = $target->program;
    if (!blessed($prog) || !$prog->isa('Logic::Relational::Program')) {
        croak "Package '$target'->program did not return a Logic::Relational::Program instance";
    }

    return $prog;
}

sub _validate_filter_list ($label, $val) {
    return undef if !defined $val;
    if (ref($val) ne 'ARRAY') {
        croak "$label parameter must be an arrayref of predicate names";
    }
    return [@{$val}];
}

sub _build_filter_set ($list) {
    return undef if !defined $list;
    my %lookup = map {$_ => 1} @{$list};
    return \%lookup;
}

sub _validate_positive_int ($label, $val) {
    if (!defined $val || ref($val) || $val !~ m{\A \d+ \z}x || $val < 1) {
        croak "$label must be a positive integer";
    }
    return int($val);
}

sub _build_default_instructions ($program, $prefix, $name, $version) {
    my $desc = $program->description // '';
    my $header =
        length($desc)
        ? "$name (v$version): $desc"
        : "$name (v$version) — Relational Logic Knowledge Base MCP Server.";

    my $body = <<"INST";
$header

WORKFLOW:
1. Call ${prefix}describe first to inspect available predicates, arities, argument names, and groundness requirements.
2. Call ${prefix}query with structured JSON-Datalog goals:
   - Variables start with "\$" (e.g. "\$x", "\$name").
   - Anonymous wildcards use "\$_".
   - Literal constants are plain JSON strings, numbers, or booleans (do not wrap strings in extra inner quotes).
   - Negation uses {"not": {"pred": "...", "args": [...]}}; negated variables must be bound by a positive goal.
   - Built-in comparison/matching filters use {"op": "<op>", "args": [lhs, rhs]} with =, !=, <, <=, >, >=, contains, or ilike.
3. Ground all factual claims strictly in returned query results. Do not guess or hallucinate facts.
INST

    $body =~ s{\s*\z}{}x;
    return $body;
}

1;

__END__

=head1 MCP SURFACE

Out of the box, C<Logic::Relational::MCP> registers the following MCP primitives
(using the configured C<prefix>, which defaults to C<kb_>):

=over 4

=item * B<Tools:>

=over 4

=item * C<kb_describe> - Returns the filtered schema (program metadata, capabilities,
and predicate descriptors with argument names, types, docstrings, and C<ground_required>).
Optionally accepts C<{ predicate =E<gt> "name" | "name/arity" }> to inspect a single predicate.

=item * C<kb_query> - Executes a read-only JSON-Datalog conjunctive query with
negation-as-failure, variable projection (C<select>), set deduplication (C<distinct>),
and server-enforced C<max_limit>, C<max_steps>, and C<max_timeout_ms> ceilings.

=back

=item * B<Resources:>

=over 4

=item * C<logic://E<lt>slugE<gt>/schema> (C<application/json>) - Live filtered schema.

=item * C<logic://E<lt>slugE<gt>/guide> (C<text/markdown>) - Auto-generated query guide
synthesized from the knowledge base's actual predicates and server limits.

=back

=item * B<Prompts:>

=over 4

=item * C<consult_knowledge_base> - Reusable workflow prompt guiding an LLM to inspect
the schema first and ground its answer strictly in query results.

=back

=back

You can register additional domain-specific tools, resources, or prompts on the
underlying L<MCP::Server> via C<< $mcp->server->tool(...) >>.

=head1 DOCUMENTING YOUR KNOWLEDGE BASE FOR LLMS

Because an LLM relies on C<kb_describe> and the server instructions to understand
what your knowledge base contains and how to query it, clear metadata inside your
L<Logic::Relational> program directly improves query accuracy - especially with
smaller local models.

Using L<Logic::Relational::Syntax> (v0.04+):

    logic InventoryKB {
        description 'Warehouse stock levels, supplier lead times, and reorder rules';
        program_version '1.0.0';

        predicate sku_stock => (
            doc  => 'Current on-hand quantity for a product SKU (e.g. "SKU-100", 42)',
            args => [
                { name => 'sku',      type => 'string',  description => 'Product SKU code (e.g. SKU-100)' },
                { name => 'quantity', type => 'integer', description => 'Units currently in stock' },
            ],
        );

        predicate needs_reorder => (
            doc             => 'True when a SKU is below its safety threshold (arg 0 must be bound)',
            ground_required => [0],
            args            => ['sku'],
        );
    }

Or programmatically on a L<Logic::Relational::Program> instance:

    my $prog = Logic::Relational::Program->new(
        name        => 'InventoryKB',
        version     => '1.0.0',
        description => 'Warehouse stock levels, supplier lead times, and reorder rules',
    );
    $prog->set_predicate_metadata(
        'sku_stock/2',
        {
            doc  => 'Current on-hand quantity for a product SKU (e.g. "SKU-100", 42)',
            args => [ 'sku', 'quantity' ],
        }
    );

B<Practical tips for LLM-friendly schemas:>

=over 4

=item * B<Include concrete value examples in C<doc> and argument descriptions:>
If a predicate expects canonical strings (e.g. C<"Doctor"> rather than C<"Dr">,
or C<"lower_back"> rather than C<"Lower Back">), include 2-3 real examples or list
closed enum values directly in C<doc>.

=item * B<Be literal and unambiguous:>
LLMs take predicate descriptions at face value. Avoid mentioning concepts or
statuses (such as "active or inactive") unless there is actually a predicate or
argument that distinguishes them.

=item * B<Declare C<ground_required> on constrained rules:>
For rules that use internal negation or require a bound lookup key, specify
zero-based argument indices in C<< ground_required => [ ... ] >> so the query
planner rejects unbound calls cleanly instead of floundering.

=item * B<Hide internal helper predicates:>
Mark internal recursive helpers or sensitive tables with C<< private => 1 >> in
L<Logic::Relational> / L<Logic::Relational::DBI> metadata (or use C<hide> / C<expose>
when creating the MCP server) so they do not clutter C<kb_describe> or leak via
C<kb_query>.

=back

=head1 DYNAMIC & DATABASE-BACKED KNOWLEDGE BASES

Although C<Logic::Relational::MCP> v0.13 exposes a read-only MCP interface, your
underlying knowledge base does I<not> have to be static.

For SQL-backed knowledge bases (B<SQLite>, B<PostgreSQL>, B<MariaDB>, B<MySQL>,
or any ANSI-SQL L<DBI> driver), use L<Logic::Relational::DBI> rather than
hand-rolling SQL generators. It binds normal SQL tables or views directly as
predicates with parameterized bound-argument pushdown, identifier quoting,
startup schema verification, C<private =E<gt> 1> metadata forwarding, and
self-join-safe fetching:

    use Logic::Relational::DBI;
    use Logic::Relational::MCP;

    my $db = Logic::Relational::DBI->new(
        program => 'TelemetryKB',
        dsn     => $ENV{TELEMETRY_DSN},
    );

    $db->bind_table(
        predicate => 'sensor_reading',
        table     => 'readings',
        columns   => ['sensor_id', 'metric', 'value'],
        doc       => 'Latest telemetry readings from monitored sensors',
        args      => [
            { name => 'sensor_id', type => 'string' },
            { name => 'metric',    type => 'string' },
            { name => 'value',     type => 'number' },
        ],
    );

    Logic::Relational::MCP->serve($db->program);

External processes can write to the SQL database concurrently using standard
RDBMS locking, transactions, and credentials while C<Logic::Relational::MCP>
provides the deductive reasoning layer for LLMs. Because L<Logic::Relational::DBI>
does not cache rows across queries and L<Logic::Relational> creates a fresh
per-query tabling cache for every C<query_data()> call, committed updates are
immediately visible to subsequent MCP calls.

For non-SQL live sources (such as REST APIs, in-process telemetry, or computed
streams), you can still back individual predicates with custom
L<Logic::Relational> C<generator>s.

=head1 SEE ALSO

L<Logic::Relational>, L<Logic::Relational::DBI>,
L<Logic::Relational::Manual::JSONDatalog>, L<MCP::Server>

=head1 AUTHOR

Matt Johnson <mjohnson@affectivesilicon.com>

=head1 AI

This module was developed with assistance from Gemini 4 Neon.

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Matt Johnson.
This is free software, licensed under the GNU General Public License, Version 3.

=cut

