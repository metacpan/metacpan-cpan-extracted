#!/usr/bin/env perl
# ABSTRACT: async subs must not require a module in their own frame while a coderef @INC hook is installed
use strict; use warnings;
use Test2::Bundle::More;
use File::Temp ();

BEGIN {
  eval { require Future::AsyncAwait; 1 }
    or plan skip_all => 'Requires Future::AsyncAwait';
}

# Future::AsyncAwait (0.71 on perl 5.38+) cannot suspend an async sub whose own
# frame still holds the `local $INC` that perl pushes while a coderef @INC hook
# runs: a first-time `require` in the async sub's body followed by an await on
# a pending future aborts the process with
#   Future::AsyncAwait panic: ... SAVEt_SV with gv != PL_errgv ($main::INC)
# The abort is a SIGABRT, not a die, so the scenario runs in a child perl: a
# regression shows up here as a failed assertion instead of taking this test
# file down with it. The child uses a pass-through hook, standing in for PAR,
# lib::relative-style loaders or a test blocker. (karr k193)

# poll_metrics_f is not covered: it loads nothing lazily (HTTP::Request is
# loaded with the role, and by LWP long before), so it has no first-time
# require to trip over.

note( 'perl < 5.38 does not localize $INC around @INC hook calls: the panic '
    . 'condition is not reachable here, this run only checks the call itself' )
  if $] < 5.038;

my @inc = map { "-I$_" } grep { !ref } @INC;

# The child preamble loads no HTTP module. PendingClient is an injected HTTP
# client whose requests stay pending until the child script completes them;
# PendingHost is a bare plugin host that carries it, standing in for a host
# from another distribution. A Langertha engine as host would hide a lazy load
# in a plugin: its Role::HTTP loads HTTP::Request with the engine. (karr k438)
sub run_child {
  my ($code) = @_;
  my $preamble = <<'PERL';
BEGIN { unshift @INC, sub { return } }
use strict; use warnings;
$| = 1;   # keep output that precedes an abort
use Future;
{
  package PendingClient;
  sub new { bless { pending => [] }, shift }
  sub do_request {
    my ($self, %args) = @_;
    my $future = Future->new;
    push @{ $self->{pending} }, [ $future, $args{request} ];
    return $future;
  }
}
{
  package PendingHost;
  sub new { my ($class, $client) = @_; bless { client => $client }, $class }
  sub _async_http { $_[0]{client} }
  sub _async_do_request_f { my ($self, %args) = @_; $self->{client}->do_request(%args) }
}
my $client = PendingClient->new;
PERL
  # The child code goes through a file, not -e: on Windows perl builds the
  # child's command line without escaping the double quotes inside an
  # argument, so the -e program arrived cut short and printed nothing.
  my $script = File::Temp->new( SUFFIX => '.pl' );
  print {$script} $preamble . $code;
  close $script or die "cannot write child script: $!";
  open my $out, '-|', $^X, @inc, $script->filename
    or die "cannot run child perl: $!";
  my @lines = <$out>;
  close $out;
  chomp @lines;
  return ( $?, { map { split /=/, $_, 2 } grep { /=/ } @lines } );
}

subtest 'export_otlp_f loads OTLP lazily, then suspends on a pending request' => sub {
  my ( $status, $seen ) = run_child(<<'PERL');
use HTTP::Response;
require Langertha::Engine::vLLM;
my $engine = Langertha::Engine::vLLM->new(
  url         => 'http://test.invalid:8000/v1',
  model       => 'Qwen/Qwen2.5-7B-Instruct',
  _async_http => $client,
);
print "preloaded=", ( $INC{'Langertha/Runtime/Metrics/OTLP.pm'} ? 1 : 0 ), "\n";
my $future = $engine->export_otlp_f( [], endpoint => 'http://test.invalid:4318/v1/metrics' );
print "pending=", ( $future->is_ready ? 0 : 1 ), "\n";
my ( $request_future, $request ) = @{ $client->{pending}[0] };
print "method=", $request->method, "\n";
$request_future->done( HTTP::Response->new( 200, 'OK' ) );
print "code=", $future->get->code, "\n";
PERL
  is( $seen->{preloaded}, 0,
    'OTLP was not loaded before the call (the require really is first-time)' );
  is( $status & 127, 0, 'child perl was not killed by a signal (no Future::AsyncAwait panic)' );
  is( $status >> 8, 0, 'child perl exited cleanly' );
  is( $seen->{pending}, 1, 'export_otlp_f suspended on the pending request future' );
  is( $seen->{method}, 'POST', 'the OTLP POST reached the injected client' );
  is( $seen->{code}, 200, 'export_otlp_f resolved with the response once the request completed' );
};

