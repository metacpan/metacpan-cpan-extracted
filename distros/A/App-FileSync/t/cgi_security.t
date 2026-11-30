#!/usr/bin/env perl
# Simulated penetration tests of App::FileSync's hostile-input boundaries.
#
# App::FileSync is not a CGI program: there is no web server, no HTTP and no
# HTML output.  Its untrusted inputs arrive the CGI way, though: through the
# environment and standard input of a process started by another program.
# This file maps each CGI attack class onto the real inputs:
#
#	CGI                      App::FileSync
#	QUERY_STRING, PATH_INFO  SSH_ORIGINAL_COMMAND (set by sshd from what the
#	                         remote side asked to run) and argv
#	POST body on STDIN       protocol frames on STDIN (paths, ids, JSON)
#	reflected XSS            text from another machine (a client's file name,
#	                         a path a hostile client sent and the server
#	                         journalled) printed on someone else's terminal,
#	                         where escape sequences act like script
#	header injection (CRLF)  CR/LF splitting a protocol frame or forging a
#	                         record in the line-per-event journal
#	taint-mode untainting    no program runs under -T; the same class of bug,
#	                         a validating regex anchored with $ instead of
#	                         \z or matching non-ASCII digits, is tested
#	                         directly
#
# Every subtest runs under "local %ENV" and starts processes with an
# environment built from scratch, so nothing here reads the user's settings.
# Only what perl itself needs to run is carried over, read once when this
# file loads (inside a subtest %ENV is already empty): PATH, SYSTEMROOT on
# Windows, and PERL5LIB, where CI installs the dependencies.
use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use Readonly;
use Test::Mockingbird;
use Test::Most;
use Test::Returns;

use App::FileSync::Platform;
use App::FileSync qw(json_encode json_decode printable validate_relpath validate_client_id validate_repo_name conflict_name parse_since);
use App::FileSync::Admin;
use App::FileSync::Constants qw($PROTOCOL_VERSION);
use App::FileSync::I18N qw(message strip_location);
use App::FileSync::Server;
use App::FileSync::Store;
use App::FileSync::Transport::SSH;

Readonly my %CONFIG => (
	repo        => 'docs',
	client      => 'pc',
	role        => 'client',
	proto       => $PROTOCOL_VERSION,
	other_proto => $PROTOCOL_VERSION + 1,
	program     => 'filesync-server',
	marker      => 'pwned',
	xss         => '<script>alert(1)</script>',
	traversal   => '../../../etc/passwd',
	esc_title   => "\e]0;owned\a",	# OSC: set the window title
	esc_clear   => "\e[2J",	# CSI: clear the screen
	csi_8bit    => "\x9b",	# an 8-bit terminal's single-byte CSI
	csi_utf8    => "\xc2\x9b",	# U+009B, CSI, as UTF-8
	rlo         => "\xe2\x80\xae",	# U+202E RIGHT-TO-LEFT OVERRIDE, as UTF-8
);

# What a started program needs from the real environment.
Readonly my %RUNTIME => map { $_ => $ENV{$_} } grep { defined $ENV{$_} } qw(PATH PERL5LIB SYSTEMROOT);

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub scratch { return tempdir(CLEANUP => 1) }
sub verbose { diag(@_) if $ENV{TEST_VERBOSE}; return }

sub error_of {
	my ($code) = @_;
	local $@;
	return eval { $code->(); 1 } ? undef : strip_location($@);
}

# Purpose: whether a string holds anything a terminal would act on.
sub has_control {
	my ($text) = @_;
	return $text =~ /[\x00-\x08\x0B-\x1F\x7F]|\x9b|\xc2[\x80-\x9f]|\xe2\x80[\xaa-\xae]|\xe2\x81[\xa6-\xa9]/ ? 1 : 0;
}

{
	package Pen::Logger;
	sub new { return bless {}, shift }
	for my $level (qw(trace debug info notice warn warning error)) {
		no strict 'refs';
		*{$level} = sub { return 1 };
	}
}

# Purpose: a server root holding one repo, and a store on it.
sub new_root {
	my $root = scratch();
	App::FileSync::Admin->new(root => $root, logger => Pen::Logger->new())->repo_create(name => $CONFIG{repo});
	return ($root, App::FileSync::Store->new(root => $root, repo => $CONFIG{repo}));
}

