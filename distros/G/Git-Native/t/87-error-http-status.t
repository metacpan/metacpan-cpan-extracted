#!/usr/bin/env perl
use Test2::V0;
use lib 't/lib';
use TestRepo;
use File::Temp;
use Git::Native;
use Git::Native::Error;

# karr ticket k39: Git::Native::Error->http_status, parsed from libgit2's
# "unexpected http status code: N" message. The body of the response is not
# reachable through libgit2 1.9 (see the POD), so only the status is tested.

subtest 'the parser' => sub {
  my $mk = sub { Git::Native::Error->new( code => -1, klass => 34, message => $_[0] ) };
  is $mk->('unexpected http status code: 403')->http_status, 403, '403';
  is $mk->('unexpected http status code: 500')->http_status, 500, '500, as a number';
  is $mk->('unexpected http status code: 404')->http_status + 1, 405, 'numeric';
  is $mk->('object not found')->http_status, undef, 'undef for another message';
  is $mk->('unexpected http status code: abc')->http_status, undef, 'undef for a non-number';
  is( Git::Native::Error->new( code => -1 )->http_status, undef, 'undef for the default message' );
  ok !Git::Native::Error->can('http_body'), 'there is no http_body: libgit2 does not expose it';
};

# Kills the server if it is still running when this perl exits, also after a
# die. No END runs when the process is killed; the server's own 30 s limit
# covers that.
my $server_pid;
END { kill 'KILL', $server_pid if $server_pid }

subtest 'a real 403 from a local 127.0.0.1 server' => sub {
  # list_refs hands libgit2 a certificate callback.
  skip_all $TestRepo::NO_CLOSURES if TestRepo::closures_kill_perl();

  # The server is a separate perl process started from a script file, as a
  # list (no shell). A fork() child would be a pseudo-process (thread) on
  # Windows: blocked in accept it receives neither alarm nor kill TERM, and
  # waitpid would wait forever.
  my $tmp    = File::Temp->newdir;
  my $script = "$tmp/http403.pl";
  open my $out, '>', $script or skip_all "cannot write $script: $!";
  print $out <<'SERVER';
use strict;
use warnings;
use IO::Select;
use IO::Socket::INET;
$| = 1;
my $srv = IO::Socket::INET->new(
  Listen => 5, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp', ReuseAddr => 1,
) or die "listen: $!";
print $srv->sockport, "\n";

# The server ends by itself: a test process that dies without running any of
# its own cleanup must not leave it behind (on Windows it would hold the
# harness' pipe open). select() bounds every wait, alarm would not on Windows.
my $end = time + 30;
sub readable {
  my ($handle) = @_;
  my $left = $end - time;
  return $left > 0 && IO::Select->new($handle)->can_read($left);
}
while ( readable($srv) ) {
  my $c = $srv->accept or next;
  my $req = '';
  while ( $req !~ /\r?\n\r?\n/ && readable($c) ) {
    sysread( $c, $req, 4096, length $req ) or last;
  }
  my $body = "You have exceeded a secondary rate limit.\n";
  print $c "HTTP/1.1 403 Forbidden\r\nContent-Type: text/plain\r\n"
    . 'Content-Length: ' . length($body) . "\r\nConnection: close\r\n\r\n$body";
  close $c;
}
SERVER
  close $out or skip_all "cannot write $script: $!";

  # List form pipe open exists on Win32 only from perl 5.22; before that it
  # croaks ("List form of pipe open not implemented") instead of failing.
  my ( $pid, $srv_out );
  my $started = eval { $pid = open( $srv_out, '-|', $^X, $script ); 1 };
  skip_all 'cannot start the server: ' . ( $started ? $! : $@ ) unless $started && $pid;
  $server_pid = $pid;
  my $port = <$srv_out>;
  unless ( defined $port && $port =~ /^(\d+)\s*$/ ) {
    kill 'KILL', $pid;
    undef $server_pid;
    skip_all 'the server did not report a port';
  }
  $port = $1;

  my ( $repo, $dir ) = TestRepo::new_repo();
  my $remote = $repo->remote_anonymous("http://127.0.0.1:$port/r.git");
  my $err = dies { $remote->list_refs };

  # a real process on every platform: kill it, then reap it
  kill 'KILL', $pid;
  undef $server_pid;
  close $srv_out;

  isa_ok $err, ['Git::Native::Error'], 'the refused request throws a Git::Native::Error';
  diag "got: " . ( defined $err ? "$err" : 'no exception' ) unless ref $err;
  is $err->http_status, 403, 'http_status is 403' if ref $err;
};

done_testing;
