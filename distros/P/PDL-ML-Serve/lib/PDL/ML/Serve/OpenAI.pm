package PDL::ML::Serve::OpenAI;

use 5.016;
use Mojo::Base 'Mojolicious', -signatures;
use Mojo::IOLoop ();
use Mojo::JSON   qw(encode_json false true);
use Mojo::Util   qw(secure_compare);
use PDL::ML::Serve::OutputParser ();

our $VERSION = '0.018';

has 'engine';
has 'api_key';
has model_name => 'default';
has context    => 0;
has thinking   => 0;
has sampling   => sub { { temperature => 0.7, top_p => 0.8, top_k => 20 } };
has interval   => 0.01;

sub startup ($self) {
    $self->max_request_size(64 * 1024 * 1024);
    $self->secrets([ map { rand } 1 .. 4 ]);
    my $r = $self->routes;
    $r->get('/health')->to(cb => sub ($c) {
        my $status = $self->engine->status;
        $c->render(json => { status => $status->{serving} ? 'ok' : 'error', %{$status} }, status => $status->{serving} ? 200 : 503);
    });
    my $v1 = $r->under('/v1' => sub ($c) {
        my $key = $self->api_key // return 1;
        my ($given) = ($c->req->headers->authorization // '') =~ /\ABearer\s+(\S+)\z/;
        return 1 if secure_compare($given // '', $key);
        _error($c, 401, 'Invalid API key', 'invalid_api_key');
        return undef;
    });
    $v1->get('/models')->to(cb => sub ($c) {
        $c->render(json => { object => 'list', data => [ {
            id => $self->model_name, object => 'model', owned_by => 'local',
            ($self->context ? (context_length => $self->context) : ()),
        } ] });
    });
    $v1->post('/chat/completions')->to(cb => sub ($c) { $self->_chat($c) });
    return;
}

sub _error ($c, $status, $message, $code = undef) {
    $c->res->headers->header('Retry-After' => 5) if $status == 429;
    my $type = $status == 429 ? 'rate_limit_error' : $status >= 500 ? 'server_error' : 'invalid_request_error';
    return $c->render(json => { error => { message => $message, type => $type, code => $code } }, status => $status);
}

# The status and code for a message from the engine
sub _explain ($message) {
    $message =~ s/ at \S+ line \d+\.?\s*\z//;
    return (429, $message, 'busy')                       if $message =~ s/\ABusy: //;
    return (400, $message, 'context_length_exceeded')    if $message =~ s/EDGELLM_INPUT_TOO_LONG: //;
    return (400, $message, undef);
}

sub _plain ($content) {
    return $content if ref $content ne 'ARRAY' || grep { ref && ($_->{type} // 'text') ne 'text' } @{$content};
    return join '', map { ref ? $_->{text} // '' : $_ } @{$content};
}

# Chat templates want at most one system message, at the start. Later ones stay
# where they are as user messages, so that the text before them can be reused.
sub _messages ($given) {
    my (@system, @out);
    for my $message (@{$given}) {
        my %m = %{$message};
        $m{content} = _plain($m{content}) if exists $m{content};
        if (($m{role} // '') =~ /\A(?:system|developer)\z/) {
            if (!@out) { push @system, $m{content}; next }
            $m{role} = 'user';
        }
        push @out, \%m;
    }
    unshift @out, { role => 'system', content => join "\n\n", @system } if @system;
    return \@out;
}

sub _options ($self, $body) {
    my %o;
    $o{max_tokens} = $body->{max_completion_tokens} // $body->{max_tokens} // ($self->context || 8192);
    my %default = %{ $self->sampling };
    $o{$_} = $body->{$_} // $default{$_} for qw(temperature top_p top_k);
    if (!$o{temperature}) { @o{qw(temperature top_p top_k)} = (1, 1, 1) }
    $o{$_} = $body->{$_} for grep { defined $body->{$_} } qw(
        seed presence_penalty frequency_penalty repetition_penalty parallel_tool_calls ignore_eos
    );
    $o{stop} = ref $body->{stop} ? $body->{stop} : [ $body->{stop} ] if defined $body->{stop};
    $o{tools} = $body->{tools} if @{ $body->{tools} || [] } && ($body->{tool_choice} // '') ne 'none';
    $o{enable_thinking} = ($body->{chat_template_kwargs} || {})->{enable_thinking}
        // (defined $body->{reasoning_effort} ? $body->{reasoning_effort} ne 'none' : $self->thinking) ? 1 : 0;
    $o{skip_special_tokens} = 0;    # the parser needs to see the markers of tool calls
    return %o;
}

sub _chat ($self, $c) {
    my $body = $c->req->json;
    return _error($c, 400, 'The request must be a JSON object with messages')
        if ref $body ne 'HASH' || ref $body->{messages} ne 'ARRAY' || grep { ref ne 'HASH' } @{ $body->{messages} };
    return _error($c, 400, 'Only n = 1 is supported') if ($body->{n} // 1) != 1;
    return _error($c, 400, 'response_format is not supported')
        if ref $body->{response_format} && ($body->{response_format}{type} // 'text') ne 'text';

    my %options = $self->_options($body);
    my $id = eval { $self->engine->submit(_messages($body->{messages}), %options) }
        // return _error($c, _explain($@));

    my $parser = PDL::ML::Serve::OutputParser->new(tools => $options{tools}, thinking => $options{enable_thinking});
    my %base   = (id => "chatcmpl-$id-" . time, created => time, model => $self->model_name);
    my %usage  = (prompt_tokens => 0, completion_tokens => 0, cached => 0);
    my ($open, $quiet, $finished) = (0, time, 0);
    my %whole  = (content => '', reasoning => '', calls => []);

    my $send = sub ($data) {
        if (!$open++) {
            $c->res->headers->content_type('text/event-stream')->cache_control('no-cache');
            $c->res->headers->header('X-Accel-Buffering' => 'no');
        }
        $quiet = time;
        $c->write_chunk('data: ' . (ref $data ? encode_json($data) : $data) . "\n\n");
    };
    my $delta = sub ($delta, $reason = undef) {
        $delta = { role => 'assistant', %{$delta} } if !$open;
        $send->({ %base, object => 'chat.completion.chunk',
            choices => [ { index => 0, delta => $delta, finish_reason => $reason } ] });
    };
    my $usage = sub {
        return { prompt_tokens => $usage{prompt_tokens}, completion_tokens => $usage{completion_tokens},
            total_tokens => $usage{prompt_tokens} + $usage{completion_tokens},
            prompt_tokens_details => { cached_tokens => $usage{cached} } };
    };

    my $timer;
    my $stop = sub { Mojo::IOLoop->remove($timer) if $timer; undef $timer };
    $c->render_later;
    $c->inactivity_timeout(3600);
    my $tx = $c->tx;    # keeps the connection's objects while the answer is written
    $tx->on(finish => sub { $stop->(); $self->engine->cancel($id) if !$finished; undef $tx });

    my $step = sub {
        while (my $chunk = $self->engine->next_chunk($id)) {
            $usage{prompt_tokens} = $chunk->{prompt_tokens}        if defined $chunk->{prompt_tokens};
            $usage{cached}        = $chunk->{reused_prompt_tokens} if defined $chunk->{reused_prompt_tokens};
            $usage{completion_tokens} += @{ $chunk->{token_ids} };
            for my $event ($parser->add($chunk->{text}, $chunk->{finished})) {
                if (my $call = $event->{tool_call}) {
                    my %call = (id => $call->{id}, type => 'function',
                        function => { name => $call->{name}, arguments => $call->{arguments} });
                    push @{ $whole{calls} }, \%call;
                    $delta->({ tool_calls => [ { index => $call->{index}, %call } ] }) if $body->{stream};
                } else {
                    my ($kind) = keys %{$event};
                    $whole{$kind} .= $event->{$kind};
                    $delta->({ ($kind eq 'reasoning' ? 'reasoning_content' : 'content') => $event->{$kind} }) if $body->{stream};
                }
            }
            next if !$chunk->{finished};

            $finished = 1;
            $stop->();
            if (defined $chunk->{error}) {
                $self->log->error("Request $id failed: $chunk->{error}");
                my ($status, $message, $code) = _explain($chunk->{error});
                $status = 500 if $status == 400 && !defined $code;
                return _error($c, $status, $message, $code) if !$open;
                $send->({ error => { message => $message, type => 'server_error', code => $code } });
                return $c->write_chunk('');
            }
            my $reason = @{ $whole{calls} } ? 'tool_calls' : $chunk->{finish_reason};
            if ($body->{stream}) {
                $delta->({}, $reason);
                $send->({ %base, object => 'chat.completion.chunk', choices => [], usage => $usage->() })
                    if ($body->{stream_options} || {})->{include_usage};
                $send->('[DONE]');
                return $c->write_chunk('');
            }
            my %message = (role => 'assistant', content => length $whole{content} ? $whole{content} : @{ $whole{calls} } ? undef : '');
            $message{reasoning_content} = $whole{reasoning} if length $whole{reasoning};
            $message{tool_calls}        = $whole{calls}     if @{ $whole{calls} };
            return $c->render(json => { %base, object => 'chat.completion', usage => $usage->(),
                choices => [ { index => 0, message => \%message, finish_reason => $reason } ] });
        }
        # A comment, so that nobody on the way closes a connection that is quiet
        # because a long tool call is being written
        if ($open && time - $quiet >= 10) { $quiet = time; $c->write_chunk(": writing\n\n") }
        return;
    };
    $timer = Mojo::IOLoop->recurring($self->interval => sub {
        return if eval { $step->(); 1 };
        my $error = $@;
        $self->log->error("Request $id: $error");
        $finished = 1;
        $stop->();
        $self->engine->cancel($id);
        $open ? $c->write_chunk('') : _error($c, 500, 'Internal error');
    });
    return;
}

1;

__END__

=encoding utf8

=head1 NAME

PDL::ML::Serve::OpenAI - Web server with the OpenAI chat API for a language model in this process

=head1 SYNOPSIS

    use Mojo::Server::Daemon;
    use PDL::ML::Engine::TensorRT::EdgeLLM::Scheduler;
    use PDL::ML::Serve::OpenAI;

    my $engine = PDL::ML::Engine::TensorRT::EdgeLLM::Scheduler->new(engine_dir => '/srv/engines/qwen');
    my $app    = PDL::ML::Serve::OpenAI->new(engine => $engine, model_name => 'coder');
    Mojo::Server::Daemon->new(app => $app, listen => [ 'http://127.0.0.1:8080' ])->run;

=head1 DESCRIPTION

A L<Mojolicious> application with these addresses:

=over 4

=item C<POST /v1/chat/completions>

Answers a conversation, all at once or as a stream. Tools, stop strings, seeds,
penalties, and C<chat_template_kwargs> with C<enable_thinking> are supported.
Images, C<response_format>, and C<n> are not. C<tool_choice> can only turn tools
off. If the client goes away, the answer is stopped.

=item C<GET /v1/models>

Names the model.

=item C<GET /health>

Says whether the engine works. This needs no API key.

=back

System messages at the start are joined into one, and later ones are given to the
model as user messages. The program L<pdl-ml-openai-server> starts this server
from the command line. Use it with one process: an engine cannot be shared.

=head1 METHODS

=head2 new

=for ref

Make the application.

=for usage

    my $app = PDL::ML::Serve::OpenAI->new(engine => $engine, %options);

=over 4

=item C<engine>

An object with the methods C<submit>, C<next_chunk>, C<cancel>, and C<status> of
L<PDL::ML::Engine::TensorRT::EdgeLLM::Scheduler>.

=item C<api_key>

If set, clients must send it as a bearer token.

=item C<model_name>

The name in answers, C<default> by default. The name in a request is not checked.

=item C<context>

The number of tokens that the engine can hold, used as the limit for answers whose
request has none. With 0, the default, that limit is 8192.

=item C<thinking>

Whether the model thinks first if a request does not say. Off by default.

=item C<sampling>

A hashref with C<temperature>, C<top_p>, and C<top_k> for requests that do not
say. The defaults are 0.7, 0.8, and 20.

=item C<interval>

Seconds between looks for new text, 0.01 by default.

=back

=head2 startup

=for ref

Set up the addresses. Mojolicious calls this.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