# Purpose: run one of the programs with exactly the environment given (plus
# PATH and a private HOME), and return (stdout and stderr, exit status).
sub run_program {
	my ($program, $env, @args) = @_;
	my $home = scratch();
	local %ENV = (
		%RUNTIME,
		HOME              => $home,
		USERPROFILE       => $home,
		FILESYNC_SETTINGS => File::Spec->catfile($home, 'none.json'),
		%{$env},
	);
	my $lib = File::Spec->rel2abs('lib');
	my $bin = File::Spec->rel2abs(File::Spec->catfile('bin', $program));
	# A list-form pipe open: no shell sees the arguments here either.
	my $errors = File::Spec->catfile($home, 'stderr');
	open my $saved, '>&', \*STDERR or die "Cannot save stderr: $!";
	open STDERR, '>', $errors or die "Cannot redirect stderr: $!";
	open my $out, '-|', $^X, "-I$lib", $bin, @args or die "Cannot run $bin: $!";
	my $text = do { local $/; <$out> } // '';
	close $out;
	my $status = $? >> 8;
	open STDERR, '>&', $saved or die "Cannot restore stderr: $!";
	open my $fh, '<', $errors or die "Cannot read $errors: $!";
	$text .= do { local $/; <$fh> } // '';
	close $fh;
	return ($text, $status);
}

# ===========================================================================
# Command injection
# ===========================================================================

subtest 'SSH_ORIGINAL_COMMAND: shell metacharacters are refused, never run' => sub {
	# Exploit: an attacker holding a client key asks sshd to run a command of
	# their choosing.  sshd runs the forced command instead and passes what
	# was asked in SSH_ORIGINAL_COMMAND; a server that interpolated it into
	# a shell, or trusted its flags, would run the attacker's code or serve
	# another repo.  Each payload would create the marker file if any part of
	# it reached a shell.
	local %ENV;
	my ($root) = new_root();
	my $marker = File::Spec->catfile(scratch(), $CONFIG{marker});
	my $pinned = "$CONFIG{program} --repo $CONFIG{repo} --client $CONFIG{client} --role $CONFIG{role}";
	my @payloads = (
		"$pinned; touch $marker",
		"$pinned | touch $marker",
		"$pinned && touch $marker",
		"$pinned `touch $marker`",
		"$pinned \$(touch $marker)",
		"touch $marker",
		"sh -c 'touch $marker'",
		"$pinned --root /etc",
		"$pinned --repo other",
		"$pinned --repo=$CONFIG{repo}\n--client=intruder",
	);
	for my $payload (@payloads) {
		my ($output, $status) = run_program('filesync-server', { SSH_ORIGINAL_COMMAND => $payload, FILESYNC_ROOT => $root },
			'--repo', $CONFIG{repo}, '--client', $CONFIG{client}, '--role', $CONFIG{role});
		(my $shown = $payload) =~ s/\n/\\n/g;
		isnt($status, 0, "refused: $shown");
		like($output, qr/filesync-server: (?:unexpected|the remote command)/, '... with the forced-command reason');
		ok(!-e $marker, '... and nothing was executed');
	}
};

subtest 'validate_forced_command: each refusal reason, exactly' => sub {
	# The same check in-process, so each reason is pinned to its message.
	local %ENV;
	my %pinned = (repo => $CONFIG{repo}, client => $CONFIG{client}, role => $CONFIG{role});
	my $check = sub { (App::FileSync::Server::validate_forced_command($_[0], \%pinned))[1] };
	is($check->('/bin/sh -c id'), message('forced.program', { program => '/bin/sh' }), 'another program');
	is($check->("$CONFIG{program} ;id"), message('forced.argument', { token => ';id' }), 'a token that is not a flag');
	is($check->("$CONFIG{program} --root=/"), message('forced.flag', { flag => 'root' }), 'a flag the client may not set');
	is($check->("$CONFIG{program} --repo"), message('forced.no_value', { flag => 'repo' }), 'a flag with no value');
	is($check->("$CONFIG{program} --repo=../etc"), message('forced.pinned', { field => 'repo', value => '../etc', expected => $CONFIG{repo} }), 'another repo');
	is($check->("$CONFIG{program} --proto=$CONFIG{other_proto}"), message('forced.proto', { proto => $CONFIG{other_proto} }), 'another protocol');
	is_deeply([ App::FileSync::Server::validate_forced_command("$CONFIG{program} --repo $CONFIG{repo} --proto=$CONFIG{proto}", \%pinned) ], [ 1, undef ], 'the pinned values themselves are accepted');
};

