use strict;
use warnings;
use utf8;

# Issue 272 part 2: the two producer output gaps, replicated by
# Nora on 11 Dec 2026 at master 52ffdbb6 (records:
# i272-part2-replication.md) and pinned here from Ryan's
# acceptance criteria.
#
# Gap (b), the unterminated tail: a producer's final output
# segment with no terminating newline is held in the producer's
# partial buffer and discarded when the record closes, so the
# subscriber never sees it. The criteria: on completion a held
# non-empty partial is delivered as a final line before the
# stream-ended frame; mid-run a partial is still held and a
# completed line is delivered once, joined, never duplicated;
# a producer exiting with no partial pending behaves exactly
# as today.
#
# Gap (a), the unreadable output file: when a command
# producer's output file can no longer be read after reading
# has begun, the poll returns silently and the stream closes
# as a normal clean end. The criteria: the failure surfaces as
# a warning on the serving loop's stderr at first detection,
# naming the producer identity and that its output can no
# longer be read; the subscriber gets an error indication and
# the stream does not close as a normal clean end; the
# producer record still completes. The not-yet-created window
# at a producer's start is not a failure: the line is drawn at
# content observed - a file a poll has read content from (or
# whose content a poll has seen) becoming unreadable is the
# failure; a file that disappears before any content was ever
# observed is not.
#
# The subscriber-facing error indication pinned here uses the
# protocol shape the client already understands: the closing
# line itself. Where the clean end reads "Command '<cmd>'
# finished - stream ended", a stream that lost output closes
# with "Command '<cmd>' finished - output could not be read,
# stream ended" as its final line, and the clean text never
# appears. (Surfaced as the design choice in the delivery
# note for Ryan's ruling.)

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use Test::More;
use Config ();
use Time::HiRes ();
use Local::WebSocketProbe;
use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
die "the WebSocket module did not load: $@" if !$LOADED;

my $WARNLOG = File::Spec->catfile( $home, 'warnings.log' );

sub _warn_tail {
    my ($offset) = @_;
    open my $fh, '<', $WARNLOG or return '';
    seek $fh, $offset, 0;
    local $/;
    my $text = <$fh>;
    close $fh;
    return $text // '';
}

