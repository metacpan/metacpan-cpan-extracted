package RedirectServers;

# Two local HTTP servers: "api" on 127.0.0.1 answers as told by redirect(),
# "target" on 127.0.0.2 only records what reaches it.

use strict;
use warnings;
use File::Temp ();
use IO::Socket::INET;
use POSIX ();

our $VERSION = '1';

# Returns nothing where the two servers cannot run.
sub new {
  my ( $class ) = @_;
  return if $^O eq 'MSWin32';
  delete @ENV{qw( http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY )};
  my $self = bless { dir => File::Temp->newdir, pids => [], owner => $$ }, $class;
  my %listener;
  for ( [ api => '127.0.0.1' ], [ target => '127.0.0.2' ] ) {
    my ( $name, $host ) = @$_;
    $listener{$name} = IO::Socket::INET->new( LocalAddr => $host, Listen => 20, Proto => 'tcp' ) or return;
    $self->{$name} = 'http://'.$host.':'.$listener{$name}->sockport;
  }
  for my $name ( sort keys %listener ) {
    my $pid = fork;
    return unless defined $pid;
    if ( !$pid ) {
      eval { $self->_serve( $name, $listener{$name} ) };
      POSIX::_exit(0);
    }
    push @{ $self->{pids} }, $pid;
  }
  return $self;
}

sub api { $_[0]{api} }
sub target { $_[0]{target} }

# redirect( $code, $location ) lets the api server redirect; redirect() lets it
# answer 200. Also forgets what the target has seen.
sub redirect {
  my ( $self, $code, $location ) = @_;
  unlink $self->{dir}.'/hits';
  $self->_write( redirect => $code ? $code.' '.$location : '' );
}

# Body of every 200 answer and of every redirect.
sub body { $_[0]->_write( body => $_[1] ) }

# The requests the target received, one string each.
sub hits {
  my ( $self ) = @_;
  my $log = $self->_read('hits');
  return split /\0/, $log;
}

sub _write {
  my ( $self, $file, $content ) = @_;
  open my $fh, '>', $self->{dir}.'/'.$file or die $!;
  print {$fh} $content;
  close $fh;
}

sub _read {
  my ( $self, $file ) = @_;
  open my $fh, '<', $self->{dir}.'/'.$file or return '';
  local $/;
  my $content = <$fh>;
  return defined $content ? $content : '';
}

sub _serve {
  my ( $self, $name, $listener ) = @_;
  local $SIG{PIPE} = 'IGNORE';
  while (1) {
    my $client = $listener->accept or next;
    local $SIG{ALRM} = sub { die "slow client\n" };
    eval {
      alarm 10;
      my $request = '';
      while ( $request !~ /\r\n\r\n/ ) {
        sysread( $client, $request, 65536, length $request ) or die "closed\n";
      }
      my ( $head, $content ) = split /\r\n\r\n/, $request, 2;
      my $length = $head =~ /^Content-Length:\s*(\d+)/mi ? $1 : 0;
      while ( length $content < $length ) {
        sysread( $client, $content, 65536, length $content ) or last;
      }
      if ( $name eq 'target' ) {
        open my $fh, '>>', $self->{dir}.'/hits' or die $!;
        print {$fh} $head."\n\n".$content."\0";
        close $fh;
      }
      my $body = $self->_read('body');
      $body = '{}' unless length $body;
      my ( $code, $location ) = split / /, ( $name eq 'api' ? $self->_read('redirect') : '' ), 2;
      undef $code if $head =~ m{\A\S+ /landed};
      print {$client} 'HTTP/1.1 '.( $code ? $code." Moved\r\nLocation: ".$location : '200 OK' )
        ."\r\nContent-Type: application/json\r\nContent-Length: ".length($body)
        ."\r\nConnection: close\r\n\r\n".$body;
      alarm 0;
    };
    alarm 0;
    close $client;
  }
}

sub DESTROY {
  my ( $self ) = @_;
  return unless $self->{owner} == $$;
  local $?;
  kill 'KILL', @{ $self->{pids} };
  waitpid $_, 0 for @{ $self->{pids} };
}

1;
