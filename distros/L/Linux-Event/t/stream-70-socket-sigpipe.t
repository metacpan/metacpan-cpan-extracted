use v5.36;
use strict;
use warnings;
use Test::More;
use Errno qw(EPIPE);
use Socket qw(AF_UNIX SOCK_STREAM SOL_SOCKET SO_SNDBUF SHUT_RD);
use Linux::Event::Loop;
use Linux::Event::IO::Sock::Stream;

subtest 'plain socket errors do not deliver SIGPIPE' => sub {
    local $SIG{PIPE} = 'DEFAULT';
    for my $queued (0, 1) {
        my $kind = $queued ? 'queued' : 'immediate';
        socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, 0)
            or die "socketpair: $!";
        setsockopt($a, SOL_SOCKET, SO_SNDBUF, pack('i', 4096))
            or die "setsockopt: $!";
        my $loop = Linux::Event::Loop->new;
        my @errors;
        my $closed = 0;
        my $stream = Linux::Event::IO::Sock::Stream->new(
            loop => $loop, fh => $a, on_data => sub {},
            on_error => sub ($s, $error) { push @errors, $error },
            on_close => sub ($s) { ++$closed },
        );
        if ($queued) {
            $stream->write('x' x (256 * 1024));
            ok($stream->pending_bytes > 0, 'output is queued');
        }
        # Keep the request/read direction open, but make further writes fail.
        shutdown($b, SHUT_RD) or die "shutdown: $!";
        if ($queued) {
            # Drive the actual native write-ready callback directly so EOF
            # or epoll error handling cannot bypass the queued syscall.
            $stream->{xs_state}->_write_ready;
        } else {
            ok(!$stream->write('reply'), 'immediate write reports failure');
        }
        is(scalar @errors, 1, "$kind reports one error");
        is($errors[0] && $errors[0]->errno, EPIPE, "$kind reports EPIPE");
        is($errors[0] && $errors[0]->operation, 'write', "$kind write operation");
        ok($stream->is_closed, "$kind closes stream");
        is($closed, 1, "$kind invokes close once");
        is($loop->resources->{registered_fds}, 0, "$kind removes watcher");
        is($SIG{PIPE}, 'DEFAULT', "$kind leaves SIGPIPE disposition unchanged");
        close $b;
    }
};

subtest 'socket writes preserve an installed SIGPIPE handler' => sub {
    my $signals = 0;
    my $handler = sub { ++$signals };
    local $SIG{PIPE} = $handler;
    socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, 0) or die "socketpair: $!";
    my $loop = Linux::Event::Loop->new;
    my @errors;
    my $stream = Linux::Event::IO::Sock::Stream->new(
        loop => $loop, fh => $a, on_data => sub {},
        on_error => sub ($s, $error) { push @errors, $error },
    );
    shutdown($b, SHUT_RD) or die "shutdown: $!";
    $stream->write('reply');
    is($signals, 0, 'no SIGPIPE delivered');
    is($SIG{PIPE}, $handler, 'handler unchanged');
    is($errors[0] && $errors[0]->errno, EPIPE, 'error still delivered');
    close $b;
};

done_testing;
