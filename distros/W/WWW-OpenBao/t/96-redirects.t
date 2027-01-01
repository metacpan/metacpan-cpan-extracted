#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Config;
use IO::Select;
use IO::Socket::INET;

use WWW::OpenBao;

# The one test in this suite that opens sockets: whether a redirect is
# followed is decided inside HTTP::Tiny, so a stubbed _http cannot show it.
# Both servers listen on 127.0.0.1 and nothing leaves the machine. "bao"
# answers with a redirect to "other", which records what arrives there.

plan skip_all => 'needs a real fork' unless $Config{d_fork};

delete @ENV{qw( http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY )};

sub listener {
  return IO::Socket::INET->new(Listen => 5, LocalAddr => '127.0.0.1', Proto => 'tcp');
}

sub answer {
  my ($client, $response) = @_;
  my $request = '';
  while (1) {
    if ($request =~ /\r\n\r\n/) {
      my $head = $+[0];
      my ($length) = $request =~ /^content-length:\s*(\d+)/mi;
      last if length($request) - $head >= ($length || 0);
    }
    last unless sysread $client, $request, 65536, length $request;
  }
  print {$client} $response;
  close $client;
  return (split /\r\n/, $request)[0];
}

# Runs $code against a redirecting server; returns the error and the request
# lines each server saw.
sub against_redirect {
  my ($status, $code) = @_;
  my $bao   = listener();
  my $other = listener();
  return unless $bao && $other;
  my $location = 'http://user:pw@127.0.0.1:' . $other->sockport . '/v1/x?q=1';
  my %response = (
    $bao->fileno   => [ 'bao', "HTTP/1.1 $status Redirect\r\nLocation: $location\r\n"
      . "Content-Length: 0\r\nConnection: close\r\n\r\n" ],
    $other->fileno => [ 'other', "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
      . "Content-Length: 2\r\nConnection: close\r\n\r\n{}" ],
  );
  pipe my $read, my $write or die "pipe: $!";
  my $pid = fork;
  die "fork: $!" unless defined $pid;
  unless ($pid) {
    close $read;
    alarm 30;
    my $select = IO::Select->new($bao, $other);
    while (1) {
      for my $server ($select->can_read) {
        my ($name, $response) = @{ $response{ $server->fileno } };
        my $client = $server->accept or next;
        my $line = answer($client, $response);
        syswrite $write, "$name $line\n";
      }
    }
  }
  close $write;
  my $client = WWW::OpenBao->new(
    endpoint => 'http://127.0.0.1:' . $bao->sockport,
    token    => 'the-token',
  );
  my $result = eval { $code->($client) };
  my $error  = $@;
  # a followed redirect has been logged by now, the client waited for it
  select undef, undef, undef, 0.2;
  kill 'KILL', $pid;
  waitpid $pid, 0;
  my @seen = <$read>;
  return {
    client => $client,
    result => $result,
    error  => $error,
    origin => 'http://127.0.0.1:' . $other->sockport,
    bao    => [ grep { /^bao / } @seen ],
    other  => [ grep { /^other / } @seen ],
  };
}

plan skip_all => 'cannot listen on 127.0.0.1' unless listener();

my %call = (
  read          => sub { $_[0]->read_secret('app/db') },
  write         => sub { $_[0]->write_secret('app/db', { p => 'v' }) },
  login_k8s     => sub { $_[0]->login_k8s(role => 'r', jwt => 'the-jwt') },
  login_approle => sub { $_[0]->login_approle(role_id => 'r', secret_id => 's') },
);

for my $status (301, 302, 303, 307, 308) {
  for my $name (sort keys %call) {
    my $run = against_redirect($status, $call{$name});
    is scalar @{ $run->{other} }, 0, "$status $name: nothing reaches the redirect target";
    is scalar @{ $run->{bao} }, 1, "$status $name: one request to the endpoint";
    like $run->{error},
      qr/^OpenBao \w+ \S+: $status redirect to \Q$run->{origin}\E not followed; set endpoint /,
      "$status $name: croaks with status and target origin";
    unlike $run->{error}, qr/user:pw|q=1/, "$status $name: no userinfo, no query";
    is $run->{client}->token, 'the-token', "$status $name: token unchanged";
  }
}

{
  my $run = against_redirect(307, sub { $_[0]->health });
  is $run->{result}, undef, 'health yields undef on a redirect';
  is scalar @{ $run->{other} }, 0, '... and does not follow it';
}

done_testing;
