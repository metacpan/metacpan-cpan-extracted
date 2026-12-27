package Spec04Stdio;

use strict;
use warnings;
use IPC::Open2 ();
use IO::Handle ();
use JSON::PP ();

sub new {
    my ($class, $python, $script) = @_;
    $script =~ s{\A/([a-z])/}{uc($1) . ':/'}e if $^O eq 'cygwin' || $^O eq 'msys';
    my ($read, $write);
    my $pid = IPC::Open2::open2($read, $write, $python, '-u', $script, '--mode', 'contract');
    $write->autoflush(1);
    return bless { read => $read, write => $write, pid => $pid, next => 0 }, $class;
}

sub _write {
    my ($self, $message) = @_;
    print { $self->{write} } JSON::PP::encode_json($message) . "\n" or die 'stdio write failed';
}

sub request {
    my ($self, $method, $params) = @_;
    my $id = ++$self->{next};
    $self->_write({jsonrpc => '2.0', id => $id, method => $method, params => $params});
    local $SIG{ALRM} = sub { die "stdio timeout\n" };
    alarm(5);
    my $line = readline($self->{read});
    alarm(0);
    die 'stdio EOF' unless defined $line;
    my $message = JSON::PP::decode_json($line);
    die 'stdio response mismatch' unless $message->{id} == $id;
    die 'stdio RPC failure' if $message->{error};
    return $message->{result};
}

sub notify {
    my ($self, $method, $params) = @_;
    $self->_write({jsonrpc => '2.0', method => $method, params => $params});
}

sub close {
    my ($self) = @_;
    return if $self->{closed}++;
    close $self->{write};
    close $self->{read};
    local $SIG{ALRM} = sub { kill 'TERM', $self->{pid}; die "stdio reap timeout\n" };
    alarm(5);
    my $pid = waitpid($self->{pid}, 0);
    alarm(0);
    die 'stdio reap failed' unless $pid == $self->{pid};
    $self->{reaped} = 1;
}

1;