subtest 'Ids that would become shell or path syntax are refused' => sub {
	# Exploit: a repo name or client id becomes a directory name and an
	# argument on the remote command line; "; rm -rf ~" or "../x" there
	# would be code or traversal.
	local %ENV;
	for my $hostile (';id', '|id', '`id`', '$(id)', '&id', "a\nid", 'a b', '../etc', '-oProxyCommand=x', "pc\x00", '*') {
		my ($ok) = validate_client_id($hostile);
		ok(!$ok, 'client id ' . printable($hostile) . ' is refused');
		($ok) = validate_repo_name($hostile);
		ok(!$ok, '... and as a repo name');
	}
};

subtest 'SSH transport: hostile fields are refused before ssh starts' => sub {
	# Exploit: a config file edited by someone else names a "server" or
	# option that ssh would read as an option (-oProxyCommand) or that a
	# remote shell would split.  Nothing may reach the spawn.
	local %ENV;
	my $spawned = 0;
	my $guard = mock_scoped 'App::FileSync::Transport::SSH::_spawn' => sub { $spawned++; return { pid => 0 } };
	my %good = (server => 'host', repo => $CONFIG{repo}, client => $CONFIG{client});
	for my $bad ([ server => '-oProxyCommand=touch /tmp/x' ], [ server => 'host;id' ], [ server => 'host id' ],
			[ repo => '$(id)' ], [ client => '`id`' ], [ server_command => '-e' ], [ server_command => 'a;b' ],
			[ port => '22;id' ], [ known_hosts => "a\nb" ], [ identity => "a\0b" ], [ extra_args => [ "a\nb" ] ]) {
		my ($field, $value) = @{$bad};
		ok(defined error_of(sub { App::FileSync::Transport::SSH->new(%good, $field => $value) }), "$field " . printable(ref $value ? $value->[0] : $value) . ' is refused');
	}
	is($spawned, 0, 'ssh was never started');
};

# ===========================================================================
# Path traversal
# ===========================================================================

subtest 'Paths from the wire cannot leave the repo' => sub {
	# Exploit: a client sends a manifest or put naming a path outside the
	# master; the server would read or overwrite it.  Each must be refused
	# by validate_relpath and by Store::abs_path, which every server file
	# access passes through.
	local %ENV;
	my ($root, $store) = new_root();
	my @hostile = (
		$CONFIG{traversal}, 'a/../../etc/passwd', '..', '../', '/etc/passwd', '//server/share/x',
		'C:\\Windows\\win.ini', 'C:x', '..\\..\\etc', "a\0/../../etc/passwd", "a\0", "a/\0/b",
		'a//b', './a', 'a/./b', "a\n/../b", "a\r", 'a/', '',
	);
	for my $path (@hostile) {
		my ($ok, $reason) = validate_relpath($path);
		ok(!$ok, 'refused: ' . printable($path));
		throws_ok { $store->abs_path($path) } qr/\AUnsafe path /, '... by abs_path too';
	}
};

subtest 'Encoded traversal stays literal: nothing decodes it' => sub {
	# Exploit: "%2e%2e%2f" or an overlong UTF-8 "." (\xC0\xAE) slips past a
	# check and is decoded into "../" later.  Nothing in App::FileSync URL-
	# or UTF-8-decodes a path, so these are ordinary names and must land
	# inside the master, under exactly that name.
	local %ENV;
	my ($root, $store) = new_root();
	my $master = $store->master_dir();
	for my $literal ('%2e%2e%2fetc%2fpasswd', '%00', '..%00', "\xc0\xae\xc0\xae", "\xe2\x88\x95etc", '...', '.. ') {
		my ($ok) = validate_relpath($literal);
		ok($ok, 'a literal name: ' . printable($literal));
		my $abs = $store->abs_path($literal);
		is(File::Spec->catfile($master, $literal), $abs, '... resolved inside the master, unchanged');
	}
};

