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

# Item 80, AC5, AC6 and AC7: the command stream, producer sharing, and
# the idle rule. The dotted command is a fixture skill command, placed
# through the product's own skill layout (a skill directory with an
# executable under cli/), so the stream runs a real registered dotted
# command: wsfixture.lines, which echoes its arguments and then prints
# thirty numbered lines over about six seconds. The file also pins the
# short subscription form Michael added on 8 Dec 2026:
# ws:cmd@<dotted.command>?<args>, identical in identity and stream to
# the full form with the name equal to the command.
#
# Item 87 re-pin: producer frames travel inside the frame envelope, so
# the stream assertions below read the payload of the envelope carrying
# the producer's identity (the subscription string form); a frame that
# is not such an envelope maps to a sentinel and fails by name. The
# envelope carries the producer's identity, so a subscriber who joined
# through the explicit form still receives envelopes under the identity
# the producer was created with.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

# The two parts of a frame envelope, or the sentinel pair.
sub envelope_parts {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( undef, '__NOT_AN_ENVELOPE__' )
      if !$env || ref $env ne 'HASH' || !exists $env->{identity};
    return ( $env->{identity},
        defined $env->{payload} && !ref $env->{payload} ? $env->{payload} : '__NOT_A_TEXT_PAYLOAD__' );
}

# The payloads of the envelopes for one identity, in arrival order.
# A frame that is not an envelope for that identity becomes the
# sentinel string, so shape assertions fail on it by name.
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

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

# The fixture skill command.
{
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, 'lines' );
    open my $fh, '>', $script or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\n";
    print {$fh} "use strict; use warnings;\n";
    print {$fh} "print 'pid ', \$\$, \"\\n\";\n";
    print {$fh} "print 'args: ', join( ' ', \@ARGV ), \"\\n\";\n";
    print {$fh} "for my \$i ( 1 .. 30 ) { print \"line \$i\\n\"; select( undef, undef, undef, 0.2 ); }\n";
    close $fh;
    chmod 0755, $script;
}

# A command subscription requires the helper-login session on every
# bind (Michael's part B ruling on Hugo's F1, 8 Dec 2026), so the
# fixture carries a real helper session, created through the product's
# own Auth and SessionStore and presented as the dashboard_session
# cookie, and every subscription below presents it. The gate itself is
# pinned in t/1051; this file's ACs are about the stream, the sharing
# and the idle rule, all of which sit behind the gate.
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

# The server is built with a two-second idle window through the module's
# own configuration seam (the constructor argument here), so AC7 proves
# the 30-second rule's shape in seconds.
my $server = $LOADED
  ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 )
  : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'the WebSocket server starts' );
}

my $SUB_A = 'ws:cmd:demo:wsfixture.lines?alpha beta';
my $SUB_B = 'ws:cmd:demo:wsfixture.lines?gamma';

sub _subscribe {
    my ($subscription) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
    return undef if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, $subscription );
    return $sock;
}

