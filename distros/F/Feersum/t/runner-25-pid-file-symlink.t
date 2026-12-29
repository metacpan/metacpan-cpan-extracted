#!perl
# pid_file is written before privileges are dropped, so a symlink there must be
# refused; a symlinked directory (/var/run) is fine.
use warnings;
use strict;
use Test::More;
use lib 't'; use Utils;
use Fcntl ();
use File::Temp qw(tempdir);
use POSIX ();
use Feersum::Runner;

use constant TMULT => $ENV{PERL_TEST_TIME_OUT_FACTOR} || ($ENV{AUTOMATED_TESTING} ? 3 : 1);

plan skip_all => 'no O_NOFOLLOW here' unless defined eval { Fcntl::O_NOFOLLOW() };
plan skip_all => 'no symlinks here' unless eval { symlink q{}, q{}; 1 };
plan tests => 9;

my $parent_pid = $$;
END { $? = 0 if $$ != $parent_pid }

my $dir = tempdir(CLEANUP => 1);
my $precious = "precious\n" x 5;

sub slurp { open my $h, '<', $_[0] or return ''; local $/; return <$h> // '' }
sub spew { my ($f, $s) = @_; open my $h, '>', $f or die "$f: $!"; print $h $s; close $h }

sub start {
    my %opt = @_;
    my (undef, $port) = get_listen_socket();
    my $pid = fork // die "fork: $!";
    return $pid if $pid;
    open STDERR, '>', "$dir/err" or POSIX::_exit(8);
    eval {
        Feersum::Runner->new(listen => ["127.0.0.1:$port"], quiet => 1, %opt)->run;
        1;
    } or do { print STDERR $@; close STDERR; POSIX::_exit(9) };
    POSIX::_exit(0);
}

sub exit_code {
    my $pid = shift;
    for (1 .. 100 * TMULT) {
        return $? >> 8 if waitpid($pid, POSIX::WNOHANG()) == $pid;
        select undef, undef, undef, 0.1;
    }
    kill 'KILL', $pid;
    waitpid $pid, 0;
    return 'still running';
}

my $app = sub { $_[0]->send_response(200, [], 'ok') };

for my $daemonize (0, 1) {
    my $name = $daemonize ? 'daemonize' : 'foreground';
    my ($target, $link) = ("$dir/target$daemonize", "$dir/link$daemonize");
    spew($target, $precious);
    symlink $target, $link or die "symlink: $!";
    is exit_code(start(app => $app, pid_file => $link, daemonize => $daemonize)), 9,
        "$name: symlinked pid_file refused";
    like slurp("$dir/err"), qr/Cannot write pid_file '\Q$link\E': it is a symlink/,
        "$name: the error says why";
    is slurp($target), $precious, "$name: link target untouched";
    kill 'KILL', $1 if $daemonize && slurp($target) =~ /\A(\d+)\n/;
}

# the app loads after the drop: it can plant the link between probe and write
spew("$dir/late-target", $precious);
spew("$dir/late.feersum", <<"APP");
unlink '$dir/late.pid'; symlink '$dir/late-target', '$dir/late.pid';
open my \$h, '>', '$dir/daemon'; print \$h \$\$; close \$h;
sub { \$_[0]->send_response(200, [], 'ok') };
APP
exit_code(start(app_file => "$dir/late.feersum", pid_file => "$dir/late.pid", daemonize => 1));
is slurp("$dir/late-target"), $precious, 'link planted by the app: target untouched';
my $daemon = slurp("$dir/daemon");
kill 'KILL', $daemon if $daemon;

mkdir "$dir/run" or die "mkdir: $!";
symlink "$dir/run", "$dir/var-run" or die "symlink: $!";
my $pid = start(app => $app, pid_file => "$dir/var-run/s.pid");
for (1 .. 100 * TMULT) { last if slurp("$dir/run/s.pid") =~ /\n/; select undef, undef, undef, 0.1 }
is slurp("$dir/run/s.pid"), "$pid\n", 'symlinked directory: pid written';
kill 'QUIT', $pid;
is exit_code($pid), 0, 'symlinked directory: clean exit';
