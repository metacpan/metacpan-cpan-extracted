use strict;
use warnings;
use Test::More;
use Test::Mojo;
use Mojo::IOLoop;
use Mojo::UserAgent;
use Mojo::JSON qw(decode_json);
use PDL::ML::Serve::OpenAI;

# An engine that says what it is told to
package Fake::Engine {
    sub new { return bless { next => 1, cancelled => [] }, shift }
    sub script { my ($self, @chunks) = @_; $self->{script} = \@chunks; return }
    sub submit {
        my ($self, $messages, %options) = @_;
        die $self->{refuse} if $self->{refuse};
        @{$self}{qw(messages options)} = ($messages, \%options);
        $self->{answers}{ $self->{next} } = [ @{ $self->{script} } ];
        return $self->{next}++;
    }
    sub next_chunk {
        my ($self, $id) = @_;
        my $chunk = shift @{ $self->{answers}{$id} } // return;
        return if !ref $chunk;    # nothing yet
        return { token_ids => [1], prompt_tokens => 20, reused_prompt_tokens => 15, text => '', %{$chunk} };
    }
    sub cancel { my ($self, $id) = @_; push @{ $self->{cancelled} }, $id; return }
    sub status { return { serving => 1 } }
}

my $engine = Fake::Engine->new;
my $app    = PDL::ML::Serve::OpenAI->new(engine => $engine, model_name => 'm', api_key => 'secret', context => 100);
$app->log->level('fatal');
my $t    = Test::Mojo->new($app);
my $auth = { Authorization => 'Bearer secret' };
my @ask  = (messages => [ { role => 'user', content => 'Hi' } ]);
my @tool = (tools => [ { type => 'function', function => { name => 'read', parameters => { type => 'object', properties => {} } } } ]);
my @done = (finished => 1, finish_reason => 'stop');
my $url  = '/v1/chat/completions';

$t->get_ok('/health')->status_is(200)->json_is('/status' => 'ok');
$t->get_ok('/v1/models')->status_is(401);
$t->get_ok('/v1/models' => { Authorization => 'Bearer wrong' })->status_is(401);
$t->get_ok('/v1/models' => $auth)->status_is(200)->json_is('/data/0/id' => 'm');

$engine->script({ text => 'Hel' }, 0, { text => "lo \x{263a}" }, { text => '<|im_end|>', @done });
$t->post_ok($url => $auth => json => { @ask })->status_is(200)
    ->json_is('/choices/0/message/content' => "Hello \x{263a}")->json_is('/choices/0/finish_reason' => 'stop')
    ->json_is('/usage/completion_tokens' => 3)->json_is('/usage/prompt_tokens_details/cached_tokens' => 15);
is($engine->{options}{max_tokens}, 100, 'the context is the default limit');
is($engine->{options}{top_k}, 20, 'default sampling');

sub stream {
    my (%body) = @_;
    $t->post_ok($url => $auth => json => { @ask, stream => \1, %body })->status_is(200)->content_type_like(qr/event-stream/);
    my @data = $t->tx->res->body =~ /^data: (.*)$/mg;
    is(pop @data, '[DONE]', 'the stream ends');
    return map { decode_json($_) } @data;
}
my @events = stream(stream_options => { include_usage => \1 });
is(join('', map { $_->{choices}[0]{delta}{content} // '' } @events), "Hello \x{263a}", 'streamed text');
is($events[0]{choices}[0]{delta}{role}, 'assistant', 'the role comes first');
cmp_ok(scalar @events, '>=', 4, 'in several pieces');
is($events[-1]{usage}{total_tokens}, 23, 'usage at the end');

$engine->script({ text => "Reading.\n\n<tool_call>\n<function=read>\n<parameter=path>\na\n</parameter>\n</func" }, { text => "tion>\n</tool_call>", @done });
@events = stream(@tool);
my ($call) = map { @{ $_->{choices}[0]{delta}{tool_calls} || [] } } @events;
is($call->{function}{name}, 'read', 'a streamed tool call');
is($call->{function}{arguments}, '{"path":"a"}', 'with arguments');
is($events[-1]{choices}[0]{finish_reason}, 'tool_calls', 'and its finish reason');
$t->post_ok($url => $auth => json => { @ask, @tool })->json_is('/choices/0/message/tool_calls/0/function/name' => 'read');
$t->post_ok($url => $auth => json => { @ask, @tool, tool_choice => 'none' })->status_is(200);
ok(!$engine->{options}{tools}, 'tools can be turned off');

$engine->script({ text => "Hmm.\n</think>\n\nYes.", @done });
$t->post_ok($url => $auth => json => { @ask, temperature => 0, stop => 'x', chat_template_kwargs => { enable_thinking => \1 } })
    ->json_is('/choices/0/message/reasoning_content' => 'Hmm.')->json_is('/choices/0/message/content' => 'Yes.');
is($engine->{options}{top_k}, 1, 'temperature 0 always takes the most likely token');
is_deeply($engine->{options}{stop}, ['x'], 'one stop string');

$t->post_ok($url => $auth => json => { messages => [
    { role => 'system', content => 'A' }, { role => 'developer', content => [ { type => 'text', text => 'B' } ] },
    { role => 'user', content => 'Hi' }, { role => 'system', content => 'C' },
] })->status_is(200);
is_deeply($engine->{messages}, [ { role => 'system', content => "A\n\nB" }, { role => 'user', content => 'Hi' }, { role => 'user', content => 'C' } ],
    'system messages are arranged for the template');

$t->post_ok($url => $auth => json => {})->status_is(400);
$t->post_ok($url => $auth => 'not JSON')->status_is(400);
$t->post_ok($url => $auth => json => { @ask, n => 2 })->status_is(400);
$engine->script({ @done, finish_reason => 'error', error => 'EDGELLM_INPUT_TOO_LONG: input length 200' });
$t->post_ok($url => $auth => json => { @ask, stream => \1 })->status_is(400)->json_is('/error/code' => 'context_length_exceeded');
$engine->script({ @done, finish_reason => 'error', error => 'out of memory' });
$t->post_ok($url => $auth => json => { @ask })->status_is(500);
{
    local $engine->{refuse} = "Busy: the queue is full at x line 1.\n";
    $t->post_ok($url => $auth => json => { @ask })->status_is(429)->header_is('Retry-After' => 5)->json_is('/error/message' => 'the queue is full');
}
is_deeply($engine->{cancelled}, [], 'nothing that finished was cancelled');

# A client that goes away
$engine->script({ text => 'one' }, (0) x 10_000);
my $id = $engine->{next};
my $client = Mojo::UserAgent->new(ioloop => Mojo::IOLoop->singleton, request_timeout => 0.3);
$client->server->app($app);
$client->post($url => $auth => json => { @ask, stream => \1 } => sub { });
my $limit = Mojo::IOLoop->timer(5 => sub { Mojo::IOLoop->stop });
my $watch = Mojo::IOLoop->recurring(0.05 => sub { Mojo::IOLoop->stop if @{ $engine->{cancelled} } });
Mojo::IOLoop->start;
Mojo::IOLoop->remove($_) for $limit, $watch;
is_deeply($engine->{cancelled}, [$id], 'the request of a client that went away is stopped');

done_testing;
