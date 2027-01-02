#!/usr/bin/perl

use strict;
use warnings;

use Test::More;

use IO::Socket::INET;
use Net::SSH::Perl;

# GitHub #39: some older perls put a plain socket handle in a class that
# has no blocking() method. Force that here so any perl can test it.

plan skip_all => 'Windows uses ioctl instead' if $^O eq 'MSWin32';
plan tests => 2;

my $server = IO::Socket::INET->new( Listen => 1, LocalAddr => '127.0.0.1' )
    or die "Can't listen: $@";

my $pid = fork // die "Can't fork: $!";
if ( !$pid ) {
    my $client = $server->accept;
    print $client "SSH-2.0-test\r\n";
    my $banner = <$client>;
    exit;
    }

{
    no warnings 'redefine';
    my $create = \&Net::SSH::Perl::_create_socket;
    *Net::SSH::Perl::_create_socket = sub {
        my $sock = $create->(@_);
        bless *{$sock}{IO}, 'Local::EmptyHandle';   # has no blocking()
        $sock;
        };
    }

my $ssh = eval {
    Net::SSH::Perl->new( '127.0.0.1',
        port        => $server->sockport,
        protocol    => 2,
        user_config => '/dev/null' );
    };
is $@, '', 'connects when the handle class has no blocking()';
ok $ssh && !IO::Handle::blocking( $ssh->sock ), 'socket is non-blocking';

waitpid $pid, 0;
