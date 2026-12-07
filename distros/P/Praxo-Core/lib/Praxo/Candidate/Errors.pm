package Praxo::Candidate::Error;

use strict;
use warnings;
use overload '""' => sub { $_[0]->{message} }, fallback => 1;
use Praxo::Execution ();

our @ISA = ('Praxo::Errors::Error');

sub new {
    my ($class, $code, $category, $operation, $cause) = @_;
    return bless {
        code => $code,
        category => $category,
        operation => $operation,
        cause => $cause,
        message => $code,
    }, $class;
}

sub code { $_[0]->{code} }
sub category { $_[0]->{category} }
sub operation { $_[0]->{operation} }
sub cause { $_[0]->{cause} }

sub projection {
    my ($self) = @_;
    return {
        code => $self->{code},
        category => $self->{category},
        operation => $self->{operation},
    };
}

sub outcome {
    my ($self, %args) = @_;
    return Praxo::Execution::outcome(
        state => 'failed',
        reason => $self->{code},
        effect_certainty => $args{effect_certainty} // 'unknown',
        effect_verified => $args{effect_verified},
        retry_safe => $args{retry_safe},
    );
}

sub metric_labels {
    my ($self, $extra) = @_;
    return Praxo::Execution::metric_labels(
        code => $self->{code},
        category => $self->{category},
        operation => $self->{operation},
        extra => $extra // {},
    );
}

package Praxo::Candidate::Boundary;

use strict;
use warnings;
use Scalar::Util qw(blessed);
use Praxo::Errors ();

