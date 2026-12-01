package App::teai::Config;
use v5.36;
use Cwd ();
use Errno qw(EISDIR);
use Fcntl qw(:flock);
use File::Spec;
use POSIX ();
use App::teai::Err;
use App::teai::Wire qw(valid_id);

our $VERSION = '0.08';

my @AGENTS = qw(claude codex agy muse kimi grok shell);
my %KEYS = map { $_ => 1 } qw(url user password creds tls_ca);
my %ENVKEY = (url => 'TEAI_URL', user => 'TEAI_USER', password => 'TEAI_PASSWORD',
    creds => 'TEAI_CREDS', tls_ca => 'TEAI_TLS_CA');

sub _env ($n) { my $x = $ENV{$n}; defined $x && length $x ? $x : undef }

sub _config_path () {
    if (defined(my $p = _env('TEAI_CONFIG'))) { return ($p, 1) }
    my $x = _env('XDG_CONFIG_HOME');
    return ("$x/teai/config", 0) if defined $x && $x =~ m{\A/};
    my $home = _env('HOME') // (getpwuid $<)[7];
    return (undef, 0) unless defined $home && length $home;
    return ("$home/.config/teai/config", 0);
}

my %warned;

sub load () {
    my ($file, $explicit) = _config_path();
    my %v;
    if (defined $file) {
        my $ok = open(my $fh, '<', $file);
        if ($ok && -d $fh) { $ok = 0; $! = EISDIR }
        if ($ok) {
            if (-f $fh && ((stat _)[2] & 044) && !$warned{$file}++) {
                warn "teai: $file is readable by others\n";
            }
            while (my $l = <$fh>) {
                $l =~ s/^\s+|\s+$//g;
                next if $l eq '' || $l =~ /^#/;
                my ($k, $val) = $l =~ /\A(\w+)\s*=\s*(.*)\z/
                    or App::teai::Err::fail(2, "$file:$.: bad config line: $l");
                App::teai::Err::fail(2, "$file:$.: unknown config key '$k'") unless $KEYS{$k};
                $v{$k} = $val;
            }
        }
        elsif ($explicit) {
            App::teai::Err::fail(2, "cannot read TEAI_CONFIG $file: $!");
        }
        elsif (!$!{ENOENT} && !$!{ENOTDIR}) {
            App::teai::Err::fail(2, "cannot read $file: $!");
        }
    }
    for my $k (keys %ENVKEY) {
        my $e = _env($ENVKEY{$k});
        $v{$k} = $e if defined $e;
    }
    my $url = $v{url} // 'nats://127.0.0.1:4222';
    my ($scheme, $host, $port) = $url =~ m{\A(nats|tls)://(\[[0-9A-Fa-f:.]+\]|[^/:\[\]]+)(?::(\d+))?/?\z}
        or App::teai::Err::fail(2, "invalid url '$url'");
    App::teai::Err::fail(2, "invalid url '$url': bad port") if defined $port && ($port < 1 || $port > 65535);
    $host =~ s/\A\[|\]\z//g;
    return {
        url => $url, host => $host, port => $port // 4222, tls => $scheme eq 'tls' ? 1 : 0,
        user => $v{user}, pass => $v{password}, creds => $v{creds}, tls_ca => $v{tls_ca},
    };
}

sub project ($dir = Cwd::getcwd()) {
    my $id;
    my $d = Cwd::abs_path($dir) // $dir;
    while (1) {
        my $f = "$d/.teai/id";
        if (stat $f) {
            App::teai::Err::fail(2, "cannot read $f: " . (-d _ ? do { $! = EISDIR; "$!" } : 'not a regular file'))
                unless -f _;
            open my $fh, '<', $f or App::teai::Err::fail(2, "cannot read $f: $!");
            $id = <$fh> // '';
            close $fh;
            $id =~ s/^\s+|\s+$//g;
            last;
        }
        App::teai::Err::fail(2, "cannot read $f: $!") unless $!{ENOENT} || $!{ENOTDIR};
        my $up = File::Spec->catdir($d, File::Spec->updir);
        $up = Cwd::abs_path($up);
        last if !defined $up || $up eq $d;
        $d = $up;
    }
    $id //= _env('TEAI_PROJECT');
    return undef unless defined $id;
    App::teai::Err::fail(2, "invalid project id '$id'") unless valid_id($id);
    return $id;
}

sub role () {
    my $r = _env('TEAI_ROLE');
    return undef unless defined $r;
    App::teai::Err::fail(2, "invalid role '$r'") unless valid_id($r);
    return $r;
}

sub host () {
    my $h = _env('TEAI_HOST') // (split /\./, (POSIX::uname())[1] // '', 2)[0] // '';
    $h =~ s/[^A-Za-z0-9_-]/_/g;
    $h = substr $h, 0, 64;
    return length $h ? $h : 'unknown';
}

sub agent_of ($session) { (split /-/, $session, 2)[0] }

sub session () {
    my $s = $ENV{TEAI_SESSION};
    App::teai::Err::fail(2, "no session: run 'teai join' and export TEAI_SESSION")
        unless defined $s && length $s;
    App::teai::Err::fail(2, "invalid session id '$s'") unless valid_id($s);
    return $s;
}

sub valid_agent ($agent) { defined $agent && grep({ $_ eq $agent } @AGENTS) ? 1 : 0 }

sub new_session_id ($agent) {
    App::teai::Err::fail(2, "unknown agent '" . ($agent // '') . "'") unless valid_agent($agent);
    my @c = ('a' .. 'z', 0 .. 9);
    return "$agent-" . join '', map { $c[int rand @c] } 1 .. 10;
}

sub _safe_dir ($d, $what = 'runtime') {
    my @st = lstat $d;
    App::teai::Err::fail(3, "unsafe $what dir $d")
        unless @st && -d _ && !-l _ && $st[4] == $<;
    if (($st[2] & 07777) != 0700) {
        chmod 0700, $d or App::teai::Err::fail(3, "unsafe $what dir $d");
    }
    return $d;
}

sub runtime_path () {
    return defined $ENV{XDG_RUNTIME_DIR} && length $ENV{XDG_RUNTIME_DIR}
        ? "$ENV{XDG_RUNTIME_DIR}/teai" : "/tmp/teai-$<";
}

sub _private_dir ($d, $what) {
    unless (lstat $d) {
        require File::Path;
        eval { File::Path::make_path($d, { mode => 0700 }); 1 }
            or App::teai::Err::fail(3, "cannot create $what dir $d");
    }
    return _safe_dir($d, $what);
}

sub runtime_dir () { _private_dir(runtime_path(), 'runtime') }

sub state_dir () {
    my $x = _env('XDG_STATE_HOME');
    my $home = _env('HOME') // (getpwuid $<)[7];
    my $d = defined $x && $x =~ m{\A/} ? "$x/teai"
        : defined $home && length $home ? "$home/.local/state/teai"
        : App::teai::Err::fail(3, 'cannot find the state dir: no HOME');
    return _private_dir($d, 'state');
}

sub reader_lock ($session, $nowait = 0) {
    App::teai::Err::fail(2, "invalid session id '$session'") unless valid_id($session);
    my $path = runtime_dir() . "/$session.reader";
    open my $fh, '>>', $path or App::teai::Err::fail(3, "cannot open $path: $!");
    my $op = $nowait ? LOCK_EX | LOCK_NB : LOCK_EX;
    while (1) {
        return $fh if flock $fh, $op;
        next if $!{EINTR};
        return undef;
    }
}

1;
__END__

=head1 NAME

App::teai::Config - hub settings and caller identity for teai

=head1 DESCRIPTION

Reads the hub settings and works out who the caller is. Keys and
variables are in L<App::teai/CONFIGURATION>. Failures are
L<App::teai::Err> objects with the exit code shown.

=over 4

=item C<load()>

A hash ref of C<url> (default C<nats://127.0.0.1:4222>), C<host>,
C<port> (4222), C<tls> (1 for C<tls://>), C<user>, C<pass>, C<creds>
and C<tls_ca>. The file is C<TEAI_CONFIG>, else the XDG or home
default; lines are C<key = value>, keys C<url>, C<user>, C<password>,
C<creds>, C<tls_ca>. The C<TEAI_*> variables override the file. Code 2
for a bad line, unknown key, missing or unreadable C<TEAI_CONFIG>,
unreadable default file (a missing one is fine) or invalid URL. A
file readable by group or others warns once per process.

=item C<project($dir = Cwd::getcwd())>

The project id, or undef. C<$dir> defaults to the working directory;
the first F<.teai/id> upward wins, else C<TEAI_PROJECT>. Code 2 for an
unreadable id file or C<invalid project id 'ID'>.

=item C<role()>

C<TEAI_ROLE>, or undef when unset or empty. Code 2 for
C<invalid role 'ROLE'>.

=item C<host()>

C<TEAI_HOST>, else the node name to its first dot, transliterated to
C<[A-Za-z0-9_-]>, cut to 64 characters, C<unknown> when empty.

=item C<session()>

C<TEAI_SESSION>. Code 2 when unset or empty (C<no session: run 'teai
join' and export TEAI_SESSION>) or C<invalid session id 'ID'>.

=item C<agent_of($session)>

The session id to its first C<->.

=item C<valid_agent($agent)>

1 for C<claude>, C<codex>, C<agy>, C<muse>, C<kimi>, C<grok> or
C<shell>, else 0.

=item C<new_session_id($agent)>

C<AGENT-> plus ten random C<a-z0-9> characters. Code 2 for
C<unknown agent 'AGENT'>.

=item C<runtime_path()>

F<$XDG_RUNTIME_DIR/teai> or F</tmp/teai-UID>, without creating it.

=item C<runtime_dir()>

Creates the runtime directory (mode 0700) when missing and returns its
path. Code 3 C<cannot create runtime dir DIR> or C<unsafe runtime dir
DIR> unless a real directory owned by the user.

=item C<state_dir()>

The same for F<$XDG_STATE_HOME/teai>, else F<~/.local/state/teai>.
Code 3 C<cannot create state dir DIR>, C<unsafe state dir DIR> or,
without a home, C<cannot find the state dir: no HOME>.

=item C<reader_lock($session, $nowait = 0)>

An exclusive C<flock> on F<SESSION.reader>, held until the returned
handle closes. Waits unless C<$nowait>, which returns undef when
another process holds it. Code 2 for a bad id, code 3 C<cannot open
PATH: ERROR>.

=back

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut
