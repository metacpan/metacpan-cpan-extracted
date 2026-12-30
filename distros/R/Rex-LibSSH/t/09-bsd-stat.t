#!/usr/bin/env perl
use strict;
use warnings;
use lib 't/lib';
use Test::More;
use File::Temp qw(tempdir);
use TestSSHD;

# Rex::Interface::Fs::LibSSH::stat asked the target with GNU `stat -c`. BSD
# stat (FreeBSD, macOS, OpenBSD) has no -c, so stat -- and with it Rex's own
# stat, mkdir (which stats the directory) and chmod/chown checks -- failed
# with "Can't stat ..." on files that exist. On a BSD host the target runs
# the host's own BSD stat. Elsewhere the target gets a `stat` at the front of
# the login PATH that behaves like BSD stat: -c is an illegal option, -f
# takes a format with %Mp%Lp %z %u %g %a %m (%Mp%Lp is the full permission
# bits including setuid/setgid/sticky, as GNU %a; %Lp alone is only the
# user/group/other part).

my $bin = tempdir( CLEANUP => 1 );
my $real = -x '/usr/bin/stat' ? '/usr/bin/stat' : -x '/bin/stat' ? '/bin/stat' : undef;
plan skip_all => 'no stat on this host' unless $real;

my $gnu = system("$real -c %a / >/dev/null 2>&1") == 0;
my $bsd = !$gnu
    && system("$real -f '%Mp%Lp %z %u %g %a %m' / >/dev/null 2>&1") == 0;
plan skip_all => 'the stat on this host is neither GNU/BusyBox nor BSD stat'
    unless $gnu || $bsd;

if ($gnu) {
    open my $fh, '>', "$bin/stat" or die "cannot write $bin/stat: $!";
    print $fh <<"SH";
#!/bin/sh
# BSD stat stand-in: only -f FORMAT FILE, built on the real stat.
if [ "\$1" != "-f" ]; then
  echo "stat: illegal option -- \$1" >&2
  echo "usage: stat [-FLnq] [-f format | -l | -r | -s | -x] [-t timefmt] [file ...]" >&2
  exit 1
fi
fmt=\$2; file=\$3
case "\$fmt" in
  '%Mp%Lp %z %u %g %a %m')
    out=\$($real -c '%a %s %u %g %X %Y' "\$file") || exit 1
    set -- \$out
    printf '%04d %s %s %s %s %s\\n' "\$1" "\$2" "\$3" "\$4" "\$5" "\$6" ;;
  '%Lp %z %u %g %a %m')
    out=\$($real -c '%a %s %u %g %X %Y' "\$file") || exit 1
    set -- \$out
    low=\$(printf '%o' \$((0\$1 & 0777)))
    printf '%s %s %s %s %s %s\\n' "\$low" "\$2" "\$3" "\$4" "\$5" "\$6" ;;
  *) echo "stat: unsupported format" >&2; exit 1 ;;
esac
SH
    close $fh;
    chmod 0755, "$bin/stat";
}

my $srv = TestSSHD->start( $gnu ? ( config => "SetEnv PATH=$bin:$ENV{PATH}" ) : () );
plan skip_all => 'sshd or ssh-keygen not available' unless $srv;

use Rex -feature => ['1.4'];
use Rex::Group::Entry::Server;
use Rex::Commands::Run;
use Rex::Commands::Fs;
use Rex::Commands::File;
use Rex::Config;

set connection => 'LibSSH';

Rex::Config->set_user( scalar getpwuid($<) );
Rex::Config->set_private_key( $srv->client_key );
Rex::Config->set_public_key( $srv->client_key . '.pub' );

Rex::connect(
    server      => $srv->host,
    port        => $srv->port,
    user        => scalar( getpwuid($<) ),
    private_key => $srv->client_key,
    public_key  => $srv->client_key . '.pub',
    auth_type   => 'key',
    knownhosts  => $srv->known_hosts,
);

# The stand-in must really be what the target login runs. Fs operations call
# exec with one argument (no Rex PATH override), exactly as probed here.
use Rex::Interface::Exec;
Rex::Interface::Exec->create('LibSSH')->exec('stat -c %a /');
isnt $?, 0, 'target stat refuses -c, like BSD stat';

my $dir = tempdir( CLEANUP => 1 );
my $f   = "$dir/probe.txt";
file $f, content => "hello\n", mode => '640';

my %st = stat($f);
is $st{size}, 6,      'stat via BSD stat: size';
is $st{mode}, '0640', 'stat via BSD stat: mode';
is $st{uid},  $<,     'stat via BSD stat: uid';
ok $st{mtime} > 0 && $st{atime} > 0, 'stat via BSD stat: atime and mtime';

my %dst = stat($dir);
ok defined $dst{mode}, 'stat via BSD stat: directory';

my $made = "$dir/made";
mkdir $made;
ok is_dir($made), 'mkdir (which stats the new directory) works against BSD stat';

mkdir "$dir/mode", mode => '750';
my %m = stat("$dir/mode");
is $m{mode}, '0750', 'mkdir with mode against BSD stat';

mkdir "$dir/sticky", mode => '1777';
my %sticky = stat("$dir/sticky");
is $sticky{mode}, '1777', 'mkdir with sticky bit: special bits survive BSD stat';

mkdir "$dir/setgid", mode => '2750';
my %sgid = stat("$dir/setgid");
is $sgid{mode}, '2750', 'mkdir with setgid bit: special bits survive BSD stat';

eval { stat("$dir/does-not-exist") };
like $@, qr/Can't stat/, 'stat of a missing file still dies in Rex';

done_testing;
