#!/usr/bin/env perl
# "host:path" and "user@host:path" shorthand for directory (non-Windows).

use strict;
use warnings;

use File::Temp qw(tempdir);
use Test::Most;

BEGIN {
	plan skip_all => 'Not applicable on Windows' if $^O eq 'MSWin32' || $^O eq 'cygwin';
	package Database::shorthand;
	use base 'Database::Abstraction';
}

my $split = \&Database::Abstraction::_split_remote_directory;

is_deeply([$split->('server:/data/dir')], ['server', '/data/dir'], 'host:path');
is_deeply([$split->('joe@server.example.com:data')], ['joe@server.example.com', 'data'], 'user@host:path');
is_deeply([$split->('/just/a/path')], [], 'plain path not split');
is_deeply([$split->('/../server/path')], [], '/../host/path not split');
is_deeply([$split->('host:')], [], 'empty path not split');
is_deeply([$split->('a;b:/x')], [], 'unsafe host not split');

my $local = tempdir(CLEANUP => 1);
is_deeply([$split->($local)], [], 'existing local directory not split');

# new() splits and reaches the remote branch (no -d check on the remote path)
my $db = Database::shorthand->new(directory => 'otherhost.invalid:/no/such/dir');
is($db->{'host'}, 'otherhost.invalid', 'host extracted');
is($db->{'directory'}, '/no/such/dir', 'directory extracted');

# explicit host wins: directory left alone
$db = Database::shorthand->new(directory => 'x:/y', host => 'otherhost.invalid');
is($db->{'directory'}, 'x:/y', 'explicit host: directory untouched');

throws_ok { Database::shorthand->new(directory => "/tmp/x\ny", host => 'otherhost.invalid') }
	qr/unsafe remote directory/, 'control character in a remote directory is refused';

done_testing();
