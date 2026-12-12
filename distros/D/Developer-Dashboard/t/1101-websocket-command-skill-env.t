use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use Test::More;
use Config ();
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

# Issue 280 pins: WebSocket command subscriptions omit the skill
# environment layers.
#
# A skill command started through a ws:cmd subscription must
# receive the same merged skill environment as the same command
# started through the normal dispatcher: the skill layers' env
# files, with the established precedence (home first, then skill
# root layers, then skill CLI layers, then deeper runtime layers -
# the order EnvLoader::load_skill_runtime_layers loads them, so a
# CLI layer value beats a skill root value for the same name). The
# overlay is scoped to the spawned child: the server process's own
# environment is unchanged, no environment value appears in the
# subscription identity or the status stream, and when the
# environment cannot be loaded the command is not spawned at all -
# the stream closes with a terminal error line naming that the
# skill environment could not be loaded, in general words only.
# Unsubscribe cleanup and identity framing are preservation cases.
#
# At master b1bc4c34 the WebSocket producer resolves only the
# command path and spawns with no environment, so the probe
# command prints PROBE=ABSENT through the subscription while the
# dispatcher prints PROBE=available; the environment cases below
# fail on exactly that, and the preservation cases pass.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

# The payloads of the envelopes for one identity, in arrival
# order. A frame that is not an envelope for that identity becomes
# the sentinel string, so shape assertions fail on it by name.
sub payloads_of {
    my ( $identity, @frames ) = @_;
    my @out;
    for my $frame (@frames) {
        my $env = eval { $JSON->decode($frame) };
        push @out,
          ( $env && ref $env eq 'HASH' && ( $env->{identity} // '' ) eq $identity
              && defined $env->{payload} && !ref $env->{payload} )
          ? $env->{payload}
          : '__NOT_AN_ENVELOPE__';
    }
    return @out;
}

sub write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} $content;
    close $fh or die "cannot close $path: $!";
    return $path;
}

sub probe_command {
    my ( $skill_dir, @extra_prints ) = @_;
    my $cli_dir = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, 'probe' );
    my $body   = "#!$^X\nuse strict; use warnings;\n";
    $body .= "print 'PROBE=', ( defined \$ENV{WEBSOCKET_ENV_PROBE} ? \$ENV{WEBSOCKET_ENV_PROBE} : 'ABSENT' ), \"\\n\";\n";
    $body .= $_ for @extra_prints;
    write_file( $script, $body );
    chmod 0755, $script;
    return $script;
}

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

# Fixture skills.
{
    # envprobe: the layer variable at the skill root, and the
    # precedence name set at both the skill root and the CLI
    # layer - the CLI layer loads later and wins on the normal
    # path.
    my $skill_dir = $paths->skill_root('envprobe');
    make_path($skill_dir);
    write_file( File::Spec->catfile( $skill_dir, '.env' ),
        "WEBSOCKET_ENV_PROBE=available\nWS_PRECEDENCE=skill-root\n" );
    probe_command( $skill_dir,
        "print 'PRECEDENCE=', ( defined \$ENV{WS_PRECEDENCE} ? \$ENV{WS_PRECEDENCE} : 'ABSENT' ), \"\\n\";\n" );
    write_file( File::Spec->catfile( $skill_dir, 'cli', '.env' ),
        "WS_PRECEDENCE=cli-layer\n" );
    my $long = File::Spec->catfile( $skill_dir, 'cli', 'long' );
    write_file( $long,
        "#!$^X\nuse strict; use warnings;\n\$| = 1;\nprint 'pid ', \$\$, \"\\n\";\nwhile (1) { print \"tick\\n\"; select( undef, undef, undef, 0.2 ); }\n" );
    chmod 0755, $long;

    # plainprobe: no environment layer at all - the scoping
    # witness. If a subscription ever leaked the envprobe overlay
    # into the server process, this command would see it.
    my $plain_dir = $paths->skill_root('plainprobe');
    make_path($plain_dir);
    probe_command($plain_dir);

    # badenv: its .env.pl dies carrying a secret marker. Loading
    # this skill's environment must fail, and the marker must
    # never reach a frame.
    my $bad_dir = $paths->skill_root('badenv');
    make_path($bad_dir);
    write_file( File::Spec->catfile( $bad_dir, '.env.pl' ),
        "die 'BADENV_SECRET_MARKER';\n" );
    probe_command($bad_dir);
}

# The control: the normal dispatcher's own answers, so the
# WebSocket expectations below are anchored to the established
# behaviour rather than to this file's reading of it.
my $control_probe;
my $control_precedence;
{
    require Developer::Dashboard::SkillDispatcher;
    my $dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $paths );
    my $result = $dispatcher->dispatch( 'envprobe', 'probe' );
    ($control_probe)      = $result->{stdout} =~ /^PROBE=(\S+)$/m;
    ($control_precedence) = $result->{stdout} =~ /^PRECEDENCE=(\S+)$/m;
}
is( $control_probe, 'available',
    'control: the normal dispatcher delivers the skill layer variable' );
is( $control_precedence, 'cli-layer',
    'control: the normal dispatcher resolves the two layers with the CLI layer winning' );

# The helper-login session every command subscription requires.
my $COOKIE;
{
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::SessionStore;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $store   = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session = $store->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

my $server = $LOADED
  ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 )
  : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'the WebSocket server starts' );
}

sub subscribe {
    my ($subscription) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
    return undef if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, $subscription );
    return $sock;
}

