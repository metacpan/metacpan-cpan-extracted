use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib", $FindBin::Bin;
use Test::More;
use Spec04Support;
use Praxo::Contract04::Config ();
use Praxo::Adapters::MCP ();
use Praxo::Adapters::MCPHTTP ();
use Spec04Stdio ();

my $base = fixture('contract-0.4.0/configuration.json')->{document};
my $host_options = {installed_contract => '0.4.0', cleanup_timeout => 1};
sub host {
    return { model => sub { Praxo::Agent::StaticModel->new('done') },
        policy => sub { sub { Praxo::Models::decision(allowed => 1) } },
        supports_capability => sub {1}, supports_extension => sub {1},
        extension => sub {}, mcp_server => sub {
            {id => $_[0], binding => $_[1], capabilities => ['tools.list', 'tools.call']}
        } };
}
{
    my (@opened, @closed);
    my $doc = clone($base);
    $doc->{mcpServers} = [map { {id => "$_.v1", binding => "mcp.$_.v1", transport => 'host-bound'} } qw(first second borrowed)];
    $doc->{extensions} = [{id => 'test.activation.v1'}];
    my $b = host();
    $b->{mcp_server} = sub {
        my ($id, $binding) = @_;
        return {id => $id, binding => $binding, owned => $id ne 'borrowed.v1',
            open => sub {push @opened, $id; return $id},
            close => sub {push @closed, $_[0]; die 'cleanup failed'} };
    };
    $b->{extension} = sub { die 'primary activation' };
    my $assembly = eval { Praxo::Contract04::Config::load(Praxo::Json::stringify($doc), $b, $host_options) };
    ok(!$assembly, 'activation failure publishes no assembly');
    is($@->{diagnostics}[0]{code}, 'CONFIG_EXTENSION_UNRESOLVED', 'cleanup does not mask activation error');
    is_deeply(\@opened, ['first.v1','second.v1','borrowed.v1'], 'all transports open after preflight');
    is_deeply(\@closed, ['second.v1','first.v1'], 'reverse owned cleanup once; borrowed untouched');
    @opened = (); @closed = ();
    $b->{plan_extension} = sub { die 'plan rejected' };
    ok(!eval { Praxo::Contract04::Config::load(Praxo::Json::stringify($doc), $b, $host_options) }, 'extension preflight fails');
    is(scalar(@opened), 0, 'extension preflight opens zero transports');
    delete $b->{plan_extension};
    $b->{supports_capability} = sub {0};
    ok(!eval { Praxo::Contract04::Config::load(Praxo::Json::stringify($doc), $b, $host_options) }, 'capability preflight fails');
    is(scalar(@opened), 0, 'capability preflight opens zero transports');
}
{
    my $b = host();
    my $close = 0;
    my $assembly;
    my $model = Spec04Support::Model->new([{content => 'done'}]);
    $b->{model} = sub { bless {model => $model, release => sub {
        $assembly->release;
        is($close, 0, 'active run pin defers transport teardown');
    }}, 'ReleaseDuringRun' };
    $b->{mcp_server} = sub { {id => $_[0], binding => $_[1], capabilities => ['tools.list','tools.call'],
        owned => 1, open => sub {1}, close => sub {$close++}} };
    $assembly = Praxo::Contract04::Config::load(Praxo::Json::stringify($base), $b, $host_options);
    ok($assembly->revision > 0, 'assembly has revision');
    is($assembly->run(session(), 'go')->{output}, 'done', 'pinned run survives release');
    is($close, 1, 'released pinned transport closes after run');
    $assembly->release;
    is($close, 1, 'release idempotent');
    ok(!eval {$assembly->run(session(), 'go')}, 'released assembly rejects new run');
}
{
    my $b = host();
    my $a;
    $b->{mcp_server} = sub { {id => $_[0], binding => $_[1], capabilities => ['tools.list','tools.call'],
        owned => 1, close => sub {sleep 5}} };
    $a = Praxo::Contract04::Config::load(Praxo::Json::stringify($base), $b, $host_options);
    my $start = time;
    $a->release;
    ok(time - $start < 4, 'cleanup bounded by alarm deadline');
    is_deeply($a->cleanup_errors, ['CONFIG_CLEANUP_FAILED'], 'cleanup error retained separately');
}
my $transport_mode = $ARGV[0] // '';
if ($transport_mode) {
    my ($python, $server_script, $url) = @ARGV[1..3];
    for my $mode (qw(allow deny rollback)) {
        my ($transport, $client);
        my $opens = 0;
        my $doc = clone($base);
        $doc->{agent}{tools} = [{name => 'echo', binding => 'tool.echo.v1'}];
        $doc->{agent}{governance}{toolScope} = {mode => 'all-registered'};
        $doc->{extensions} = [{id => 'test.activation.v1'}] if $mode eq 'rollback';
        my $b = host();
        $b->{model} = sub { Spec04Support::Model->new([
            {toolCalls => [{id => 'c1', name => 'echo', arguments => {text => 'hello'}}]},
            {content => 'done'}]) };
        $b->{tool} = sub {Praxo::Agent::FuncTool->new('echo', 'remote echo', sub {$client->call_tool('echo', $_[0])})};
        $b->{policy} = sub {sub {Praxo::Models::decision(
            allowed => !($mode eq 'deny' && $_[0]{kind} eq 'tool.invoke'))}};
        $b->{mcp_server} = sub { {id => $_[0], binding => $_[1], capabilities => ['tools.list','tools.call'],
            owned => 1, open => sub {
                $opens++;
                $transport = $transport_mode eq 'stdio'
                    ? Spec04Stdio->new($python, $server_script)
                    : Praxo::Adapters::MCPHTTP->new(endpoint => $url, timeout => 3);
                $client = Praxo::Adapters::MCP->new(transport => $transport);
                $client->start;
                is(scalar(@{ $client->list_tools }), 4, "$transport_mode $mode real discovery");
                return $client;
            }, close => sub { $_[0]->close } } };
        $b->{extension} = sub { die 'post-open activation failure' } if $mode eq 'rollback';
        my $a = eval { Praxo::Contract04::Config::load(Praxo::Json::stringify($doc), $b, $host_options) };
        is($opens, 1, "$transport_mode $mode owned transport opened");
        if ($mode eq 'rollback') {
            ok(!$a, "$transport_mode failed activation no assembly");
        } else {
            my $result = eval {$a->run(session(), 'go')};
            is($result ? 1 : 0, $mode eq 'allow' ? 1 : 0, "$transport_mode $mode public Agent outcome");
            $a->release;
            $a->release;
        }
        ok($transport->{closed}, "$transport_mode $mode transport closed");
        ok($transport->{reaped}, "$transport_mode $mode child reaped") if $transport_mode eq 'stdio';
    }
}
done_testing;

package ReleaseDuringRun;
sub generate {
    my ($self, @args) = @_;
    $self->{release}->();
    return $self->{model}->generate(@args);
}
