#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Socket;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( :msg2 );

=head1 NAME

31-no-real-handles.t - check that cmd works when STDIN, STDOUT and STDERR
aren't real files

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/31>

For SSH-2, I<cmd> makes copies of STDIN, STDOUT and STDERR for the
channel, and it waits for them to be ready to read or write. Under
I<mod_perl>, STDIN and STDOUT aren't real files: they have no file
descriptor, and C<fileno> is -1. Nothing can wait for those, so I<cmd>
never finished. If they were closed, it couldn't copy them, and it died
with C<Could not dupe>.

Now I<cmd> uses the null device in place of any of them that isn't a
real file, so the command gets empty input. This test doesn't need a
server or I<mod_perl>. It has a fake server at the other end of a pair of
sockets, and tries I<cmd> with the handles closed and with them in
memory, which is like I<mod_perl>. Like a command that reads all of its
input, the fake server doesn't finish until I<cmd> says that the input is
done. Then I<cmd> should finish with the command's output.

=cut

plan skip_all => "Windows doesn't copy STDIN, STDOUT and STDERR for cmd"
    if $^O eq 'MSWin32';

my($client, $server, $ssh);

my %setup = (
    'STDIN is closed' => sub {
        close STDIN;
        },
    'STDIN, STDOUT and STDERR are closed' => sub {
        close $_ for *STDIN, *STDOUT, *STDERR;
        },
    'STDIN, STDOUT and STDERR are in memory' => sub {
        close $_ for *STDIN, *STDOUT, *STDERR;
        open STDIN,  '<', \ ''        or die "Can't open STDIN in memory: $!";
        open STDOUT, '>', \ my $out   or die "Can't open STDOUT in memory: $!";
        open STDERR, '>', \ my $err   or die "Can't open STDERR in memory: $!";
        },
    );

for my $name ( sort keys %setup ) {
    subtest $name => sub {
        connection();

        my @saved = map { open my $fh, '>&', $_ or die "Can't save a handle: $!"; $fh }
            *STDIN, *STDOUT, *STDERR;
        $setup{$name}->();

        my($out, $err, $exit) = eval {
            no warnings 'redefine';
            my $send_eof = \&Net::SSH::Perl::Channel::send_eof;
            local *Net::SSH::Perl::Channel::send_eof = sub {
                my @result = $send_eof->(@_);
                finish();
                @result;
                };
            local $SIG{ALRM} = sub { die "cmd didn't finish\n" };
            alarm 5;
            my @result = $ssh->cmd('command');
            alarm 0;
            @result;
            };
        my $error = $@;
        alarm 0;

        open STDIN,  '<&', $saved[0] or die "Can't restore STDIN: $!";
        open STDOUT, '>&', $saved[1] or die "Can't restore STDOUT: $!";
        open STDERR, '>&', $saved[2] or die "Can't restore STDERR: $!";

        is $error, '', 'cmd lives';
        is $out, "out\n", 'the output comes back';
        is $err, "err\n", 'the errors come back';
        is $exit, 3, 'the exit status comes back';

        shutdown $client, 1;
        ok grep( { $_ == SSH2_MSG_CHANNEL_EOF } sent_types() ), 'the input ends';
        };
    }

done_testing;

sub connection {
    $ssh = Net::SSH::Perl->new( 'dummy',
        _test       => 1,
        protocol    => 2,
        user_config => File::Spec->devnull );
    $ssh->set_protocol(2);

    socketpair $client, $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC
        or die "Can't make a pair of sockets: $!";
    $ssh->{session}{sock} = $client;

    $ssh->channel_mgr->new_channel( remote_name => 'dummy' );    # login makes this one
    reply( SSH2_MSG_CHANNEL_OPEN_CONFIRMATION, map { ( int32 => $_ ) } 1, 0, 200_000, 32_768 );
    reply( SSH2_MSG_CHANNEL_DATA, int32 => 1, str => "out\n" );
    reply( SSH2_MSG_CHANNEL_EXTENDED_DATA, int32 => 1, int32 => 1, str => "err\n" );
    }

# The command ends after its input does
sub finish {
    reply( SSH2_MSG_CHANNEL_REQUEST, int32 => 1, str => 'exit-status', int8 => 0, int32 => 3 );
    reply( SSH2_MSG_CHANNEL_EOF, int32 => 1 );
    reply( SSH2_MSG_CHANNEL_CLOSE, int32 => 1 );
    }

# Send a packet from the server's end
sub reply {
    my($type, @fields) = @_;
    local $ssh->{session}{sock} = $server;
    my $packet = $ssh->packet_start($type);
    while( my($kind, $value) = splice @fields, 0, 2 ) {
        my $method = "put_$kind";
        $packet->$method($value);
        }
    $packet->send;
    }

# The type of each packet the server got. Nothing is encrypted, so each
# one is its length, the padding length, and then the type.
sub sent_types {
    my $sent = '';
    while( sysread $server, my $buffer, 65_536 ) {
        $sent .= $buffer;
        }
    my @types;
    while( length $sent > 5 ) {
        my $length = unpack 'N', $sent;
        push @types, ord substr $sent, 5, 1;
        substr $sent, 0, 4 + $length, '';
        }
    @types;
    }