# Plugin::OTel's _send_chunks_f loaded HTTP::Request inside its loop body,
# right before awaiting the send: the first flush_f on a host that had not
# loaded HTTP::Request aborted the process. (karr k438)
subtest 'Plugin::OTel flush_f on a host without HTTP modules suspends on a pending request' => sub {
  my ( $status, $seen ) = run_child(<<'PERL');
print "before=", ( $INC{'HTTP/Request.pm'} ? 1 : 0 ), "\n";
delete @ENV{ grep { /\A OTEL_ /x } keys %ENV };
require Langertha::Plugin::OTel;
my $host = PendingHost->new($client);
my $otel = Langertha::Plugin::OTel->new(
  host     => $host,
  endpoint => 'http://test.invalid:4318/v1/traces',
);
$otel->_batch( [ {
  trace_id => '1' x 32, span_id => '2' x 16, name => 'chat test',
  kind     => 'client', start => 1, end => 2,
} ] );
my $future = $otel->flush_f;
print "pending=", ( $future->is_ready ? 0 : 1 ), "\n";
my ( $request_future, $request ) = @{ $client->{pending}[0] };
print "method=", $request->method, "\n";
print "uri=", $request->uri, "\n";
require HTTP::Response;
$request_future->done( HTTP::Response->new( 200, 'OK', [], '{}' ) );
my @responses = $future->get;
print "code=", $responses[-1]->code, "\n";
PERL
  is( $seen->{before}, 0,
    'nothing had loaded HTTP::Request before the plugin (the host hides no lazy load)' );
  is( $status & 127, 0, 'child perl was not killed by a signal (no Future::AsyncAwait panic)' );
  is( $status >> 8, 0, 'child perl exited cleanly' );
  is( $seen->{pending}, 1, 'flush_f suspended on the pending request future' );
  is( $seen->{method}, 'POST', 'the OTLP POST reached the host client' );
  is( $seen->{uri}, 'http://test.invalid:4318/v1/traces', 'to the configured endpoint' );
  is( $seen->{code}, 200, 'flush_f resolved with the response once the request completed' );
};

# The Langfuse transport (Role::Langfuse, shared by Plugin::Langfuse and
# Plugin::OTel) loaded HTTP::Request, LWP::UserAgent and HTTP::Response lazily
# too, but in plain subs: their local $INC unwinds when the sub returns, before
# the await, so this path never aborted. It guards against a lazy load moving
# into _langfuse_send_chunks_f's own frame. (karr k438)
subtest 'Plugin::Langfuse flush_f on a host without HTTP modules suspends on a pending request' => sub {
  my ( $status, $seen ) = run_child(<<'PERL');
print "before=", ( $INC{'HTTP/Request.pm'} ? 1 : 0 ), "\n";
require Langertha::Plugin::Langfuse;
my $host = PendingHost->new($client);
my $langfuse = Langertha::Plugin::Langfuse->new(
  host       => $host,
  public_key => 'pk-test',
  secret_key => 'sk-test',
  url        => 'http://test.invalid:3000',
);
$langfuse->_batch( [ { id => 'event-1', type => 'trace-create', body => { id => 'trace-1' } } ] );
my $future = $langfuse->flush_f;
print "pending=", ( $future->is_ready ? 0 : 1 ), "\n";
my ( $request_future, $request ) = @{ $client->{pending}[0] };
print "method=", $request->method, "\n";
print "uri=", $request->uri, "\n";
require HTTP::Response;
$request_future->done( HTTP::Response->new( 200, 'OK', [], '{}' ) );
my @responses = $future->get;
print "code=", $responses[-1]->code, "\n";
PERL
  is( $seen->{before}, 0,
    'nothing had loaded HTTP::Request before the plugin (the host hides no lazy load)' );
  is( $status & 127, 0, 'child perl was not killed by a signal (no Future::AsyncAwait panic)' );
  is( $status >> 8, 0, 'child perl exited cleanly' );
  is( $seen->{pending}, 1, 'flush_f suspended on the pending request future' );
  is( $seen->{method}, 'POST', 'the ingestion POST reached the host client' );
  is( $seen->{uri}, 'http://test.invalid:3000/api/public/ingestion', 'to the ingestion endpoint' );
  is( $seen->{code}, 200, 'flush_f resolved with the response once the request completed' );
};

done_testing;