sub _warn_size { return -s $WARNLOG // 0 }

{
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my %scripts = (
        tailend =>
"print \"line-one\\n\";\nprint \"line-two\\n\";\nprint \"tail-without-newline\";\nselect(undef,undef,undef,1);\n",
        midjoin =>
"print \"chunk-a \";\nselect(undef,undef,undef,2);\nprint \"chunk-b\\n\";\n",
        cleanlines =>
"print \"clean-1\\n\";\nprint \"clean-2\\n\";\n",
        longlines =>
"for my \$i (1..16) { print \"L\$i\\n\"; select(undef,undef,undef,0.5); }\n",
        slowstart =>
"select(undef,undef,undef,2);\nprint \"slow-1\\n\";\n",
        latewrite =>
"select(undef,undef,undef,2.5);\nprint \"late-1\\n\";\n",
        shrinkvictim =>
"for my \$i (1..8) { print \"S\$i\\n\"; select(undef,undef,undef,1.5); }\n",
    );
    for my $cmd ( keys %scripts ) {
        my $file = File::Spec->catfile( $cli_dir, $cmd );
        open my $fh, '>', $file or die "cannot write fixture command: $!";
        print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n";
        print {$fh} $scripts{$cmd};
        close $fh;
        chmod 0755, $file;
    }
}

sub _payloads {
    my ( $sock, $identity, $seconds ) = @_;
    my @texts = Local::WebSocketProbe::ws_collect_text( $sock, $seconds );
    my @out;
    for my $text (@texts) {
        my $env = eval { $JSON->decode($text) };
        next if !$env || ref $env ne 'HASH';
        next if ( $env->{identity} // '' ) ne $identity;
        push @out, $env->{payload};
    }
    return @out;
}

sub _status_row {
    my ( $stsock, $identity, $seconds ) = @_;
    my @rows = _payloads( $stsock, 'ws:cmd@d2.ws.status', $seconds // 1 );
    my ($mine) = grep { ref $_ eq 'HASH' && ( $_->{identity} // '' ) eq $identity } @rows;
    return $mine;
}

sub _start_server {
    plan skip_all => 'this perl is built without interpreter threads'
      if !$Config::Config{useithreads};
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths        => $paths,
        idle_seconds => 60,
    );
    $server->start;
    my ( $stsock, undef ) = Local::WebSocketProbe::ws_handshake( $port, host => '127.0.0.1' );
    Local::WebSocketProbe::ws_send_text( $stsock, 'ws:cmd@d2.ws.status' );
    return ( $server, $port, $stsock );
}

sub _subscribe {
    my ( $port, $identity ) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, host => '127.0.0.1' );
    Local::WebSocketProbe::ws_send_text( $sock, $identity );
    return $sock;
}

# Collect payloads in slices until $done->(\@payloads) or the
# deadline; returns everything received.
sub _collect_until {
    my ( $sock, $identity, $seconds, $done ) = @_;
    my @all;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        push @all, _payloads( $sock, $identity, 0.5 );
        return @all if $done->( \@all );
    }
    return @all;
}

sub _ended {
    my ($payloads) = @_;
    return grep { /stream ended/ } @$payloads;
}

# The producer's output file is identified by creation, never by
# scanning the shared temp directory for the newest file by
# modification time: a previous subtest's file can carry a later
# mtime and win that scan, and the gap cells then exercise the
# wrong file. A snapshot of the directory is taken before the
# subscription spawns the producer; the producer's file is the
# one that appears afterwards.
sub _wslog_snapshot {
    return { map { $_ => 1 }
          glob( File::Spec->catfile( File::Spec->tmpdir, '*.wslog' ) ) };
}

sub _producer_wslog {
    my ($snapshot) = @_;
    my $deadline = Time::HiRes::time() + 3;
    while ( Time::HiRes::time() < $deadline ) {
        my ($new) = grep { !$snapshot->{$_} }
          glob( File::Spec->catfile( File::Spec->tmpdir, '*.wslog' ) );
        return $new if $new && -f $new;
        Time::HiRes::sleep(0.05);
    }
    return undef;
}

open my $saved_stderr, '>&', \*STDERR or die "cannot save stderr: $!";
open STDERR, '>>', $WARNLOG or die "cannot redirect stderr: $!";

# ----------------------------------------------------------------
# Gap (b): the unterminated tail.
# ----------------------------------------------------------------

subtest 'gap (b): the held tail is delivered as a final line on completion' => sub {
    my ( $server, $port, $stsock ) = _start_server();
    my $ID = 'ws:cmd@wsfixture.tailend';
    my $sock = _subscribe( $port, $ID );
    my @p = _collect_until( $sock, $ID, 12, sub { _ended( $_[0] ) } );
    is_deeply(
        \@p,
        [   'line-one',
            'line-two',
            'tail-without-newline',
            "Command 'wsfixture.tailend' finished - stream ended",
        ],
        'the tail arrives as a line of its own, after the complete lines and before the stream-ended frame'
    );
    $server->stop;
};

subtest 'gap (b): a mid-run partial is held, then delivered once, joined' => sub {
    my ( $server, $port, $stsock ) = _start_server();
    my $ID = 'ws:cmd@wsfixture.midjoin';
    my $sock = _subscribe( $port, $ID );
    my @early = _payloads( $sock, $ID, 1 );
    ok( !grep( { /chunk-a/ } @early ),
        'nothing of the partial segment is delivered while the producer still runs' );
    my @p = _collect_until( $sock, $ID, 10, sub { _ended( $_[0] ) } );
    is( scalar( grep { $_ eq 'chunk-a chunk-b' } @p ), 1,
        'the completed line is delivered exactly once, joined' );
    ok( !grep( { $_ eq 'chunk-a ' } @p ), 'the partial alone is never delivered as a line' );
    $server->stop;
};

subtest 'gap (b): an exit with no partial pending behaves exactly as today' => sub {
    my ( $server, $port, $stsock ) = _start_server();
    my $ID = 'ws:cmd@wsfixture.cleanlines';
    my $sock = _subscribe( $port, $ID );
    my @p = _collect_until( $sock, $ID, 10, sub { _ended( $_[0] ) } );
    is_deeply(
        \@p,
        [ 'clean-1', 'clean-2', "Command 'wsfixture.cleanlines' finished - stream ended" ],
        'the two lines and the clean end, with no extra frame for an empty partial'
    );
    $server->stop;
};

# ----------------------------------------------------------------
# Gap (a): the unreadable output file.
# ----------------------------------------------------------------

subtest 'gap (a): a read failure after reading has begun surfaces to the log and the subscriber' => sub {
    my ( $server, $port, $stsock ) = _start_server();
    my $ID = 'ws:cmd@wsfixture.longlines';
    my $warn_at = _warn_size();
    my $snap = _wslog_snapshot();
    my $sock = _subscribe( $port, $ID );
    my @p = _collect_until( $sock, $ID, 8, sub { grep { $_ eq 'L3' } @{ $_[0] } } );
    ok( ( grep { $_ eq 'L3' } @p ), 'reading has begun: L1 to L3 delivered' );
    my $file = _producer_wslog($snap);
    ok( $file && -f $file, 'the producer output file is found' );
    unlink $file or die "cannot unlink the producer file: $!";
    # The producer still has seconds to run: a warning present
    # now is a first-detection warning, not an exit-time one.
    Time::HiRes::sleep(1.2);
    my $warned = _warn_tail($warn_at);
    like( $warned, qr/\Q$ID\E/, 'the warning names the producer identity' );
    like( $warned, qr/output (?:can no longer|cannot|could not) be read|unable to read/i,
        'the warning says the output can no longer be read' );
    push @p, _collect_until( $sock, $ID, 16, sub { _ended( $_[0] ) } );
    my $warned_all = _warn_tail($warn_at);
    is( scalar( () = $warned_all =~ /\Q$ID\E/g ), 1,
        'the identity is warned about exactly once' );
    is( $p[-1], "Command 'wsfixture.longlines' finished - output could not be read, stream ended",
        'the stream closes with the loss named in its final line' );
    ok( !grep( { $_ eq "Command 'wsfixture.longlines' finished - stream ended" } @p ),
        'the clean stream-ended text never appears' );
    my $gone = 0;
    my $deadline = Time::HiRes::time() + 6;
    while ( Time::HiRes::time() < $deadline ) {
        if ( !_status_row( $stsock, $ID, 1 ) ) { $gone = 1; last }
    }
    ok( $gone, 'the producer record still completes: its status row is gone, the lifecycle is not wedged' );
    $server->stop;
};

subtest 'gap (a): a shrink to zero after reading has begun, then a vanish, names the loss' => sub {
    my ( $server, $port, $stsock ) = _start_server();
    my $ID = 'ws:cmd@wsfixture.shrinkvictim';
    my $warn_at = _warn_size();
    my $snap = _wslog_snapshot();
    my $sock = _subscribe( $port, $ID );
    my @p = _collect_until( $sock, $ID, 8, sub { grep { $_ eq 'S2' } @{ $_[0] } } );
    ok( ( grep { $_ eq 'S2' } @p ), 'reading has begun: S1 and S2 delivered' );
    my $file = _producer_wslog($snap);
    ok( $file && -f $file, 'the producer output file is found' );
    # Shrink the file to zero: the next poll sees it smaller than
    # the read offset and restarts from the beginning, which today
    # also forgets that content was ever observed - so when the
    # file then vanishes, the read-failure note stays silent and
    # the stream closes clean. The pin: the loss is named exactly
    # as in the unreadable-file case above.
    open my $tfh, '>', $file or die "cannot truncate the producer file: $!";
    close $tfh;
    Time::HiRes::sleep(0.6);
    unlink $file or die "cannot unlink the producer file: $!";
    push @p, _collect_until( $sock, $ID, 16, sub { _ended( $_[0] ) } );
    is( $p[-1], "Command 'wsfixture.shrinkvictim' finished - output could not be read, stream ended",
        'the stream closes with the loss named in its final line' );
    ok( !grep( { $_ eq "Command 'wsfixture.shrinkvictim' finished - stream ended" } @p ),
        'the clean stream-ended text never appears' );
    my $warned_all = _warn_tail($warn_at);
    is( scalar( () = $warned_all =~ /\Q$ID\E/g ), 1,
        'the identity is warned about exactly once' );
    $server->stop;
};

subtest 'gap (a): the start window is not a failure - a slow first line warns about nothing' => sub {
    my ( $server, $port, $stsock ) = _start_server();
    my $ID = 'ws:cmd@wsfixture.slowstart';
    my $warn_at = _warn_size();
    my $sock = _subscribe( $port, $ID );
    my @early = _payloads( $sock, $ID, 1 );
    is( scalar(@early), 0, 'no payload before the first line exists' );
    my @p = _collect_until( $sock, $ID, 10, sub { _ended( $_[0] ) } );
    is_deeply(
        \@p,
        [ 'slow-1', "Command 'wsfixture.slowstart' finished - stream ended" ],
        'the slow line arrives and the stream ends clean'
    );
    unlike( _warn_tail($warn_at), qr/\Q$ID\E/, 'no warning names the slow-start producer' );
    $server->stop;
};

subtest 'gap (a): a file gone before any content was observed is not a failure' => sub {
    my ( $server, $port, $stsock ) = _start_server();
    my $ID = 'ws:cmd@wsfixture.latewrite';
    my $warn_at = _warn_size();
    my $snap = _wslog_snapshot();
    my $sock = _subscribe( $port, $ID );
    my $file = _producer_wslog($snap);
    ok( $file && -f $file, 'the producer output file appears at spawn' );
    unlink $file or die "cannot unlink the producer file: $!";
    my @p = _collect_until( $sock, $ID, 12, sub { _ended( $_[0] ) } );
    is( $p[-1], "Command 'wsfixture.latewrite' finished - stream ended",
        'the stream closes with the clean end text: no content was ever observed, so nothing is known lost' );
    unlike( _warn_tail($warn_at), qr/\Q$ID\E/,
        'no warning names the producer whose file went before any content was observed' );
    $server->stop;
};

open STDERR, '>&', $saved_stderr or die "cannot restore stderr: $!";

done_testing();

__END__

=head1 NAME

t/1097-websocket-producer-output-gaps.t - pins for the two producer output gaps of issue 272 part 2

=head1 PURPOSE

Pins the two ways a WebSocket command producer's output could be
lost silently: a final segment with no terminating newline, held
in the producer's partial buffer and discarded at close; and an
output file that becomes unreadable after reading has begun, whose
read failure surfaced nowhere.

=head1 WHY IT EXISTS

Both gaps were found in code during the issue 268 investigation and
replicated at master 52ffdbb6 before any pin was written: the tail
of a producer's output never reached the subscriber, and a stream
whose output file was unlinked mid-run delivered 3 of 16 lines and
then closed as a normal clean end with no warning anywhere.

=head1 WHEN TO USE

Run it whenever the command producer's polling, completion or
stream-closing behaviour changes, and alongside the WebSocket
family in any proof touching WebSocket.pm.

=head1 HOW TO USE

Run with prove from the repository root in the usual way. It starts
the product's WebSocket server in-process on free ports and drives
it with the raw probe harness; no browser is involved.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. The behaviours
it pins live in lib/Developer/Dashboard/WebSocket.pm (the producer
poll and the command tick).

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1097-websocket-producer-output-gaps.t

=cut