subtest 'Conflict copies cannot be steered out of their directory' => sub {
	# Exploit: the client id is part of a conflict copy's name; an id of
	# "../../x" or with a slash would place the copy elsewhere.
	local %ENV;
	for my $id ('../../etc/cron.d/x', 'a/b', "a\0b", 'a\\b', ';rm -rf ~') {
		my $name = conflict_name('dir/report.txt', $id, 0);
		like($name, qr{\Adir/report\.conflict-[A-Za-z0-9._-]+-19700101T000000Z\.txt\z}, 'id ' . printable($id) . ' is flattened');
		my ($ok) = validate_relpath($name);
		ok($ok, '... and the copy is a valid path');
	}
};

# ===========================================================================
# Reflected output (the terminal's XSS)
# ===========================================================================

subtest 'printable: every terminal control is made visible' => sub {
	# Exploit: text from another machine carries escape sequences; printed
	# raw, they retitle the window, clear the screen, move the cursor to
	# rewrite earlier lines, or (bidi override) make "x\x{202E}fdp.exe"
	# display as "xexe.pdf".
	local %ENV;
	for my $name (qw(esc_title esc_clear csi_8bit csi_utf8 rlo)) {
		my $shown = printable("a$CONFIG{$name}b");
		ok(!has_control($shown), "$name is neutralised");
		like($shown, qr/\\x\{[0-9a-f]+\}/, '... and shown as an escape');
	}
	is(printable("a\rb"), 'a\x{d}b', 'a carriage return cannot overwrite the line');
	is(printable("a\x{202E}b"), "a\\x{202e}b", 'a character-string override too');
	is(printable("tab\tand\nnewline"), "tab\tand\nnewline", 'tab and newline are kept');
	is(printable("caf\xc3\xa9 \xf0\x9f\x98\x80"), "caf\xc3\xa9 \xf0\x9f\x98\x80", 'other UTF-8 is untouched');
	is(printable($CONFIG{xss}), $CONFIG{xss}, 'markup is not special on a terminal');
	is(printable(undef), undef, 'undef stays undef');
	returns_ok(printable("\e"), { type => 'string' }, 'a string, always');
};