SKIP: {
    skip 'server did not start', 16 if !$started;

    # AC5: the command runs once, arguments forwarded, output streamed.
    my $a1 = _subscribe($SUB_A);
    ok( $a1, 'the first subscriber connects' );
    my @first = payloads_of( $SUB_A, Local::WebSocketProbe::ws_collect_text( $a1, 1.2 ) );
    ok( ( grep { $_ eq 'args: alpha beta' } @first ),
        'the command receives the forwarded arguments' )
      or diag 'received: ' . join( ' | ', @first );
    ok( ( grep { /^line \d+$/ } @first ), 'the command output streams as lines' );
    is( $server->producer_count($SUB_A), 1, 'exactly one producer runs for the identity' );

    # AC5: malformed subscriptions are refused by name. Item 87
    # shapes: a frame that is not a subscription at all draws the
    # protocol error (the t/1067 shape); a subscription-shaped frame
    # that fails draws a refusal envelope naming the identity as
    # sent, its payload naming the cause.
    for my $case (
        [ 'hello',           'protocol', qr/^Protocol error:/, 'a string with no ws scheme' ],
        [ 'ws:cmd:onlyname', 'envelope', qr/refus|malformed|invalid/i, 'a cmd subscription with no command' ],
        [ 'ws:bogus:thing',  'envelope', qr/refus|malformed|unknown/i, 'an unknown subscription kind' ],
      )
    {
        my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
        Local::WebSocketProbe::ws_send_text( $sock, $case->[0] );
        my ( undef, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 5 );
        if ( $case->[1] eq 'protocol' ) {
            like( $payload // '', $case->[2], "unsupported frame answered: $case->[3]" );
        }
        else {
            my ( $identity, $cause ) = envelope_parts($payload);
            ok( ( $identity // '' ) eq $case->[0] && $cause =~ $case->[2],
                "malformed subscription refused in an envelope naming it: $case->[3]" );
        }
        close $sock;
    }

    # AC6: a second subscriber on the same identity joins the same
    # stream; no second producer starts.
    my $a2 = _subscribe($SUB_A);
    ok( $a2, 'the second subscriber connects' );
    is( $server->producer_count($SUB_A), 1, 'the shared identity still has exactly one producer' );
    my @from_first  = payloads_of( $SUB_A, Local::WebSocketProbe::ws_collect_text( $a1, 1.0 ) );
    my @from_second = payloads_of( $SUB_A, Local::WebSocketProbe::ws_collect_text( $a2, 1.0 ) );
    my %second_lines = map { $_ => 1 } grep { /^line \d+$/ } @from_second;
    ok( ( grep { $second_lines{$_} } grep { /^line \d+$/ } @from_first ),
        'both subscribers receive the same stream lines' );

    # AC6: a different identity runs its own producer independently.
    my $b1 = _subscribe($SUB_B);
    my @b_first = payloads_of( $SUB_B, Local::WebSocketProbe::ws_collect_text( $b1, 1.0 ) );
    ok( ( grep { $_ eq 'args: gamma' } @b_first ), 'the second identity runs its own command' );
    is( $server->producer_count, 2, 'two identities run two producers' );

    # AC7, the command case (Michael's ruling, 8 Dec 2026): when the
    # last listener of a command identity has been gone for longer than
    # the idle window, the running command is terminated as well as the
    # connection closed, and the identity is freed. Proven on a fresh
    # identity whose command is still young: the subscriber reads the
    # command's own pid line, leaves, and after the window the producer
    # is gone from the registry and the pid itself is dead - the process
    # was terminated, not merely forgotten.
    close $a1;
    close $a2;
    my $SUB_C = 'ws:cmd:demo:wsfixture.lines?delta';
    my $c1 = _subscribe($SUB_C);
    my @c_first = payloads_of( $SUB_C, Local::WebSocketProbe::ws_collect_text( $c1, 1.2 ) );
    my ($cmd_pid) = map { /^pid (\d+)$/ ? $1 : () } @c_first;
    ok( $cmd_pid, 'the command stream names its process pid' )
      or diag 'received: ' . join( ' | ', @c_first );
    close $c1;
    my $freed = 0;
    for ( 1 .. 20 ) {
        Time::HiRes::sleep(0.5);
        if ( $server->producer_count($SUB_C) == 0 ) { $freed = 1; last; }
    }
    ok( $freed, 'after the idle window the command producer is terminated and the identity freed' );
    ok( $cmd_pid && !kill( 0, $cmd_pid ), 'the command process itself is terminated, not just unregistered' );

    # AC7: a later subscriber starts a fresh producer, recognisable by
    # the command starting over from its first line.
    my $a3 = _subscribe($SUB_C);
    my @fresh = payloads_of( $SUB_C, Local::WebSocketProbe::ws_collect_text( $a3, 1.2 ) );
    ok( ( grep { $_ eq 'line 1' } @fresh ), 'a later subscriber starts a fresh producer' )
      or diag 'received: ' . join( ' | ', @fresh );
    close $a3 if $a3;
    close $b1 if $b1;
}

# The short form (Michael's grammar addition, 8 Dec 2026):
# ws:cmd@<dotted.command>?<args> is exactly
# ws:cmd:<dotted.command>:<dotted.command>?<args> - the command itself
# serves as the name, and both forms are one subscription with one
# identity and one stream. Pinned on a dedicated server so the producer
# totals are exact: the short form runs the command with its arguments
# forwarded; the explicit form on the same command and arguments joins
# the same producer; the short form with different arguments is a
# different identity with its own producer.
{
    my $port2 = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port2 } );
    my $server2 = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
    my $started2 = $server2 && eval { $server2->start; 1 };
    SKIP: {
        skip 'this perl is built without interpreter threads', 1
          if !$Config::Config{useithreads};
        ok( $started2, 'the grammar server starts' );
    }

    my $subscribe2 = sub {
        my ($subscription) = @_;
        my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port2, cookie => $COOKIE );
        return undef if !$sock;
        Local::WebSocketProbe::ws_send_text( $sock, $subscription );
        return $sock;
    };

    SKIP: {
        skip 'grammar server did not start', 6 if !$started2;
        my $short = $subscribe2->('ws:cmd@wsfixture.lines?zeta');
        my @short_first = payloads_of( 'ws:cmd@wsfixture.lines?zeta', Local::WebSocketProbe::ws_collect_text( $short, 1.2 ) );
        ok( ( grep { $_ eq 'args: zeta' } @short_first ),
            'the short form runs the command with its arguments forwarded' )
          or diag 'received: ' . join( ' | ', @short_first );
        is( $server2->producer_count, 1, 'the short form starts one producer' );

        my $explicit = $subscribe2->('ws:cmd:wsfixture.lines:wsfixture.lines?zeta');
        my @explicit_first = payloads_of( 'ws:cmd@wsfixture.lines?zeta', Local::WebSocketProbe::ws_collect_text( $explicit, 0.8 ) );
        is( $server2->producer_count, 1,
            'the explicit form with the name equal to the command shares the same identity (still one producer)' );
        my %explicit_lines = map { $_ => 1 } grep { /^line \d+$/ } @explicit_first;
        my @short_more = payloads_of( 'ws:cmd@wsfixture.lines?zeta', Local::WebSocketProbe::ws_collect_text( $short, 0.8 ) );
        ok( ( grep { $explicit_lines{$_} } grep { /^line \d+$/ } @short_more ),
            'both forms receive the same stream' );

        my $other = $subscribe2->('ws:cmd@wsfixture.lines?eta');
        my @other_first = payloads_of( 'ws:cmd@wsfixture.lines?eta', Local::WebSocketProbe::ws_collect_text( $other, 1.0 ) );
        is( $server2->producer_count, 2, 'the short form with different arguments is a different identity' );
        ok( ( grep { $_ eq 'args: eta' } @other_first ),
            'the different-arguments stream carries its own arguments' );
        close $short;
        close $explicit;
        close $other;
    }
    eval { $server2->stop } if $server2;
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
}