our %KNOWN = (
    'AGENT_MODEL_REQUIRED' => ['configuration', 'run.validate'],
    'AGENT_POLICY_REQUIRED' => ['configuration', 'run.validate'],
    'AGENT_TOOL_SCOPE_REQUIRED' => ['configuration', 'run.validate'],
    'AGENT_INVALID_OPTIONS' => ['configuration', 'run.validate'],
    'AGENT_POLICY_DENIED' => ['governance', 'policy.authorize'],
    'AGENT_POLICY_FAILED' => ['governance', 'policy.authorize'],
    'AGENT_TOOL_NOT_ALLOWED' => ['governance', 'tool.authorize'],
    'AGENT_TOOL_NOT_SELECTED' => ['governance', 'tool.authorize'],
    'AGENT_APPROVAL_DENIED' => ['governance', 'approval.decide'],
    'AGENT_INTERRUPT_UNHANDLED' => ['configuration', 'approval.decide'],
    'AGENT_INTERRUPT_DECISION_INVALID' => ['governance', 'approval.decide'],
    'TOOL_NOT_FOUND' => ['tool', 'tool.resolve'],
    'TOOL_ARGUMENTS_INVALID' => ['tool', 'tool.validate'],
    'TOOL_INVOCATION_FAILED' => ['tool', 'tool.invoke'],
    'TOOL_RESULT' => ['tool', 'tool.result'],
    'AGENT_MAX_STEPS' => ['resource', 'run.execute'],
    'AGENT_MAX_TOKENS' => ['resource', 'run.execute'],
    'AGENT_CONTEXT_BUDGET' => ['resource', 'context.prepare'],
    'AGENT_TOOL_CALL_LIMIT' => ['resource', 'tool.invoke'],
    'AGENT_MODEL_CALL_LIMIT' => ['resource', undef],
    'AGENT_STRUCTURED_OUTPUT' => ['model', undef],
    'AGENT_SUBAGENT_UPDATE_UNSUPPORTED' => ['lifecycle', 'subagent.update'],
    'AGENT_RUBRIC_FAILED' => ['governance', 'evaluation.grade'],
    'CHECKPOINT_TYPE_NOT_ALLOWED' => ['governance', 'checkpoint.decode'],
    'CHECKPOINT_ERROR' => ['lifecycle', 'checkpoint.store'],
    'HTTP_BODY_TOO_LARGE' => ['resource', 'http.read'],
    'PLUGIN_NOT_ACTIVE' => ['lifecycle', 'plugin.transition'],
    'PLUGIN_INVALID_TRANSITION' => ['lifecycle', 'plugin.transition'],
    'PLUGIN_DRAIN_TIMEOUT' => ['lifecycle', 'plugin.drain'],
    'PLUGIN_DRAIN_CANCELED' => ['lifecycle', 'plugin.drain'],
    'PLUGIN_INFLIGHT_UNDERFLOW' => ['internal', 'plugin.release'],
    'PLUGIN_INVALID_MANIFEST' => ['configuration', 'plugin.validate'],
    'AGENT_ABORTED' => ['lifecycle', 'run.execute'],
    'AGENT_CANCELLED' => ['lifecycle', undef],
    'AGENT_MIDDLEWARE' => ['internal', 'middleware.invoke'],
    'AGENT_STREAM' => ['lifecycle', undef],
    'AGENT_OFFLOAD' => ['internal', 'tool.result'],
    'PRAXO_ERROR' => ['internal', 'run.execute'],
    'POLICY_ERROR' => ['governance', undef],
    'AGENT_MODEL_FAILED' => ['model', undef],
    'AGENT_DEADLINE_EXCEEDED' => ['lifecycle', undef],
    'MIDDLEWARE_FAILED' => ['internal', 'middleware.invoke'],
    'HOOK_FAILED' => ['internal', 'hook.invoke'],
    'SINK_DELIVERY_FAILED' => ['transport', 'sink.emit'],
    'STREAM_DELIVERY_FAILED' => ['transport', 'stream.deliver'],
    'EXECUTION_CLEANUP_FAILED' => ['lifecycle', 'run.cleanup'],
    'EXECUTION_INTERNAL' => ['internal', 'run.execute'],
    'MODEL_CONFIG' => ['configuration', 'run.validate'],
    'MODEL_HTTP' => ['transport', undef],
    'MODEL_RESPONSE' => ['model', undef],
    'MODEL_STREAM' => ['model', 'model.stream'],
    'MODEL_OPERATION_UNSUPPORTED' => ['model', undef],
    'MCP_ERROR' => ['transport', 'mcp.call'],
    'MCP_PROTOCOL' => ['transport', 'mcp.call'],
    'MCP_TRANSPORT' => ['transport', 'mcp.call'],
    'MCP_HANDSHAKE' => ['transport', 'mcp.call'],
    'MCP_PAGINATION' => ['transport', 'mcp.call'],
    'MCP_DUPLICATE_TOOL' => ['configuration', 'mcp.call'],
    'MCP_TOOL_ERROR' => ['tool', 'mcp.call'],
    'MCP_RPC' => ['transport', 'mcp.call'],
    'MCP_TIMEOUT' => ['transport', 'mcp.call'],
    'MCP_CLOSED' => ['lifecycle', 'mcp.call'],
    'MCP_CANCELLED' => ['lifecycle', 'mcp.call'],
);

our %MULTI = (
    'AGENT_APPROVAL_DENIED' => ['approval.decide', 'tool.authorize'],
    'POLICY_ERROR' => ['policy.authorize', 'run.validate'],
    'AGENT_CANCELLED' => ['run.execute', 'model.generate', 'model.stream', 'tool.invoke'],
    'AGENT_DEADLINE_EXCEEDED' => ['run.execute', 'model.generate', 'model.stream', 'tool.invoke'],
    'AGENT_STREAM' => ['model.stream', 'stream.deliver'],
    'AGENT_MODEL_CALL_LIMIT' => ['model.generate', 'model.stream'],
    'AGENT_STRUCTURED_OUTPUT' => ['model.generate', 'model.stream', 'middleware.invoke'],
    'MODEL_HTTP' => ['model.generate', 'model.stream'],
    'MODEL_RESPONSE' => ['model.generate', 'model.stream'],
    'MODEL_OPERATION_UNSUPPORTED' => ['model.generate', 'model.stream'],
    'AGENT_MODEL_FAILED' => ['model.generate', 'model.stream'],
);