subtest 'filesync-admin log does not replay a hostile client\'s escapes' => sub {
	# Exploit, end to end: a client holding a key sends a request for a path
	# like "x\e]0;...\a"; the server refuses it and journals the error, which
	# quotes the path.  The administrator later runs "filesync-admin log".
	# Old: the escape sequences reached the administrator's terminal intact.
	local %ENV;
	my ($root, $store) = new_root();
	my $hostile = join '', 'x', @CONFIG{qw(esc_title esc_clear csi_8bit csi_utf8 rlo)}, 'y';
	$store->journal({ action => 'session', client => $CONFIG{client}, result => 'error', exit => 1,
		error => message('server.unplanned', { what => message('server.op.read'), path => $hostile }) });
	my ($output, $status) = run_program('filesync-admin', { FILESYNC_ROOT => $root }, 'log', $CONFIG{repo});
	is($status, 0, 'the log is shown');
	like($output, qr/unplanned path 'x\\x\{1b\}/, 'the path is there, made visible');
	ok(!has_control($output =~ s/\n//gr), 'no control sequence reaches the terminal');
	verbose($output);
};

subtest 'JSON output carries no raw control characters' => sub {
	# The --json outputs and every protocol frame go through json_encode; a
	# control character in a value must be escaped there, not emitted.
	local %ENV;
	my $json = json_encode({ path => "a$CONFIG{esc_clear}\r\n\tb" });
	ok($json !~ /[\x00-\x1f]/, 'C0 controls are escaped');
	is(json_decode($json)->{path}, "a$CONFIG{esc_clear}\r\n\tb", '... and decode back exactly');
};

# ===========================================================================
# CRLF: frame splitting and journal forging
# ===========================================================================

subtest 'CR/LF cannot split a frame or forge a journal record' => sub {
	# Exploit: the protocol and the journal are one JSON object per line.
	# A value containing "\n{...}" would, if written raw, add a forged frame
	# or a fake journal event (say, a successful sync that never happened).
	local %ENV;
	my $forged = qq(x"}\n{"action":"session","result":"ok","exit":0}\r\n);
	my $line = json_encode({ error => $forged });
	is(scalar(() = $line =~ /\n/g), 0, 'the frame stays one line');

	my ($root, $store) = new_root();
	$store->journal({ action => 'session', result => 'error', exit => 1, error => $forged });
	my $events = App::FileSync::Admin->new(root => $root, logger => Pen::Logger->new())->journal_read(repo => $CONFIG{repo});
	is(scalar @{$events}, 1, 'one event was written, not two');
	is($events->[0]{error}, $forged, '... holding the text as given');
	for my $value ("pc\r\nrole: replica", "pc\n") {
		ok(!(validate_client_id($value))[0], 'a CR/LF in an id is refused: ' . printable($value));
	}
	ok(!(validate_relpath("a\r\nb"))[0], 'and in a path');
};

# ===========================================================================
# Naive validation (the taint-untainting class)
# ===========================================================================

subtest 'Validators are anchored and ASCII-only' => sub {
	# Exploit: a check written /^[a-z]+$/ accepts "ok\n" (the $ matches
	# before a final newline), and \d accepts other scripts' digits, which
	# Perl numifies as 0.  An untainting regex with either flaw lets the
	# payload after the newline, or a disguised number, through.
	local %ENV;
	ok(!(validate_client_id("pc\n"))[0], 'an id with a trailing newline');
	ok(!(validate_repo_name("docs\nmore"))[0], 'a repo name with an embedded one');
	throws_ok { parse_since("1\n") } qr/\ABad --since/, 'an epoch with a trailing newline';
	throws_ok { parse_since("\x{0661}\x{0662}") } qr/\ABad --since/, 'Arabic-Indic digits';
	my %pinned = (repo => $CONFIG{repo}, client => $CONFIG{client}, role => $CONFIG{role});
	ok(!(App::FileSync::Server::validate_forced_command("$CONFIG{program} --REPO=$CONFIG{repo}", \%pinned))[0], 'a flag in another case is not the pinned one');
	ok(!(App::FileSync::Server::validate_forced_command("$CONFIG{program} --repo=$CONFIG{repo}x", \%pinned))[0], 'a prefix of the pinned value is not enough');
	ok(!(App::FileSync::Server::validate_forced_command("$CONFIG{program} --proto=$CONFIG{proto}.0", \%pinned))[0], 'a protocol equal as a number is still refused');
};

# ===========================================================================
# CGI deployment: the programs ignore a web server's environment
# ===========================================================================

subtest 'A CGI-style environment is not an input' => sub {
	# Exploit: someone drops a program into cgi-bin.  The web server passes
	# the request in QUERY_STRING, PATH_INFO, CONTENT_LENGTH and HTTP_*
	# variables; a program that read any of them would let a web request
	# pick the repo, client or root.  They must be ignored: with no argv the
	# server refuses for lack of --repo, whatever the request says.
	local %ENV;
	my %cgi = (
		GATEWAY_INTERFACE => 'CGI/1.1',
		REQUEST_METHOD    => 'POST',
		QUERY_STRING      => "repo=$CONFIG{repo}&client=$CONFIG{client}&role=$CONFIG{role}&root=/",
		PATH_INFO         => "/$CONFIG{traversal}",
		CONTENT_LENGTH    => length($CONFIG{xss}),
		HTTP_USER_AGENT   => "$CONFIG{esc_clear}() { :; }; touch /tmp/$CONFIG{marker}",
		HTTP_REFERER      => "http://x/\r\nSet-Cookie: a=b",
		HTTP_COOKIE       => 'repo=other',
	);
	my ($output, $status) = run_program('filesync-server', \%cgi);
	isnt($status, 0, 'the server does not start a session');
	like($output, qr/--repo/, '... and asks for --repo: nothing came from the request');
	ok(!has_control($output =~ s/\n//gr), 'no request header is reflected raw');
};

done_testing();
