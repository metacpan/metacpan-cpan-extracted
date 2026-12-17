#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp qw(read_file write_file);
use Digest::SHA ();
use JSON;
use Monitoring::Sneck::DangerNoodle::Agent;
use System::Tasks::Confirm;

# Stands in for a Mojo::Message::Response.
{
    package FakeResponse;

    sub new {
        my ( $class, %opts ) = @_;
        return bless {%opts}, $class;
    }
    sub is_success { return $_[0]{code} == 200 }
    sub code       { return $_[0]{code} }
    sub json       { return $_[0]{json} }
    sub message    { return 'Fake' }
    sub body       { return $_[0]{body} // '' }

    sub save_to {
        my ( $self, $path ) = @_;
        File::Slurp::write_file( $path, { binmode => ':raw' }, $self->{body} );
        return $self;
    }
}

my $base = tempdir( CLEANUP => 1 );
Monitoring::Sneck::DangerNoodle::Agent::save_state(
    "$base/agent.json",
    {
        endpoint => 'https://dn.example.org',
        slug     => 'www',
        group    => 'web',
        instance => 'web-01',
        api_key  => 'k' x 40,
    }
);
my $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );

ok( !Monitoring::Sneck::DangerNoodle::Agent::fatpacked(),
    'not fatpacked when run from lib' );
is( $agent->build_sha256, undef, 'so no build hash' );
ok( ( grep { $_ eq 'agent_update' } @Monitoring::Sneck::DangerNoodle::Agent::JOB_TYPES ),
    'agent_update is a job type' );

# What _request_with_keys is asked, and what it gives back, by path.
my @requested;
my %responses;
no warnings 'redefine';
*Monitoring::Sneck::DangerNoodle::Agent::_request_with_keys = sub {
    my ( $self, %opts ) = @_;
    push( @requested, {%opts} );
    my $response = $responses{ $opts{path} };
    die("request to $opts{path} failed: refused\n") if !defined($response);
    return $response;
};
use warnings 'redefine';

# the self test
{
    $responses{'/api/v1/ping'} = FakeResponse->new( code => 200, json => { ok => 1, full_name => 'www:web:web-01' } );
    my $lines = $agent->selftest;
    is( $lines->[0], 'ping ok, as www:web:web-01', 'selftest pings' );
    like( $lines->[1], qr/\Abasic inventory ok, \d+ interfaces, \d+ addresses\z/, 'and collects a basic inventory' );
    ok( $requested[-1]{old_key_only}, 'with the old key only, so the state is not changed' );

    $responses{'/api/v1/ping'} = FakeResponse->new( code => 401, json => { error => 'bad key' } );
    ok( !eval { $agent->selftest; 1 }, 'selftest dies when the ping is refused' );
    like( $EVAL_ERROR, qr/\Aping failed: /, 'saying the ping failed' );

    delete( $responses{'/api/v1/ping'} );
    ok( !eval { $agent->selftest; 1 }, 'selftest dies when the endpoint can not be reached' );
}

# A fake agent, which only does a self test, as the script given.
my $programs = tempdir( CLEANUP => 1 );
my $program  = "$programs/agent_dangernoodle";
my $old      = "#!$EXECUTABLE_NAME\nprint qq{old\\n};\n";
my $new_ok   = "#!$EXECUTABLE_NAME\nprint qq{selftest ok\\n};\nexit 0;\n";
write_file( $program, $old );
chmod( 0755, $program );
$agent->{program} = $program;

# Runs a agent_update task handing out content, as the server would.
my $task_id = 0;
my $update  = sub {
    my ( $content, %details ) = @_;
    $task_id++;
    my $sha256 = Digest::SHA::sha256_hex($content);
    $responses{ '/api/v1/agent_build/' . $sha256 } = FakeResponse->new( code => 200, body => $content );
    my $output_dir = tempdir( CLEANUP => 1 );
    my $updated    = $agent->update_agent(
        task => {
            id          => $task_id,
            job_type    => 'agent_update',
            job_details => {
                sha256           => $sha256,
                bytes            => length($content),
                confirm          => 10,
                include_unpacked => JSON::true(),
                %details
            }
        },
        output_dir => $output_dir,
    );
    foreach my $stream (qw(stdout stderr combined)) {
        $updated->{$stream} = read_file( "$output_dir/$stream", binmode => ':raw' );
    }
    return $updated;
};