eval { $server->stop } if $server;
done_testing();

__END__

=head1 NAME

t/1046-websocket-command-sharing-idle.t - item 80 AC5, AC6 and AC7 pins: command streams, producer sharing, and the idle rule

=head1 PURPOSE

AC5 pins the command subscription (ws:cmd:<name>:<dotted.command>?<args>):
the dotted command runs once with the arguments forwarded and its output
streams to the subscriber, and malformed subscriptions are refused by name.
AC6 pins producer sharing: one producer per identity, a second subscriber
joining the same stream and receiving the same lines, and different
identities producing independently. AC7 pins the idle rule for the command
case, as Michael ruled it on 8 Dec 2026: when a command identity's last
listener has been gone for longer than the idle window (30 seconds in
production; two seconds here, set through the module's own configuration
seam, the constructor's idle_seconds), the running command is terminated
as well as the connection closed - proven by the command's own pid being
dead after the window, not merely by its absence from the registry - and
a later subscriber starts a fresh producer. The collector half of AC7
(the collector itself is never stopped) is pinned in t/1045. The short
form, ws:cmd@<dotted.command>?<args>, is pinned as exactly the full form
with the name equal to the command: same identity (one producer across
both forms on the same command and arguments), same stream, and a
different identity when the arguments differ.

=head1 WHY IT EXISTS

Sharing and idleness are where a fan-out server leaks: a producer per
subscriber doubles command executions and side effects, and a producer that
never dies holds its command, its file handles and its identity forever. The
pins count producers through the module's observability seam
(producer_count, total or per identity) rather than inferring them, because
the specification makes producer-per-identity observable from outside the
module exactly so this can be proven rather than assumed.

=head1 WHEN TO USE

Run it when subscription parsing, fan-out, the producer registry or the
idle reaper change. It is part of the item 80 TDD branch: at the branch
base the module does not exist and the server assertions fail for that
reason.

=head1 HOW TO USE

  prove -lv t/1046-websocket-command-sharing-idle.t

The fixture command is a real skill command: the pin places an executable
named lines under the wsfixture skill's cli directory, in the product's own
skill layout, so wsfixture.lines resolves the way any dotted skill command
does. The command echoes its arguments, then prints thirty numbered lines
over about six seconds - long enough to share, short enough to reap.

=head1 WHAT USES IT

The item 80 workflow: Ryan checks these pins, Robin implements against
them, and the Jenkins proof runs them on the Linux AMD64 leg.

=head1 EXAMPLES

Identity, for producer_count, is the full subscription string: the same
name with different arguments (ws:cmd:demo:wsfixture.lines?alpha beta
versus ?gamma) is a different identity with its own producer, as the
specification rules.

=head1 EXPECTED STATE

At the TDD branch base: the server assertions fail (the module is absent).
After the implementation: all pass, with producers reaped and the server
stopped by the file's own teardown.

=cut