our %FALLBACK = (
    'run.validate' => ['AGENT_INVALID_OPTIONS', 'configuration'],
    'policy.authorize' => ['AGENT_POLICY_FAILED', 'governance'],
    'model.generate' => ['AGENT_MODEL_FAILED', 'model'],
    'model.stream' => ['AGENT_MODEL_FAILED', 'model'],
    'tool.resolve' => ['TOOL_NOT_FOUND', 'tool'],
    'tool.validate' => ['TOOL_ARGUMENTS_INVALID', 'tool'],
    'tool.invoke' => ['TOOL_INVOCATION_FAILED', 'tool'],
    'tool.result' => ['TOOL_RESULT', 'tool'],
    'middleware.invoke' => ['MIDDLEWARE_FAILED', 'internal'],
    'hook.invoke' => ['HOOK_FAILED', 'internal'],
    'sink.emit' => ['SINK_DELIVERY_FAILED', 'transport'],
    'stream.deliver' => ['STREAM_DELIVERY_FAILED', 'transport'],
);

our %LEGACY = (
    'AGENT_POLICY_DENIED' => ['governance', 'policy.authorize'],
    'AGENT_TOOL_NOT_ALLOWED' => ['governance', 'tool.authorize'],
    'AGENT_TOOL_NOT_SELECTED' => ['governance', 'tool.authorize'],
    'AGENT_APPROVAL_DENIED' => ['governance', 'approval.decide'],
    'AGENT_INTERRUPT_UNHANDLED' => ['configuration', 'approval.decide'],
    'AGENT_INTERRUPT_DECISION_INVALID' => ['governance', 'approval.decide'],
    'AGENT_MAX_STEPS' => ['resource', 'run.execute'],
    'AGENT_MAX_TOKENS' => ['resource', 'run.execute'],
    'AGENT_CONTEXT_BUDGET' => ['resource', 'context.prepare'],
    'AGENT_TOOL_CALL_LIMIT' => ['resource', 'tool.invoke'],
    'AGENT_CANCELLED' => ['lifecycle', 'run.execute'],
    'AGENT_INVALID_OPTIONS' => ['configuration', 'run.validate'],
    'TOOL_NOT_FOUND' => ['tool', 'tool.resolve'],
);

sub classify {
    my ($error, $operation) = @_;
    return $error if blessed($error) && $error->isa('Praxo::Candidate::Error');
    if (blessed($error) && $error->isa('Praxo::Errors::Error')) {
        my $code = $error->{code};
        if (defined($code) && exists $KNOWN{$code}) {
            my ($category, $owner) = @{ $KNOWN{$code} };
            my $selected = $owner;
            if (!defined($selected)) {
                my $multi = $MULTI{$code};
                $selected = $operation
                    if $multi && grep { $_ eq $operation } @$multi;
            }
            if (defined $selected) {
                return Praxo::Candidate::Error->new($code, $category, $selected, $error);
            }
        }
    }
    my $fallback = $FALLBACK{$operation};
    my ($code, $category) = $fallback ? @$fallback : ('EXECUTION_INTERNAL', 'internal');
    my $owner = $fallback ? $operation : 'run.execute';
    return Praxo::Candidate::Error->new($code, $category, $owner, $error);
}

sub call {
    my ($operation, $code) = @_;
    my @result;
    my $ok = eval { @result = $code->(); 1 };
    return wantarray ? @result : $result[0] if $ok;
    my $error = $@;
    die classify($error, $operation);
}

sub project {
    my ($error) = @_;
    if (blessed($error) && $error->isa('Praxo::Candidate::Error')) {
        return $error->projection;
    }
    if (blessed($error) && $error->isa('Praxo::Errors::Error')) {
        my $code = $error->{code};
        if (defined($code) && exists $LEGACY{$code}) {
            my ($category, $operation) = @{ $LEGACY{$code} };
            return { code => $code, category => $category, operation => $operation };
        }
    }
    return { code => 'EXECUTION_INTERNAL', category => 'internal', operation => 'run.execute' };
}

1;