my $updated = $update->( $new_ok, include_unpacked => JSON::false() );
is( $updated->{result}{state}, 'errored', 'not fatpacked, without include_unpacked, refused' );
like( $updated->{stderr}, qr/not running as a fatpacked file/, 'saying why' );
is( read_file($program), $old, 'and the agent left alone' );

$updated = $update->( "#!$EXECUTABLE_NAME\nprint STDERR qq{oops\\n};\nexit 0;\n" );
is( $updated->{result}{state}, 'failed', 'a self test printing to stderr fails' );
like( $updated->{stderr}, qr/oops\n.*it printed to stderr/s, 'with its stderr' );
is( read_file($program), $old, 'and the agent left alone' );

$updated = $update->( "#!$EXECUTABLE_NAME\nprint qq{nope\\n};\nexit 3;\n" );
is( $updated->{result}{state}, 'failed', 'a self test exiting non-zero fails' );
is( $updated->{result}{exit},  3,        'with its exit code' );
like( $updated->{stdout}, qr/nope/, 'and its stdout' );

$updated = $update->( "#!$EXECUTABLE_NAME\nsleep 30;\n", confirm => 1 );
is( $updated->{result}{state}, 'failed', 'a self test running past the window fails' );
like( $updated->{stderr}, qr/did not exit within 1 seconds/, 'saying so' );

$updated = $update->( $new_ok, bytes => 5 );
is( $updated->{result}{state}, 'errored', 'a build of the wrong size refused' );
like( $updated->{stderr}, qr/bytes, not 5/, 'saying so' );

$updated = $update->( $new_ok, sha256 => 'a' x 64 );
is( $updated->{result}{state}, 'errored', 'a build that can not be fetched refused' );
like( $updated->{stderr}, qr/request to \/api\/v1\/agent_build\/a{64} failed/, 'saying so' );

my @left = grep { /\.new-/ } glob("$programs/.*");
is_deeply( \@left, [], 'no temp files left behind' );

$updated = $update->($new_ok);
is( $updated->{result}{state}, 'ok', 'a build passing its self test is put in place' );
ok( $updated->{replaced}, 'saying it was replaced' );
like( $updated->{stdout}, qr/selftest ok\nreplaced \Q$program\E with build/, 'with the self test output' );
is( read_file($program), $new_ok, 'the agent is the new one' );
ok( -x $program, 'and executable' );
is( $requested[-1]{method}, 'get', 'fetched with a GET' );

my $record_file = "$base/rollback/$task_id.json";
my $store       = System::Tasks::Confirm->load($record_file);
ok( $store->restart, 'the rollback record restarts the agent' );
ok( $store->deadline > time, 'and its window has started' );

# The new agent can not reach the server in time, so puts the old one back.
my $record = decode_json( read_file($record_file) );
$record->{deadline} = time - 1;
write_file( $record_file, encode_json($record) );
$agent->{stop} = 0;
is( $agent->recover_rollbacks, 1, 'past the window, it rolls back' );
is( read_file($program), $old, 'the old agent is put back' );
ok( $agent->{stop}, 'and the agent stops, for init to start the old one' );
ok( !-e $record_file, 'the record is gone' );
is( $agent->once, 0, 'once does nothing after that' );

# Already on the build.
$agent->{stop}         = 0;
$agent->{build_sha256} = Digest::SHA::sha256_hex($new_ok);
$updated               = $update->($new_ok);
is( $updated->{result}{state}, 'ok', 'already running the build is ok' );
ok( !$updated->{replaced}, 'changing nothing' );
like( $updated->{stdout}, qr/already running build/, 'saying so' );

done_testing;