SKIP: {
    skip 'server did not start', 12 if !$started;

    # AC1, the core case: the layer variable reaches the command
    # through the subscription, as it does through the dispatcher.
    my $SUB_PROBE = 'ws:cmd@envprobe.probe';
    my $s1 = subscribe($SUB_PROBE);
    my @probe_frames = Local::WebSocketProbe::ws_collect_text( $s1, 3.0 );
    my @probe = payloads_of( $SUB_PROBE, @probe_frames );
    ok( ( grep { $_ eq 'PROBE=available' } @probe ),
        'the subscribed command sees the skill layer variable' )
      or diag 'received: ' . join( ' | ', @probe );
    ok( ( grep { $_ eq "PRECEDENCE=$control_precedence" } @probe ),
        'the subscribed command resolves the layer precedence exactly as the dispatcher does' )
      or diag 'received: ' . join( ' | ', @probe );

    # AC4 preservation: framing and identity routing unchanged -
    # every frame an envelope for the subscription identity, and
    # the established completion line closes the stream.
    ok( !( grep { $_ eq '__NOT_AN_ENVELOPE__' } @probe ),
        'every frame is an envelope carrying the subscription identity' );
    is( $probe[-1], "Command 'envprobe.probe' finished - stream ended",
        'the stream closes with the established completion line' );
    close $s1;

    # Scoping: the overlay belongs to the child only. A skill with
    # no layer, subscribed afterwards on the same server, must
    # still see the variable as absent, and this process's own
    # environment must not have gained it.
    my $SUB_PLAIN = 'ws:cmd@plainprobe.probe';
    my $s2 = subscribe($SUB_PLAIN);
    my @plain = payloads_of( $SUB_PLAIN,
        Local::WebSocketProbe::ws_collect_text( $s2, 3.0 ) );
    ok( ( grep { $_ eq 'PROBE=ABSENT' } @plain ),
        'a later subscription on a skill with no layer does not inherit the overlay' )
      or diag 'received: ' . join( ' | ', @plain );
    ok( !exists $ENV{WEBSOCKET_ENV_PROBE},
        'the server-side process environment is unchanged by the subscription' );
    close $s2;

    # AC2: the environment cannot be loaded, so the command is
    # not spawned; the stream closes with a terminal error line
    # naming the failure in general words, and no value from the
    # failing file reaches any frame.
    my $SUB_BAD = 'ws:cmd@badenv.probe';
    my $s3 = subscribe($SUB_BAD);
    my @bad = payloads_of( $SUB_BAD,
        Local::WebSocketProbe::ws_collect_text( $s3, 3.0 ) );
    ok( !( grep { /^PROBE=/ } @bad ),
        'when the skill environment cannot be loaded the command is not spawned' )
      or diag 'received: ' . join( ' | ', @bad );
    like( $bad[-1] // '', qr/skill environment could not be loaded/i,
        'the stream closes with a terminal line naming the environment load failure' )
      or diag 'received: ' . join( ' | ', @bad );
    ok( !( grep { /BADENV_SECRET_MARKER/ } @bad ),
        'no value from the failing environment file appears in any frame' );
    close $s3;

    # AC3 preservation: when the last listener leaves, the
    # producer is terminated after the idle window and the command
    # process itself is gone.
    my $SUB_LONG = 'ws:cmd@envprobe.long';
    my $s4 = subscribe($SUB_LONG);
    my @long_first = payloads_of( $SUB_LONG,
        Local::WebSocketProbe::ws_collect_text( $s4, 1.2 ) );
    my ($cmd_pid) = map { /^pid (\d+)$/ ? $1 : () } @long_first;
    ok( $cmd_pid, 'the long command names its process pid' )
      or diag 'received: ' . join( ' | ', @long_first );
    close $s4;
    my $freed = 0;
    for ( 1 .. 20 ) {
        Time::HiRes::sleep(0.5);
        if ( $server->producer_count($SUB_LONG) == 0 ) { $freed = 1; last; }
    }
    ok( $freed, 'after the last listener leaves, the producer is terminated and the identity freed' );
    ok( $cmd_pid && !kill( 0, $cmd_pid ), 'the command process itself is terminated, not just unregistered' );
}

$server->stop if $server && $server->can('stop');
done_testing();

__END__

=head1 NAME

t/1101-websocket-command-skill-env.t - pins for issue 280

=head1 PURPOSE

Pins that a WebSocket command subscription delivers the same
merged skill environment to the command as the normal dispatcher:
the layer variable visible, the layer precedence identical, the
overlay scoped to the child, an unloadable environment stopping
the spawn with a general terminal error line and no leaked
values, and unsubscribe cleanup and framing preserved.

=head1 WHY IT EXISTS

Issue 280: the WebSocket command producer resolved only the
command path and spawned the command with no environment, while
the normal dispatcher builds the skill environment and loads the
skill layers before running the same command. A command that
depends on skill-level configuration therefore worked through
the dispatcher and failed through a browser subscription.
Replication at master showed the subscribed command printing
PROBE=ABSENT and exiting 7 while the dispatched command printed
PROBE=available and exited 0, with the subscription transport,
allow-listing and completion framing all working - the only
difference was the invocation path.

=head1 WHEN TO USE

Run when changing the WebSocket command producer, the skill
environment loading, or the dispatcher's environment
construction: the producer spawn options, the EnvLoader layer
order, or the skill command resolution the producer draws on.

=head1 HOW TO USE

Run with prove as part of the suite. The file builds a fresh
dashboard home through the product's own init, lays down three
fixture skills (envprobe with root and CLI env layers,
plainprobe with none, badenv whose .env.pl dies), takes the
normal dispatcher's answers on the envprobe fixture as the
control, then runs a real WebSocket server with a two-second
idle window and subscribes to each command over a real socket
with the helper-login session the command gate requires.

=head1 WHAT USES IT

The test suite; the issue 280 fix verifies against it, and the
pin author's double-check of that fix is run from this file.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1101-websocket-command-skill-env.t

=cut
