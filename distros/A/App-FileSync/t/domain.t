#!/usr/bin/env perl
# Domain tests: equivalence partitioning and boundary value analysis of each
# public input that has a documented domain.  Every parameter gets its own
# subtest, which takes one representative from each valid and invalid
# partition, then the exact edges of every limit (at it, one below, one past).
#
# Domains covered (see each routine's API SPECIFICATION):
#
#	validate_relpath    path: bytes 1 .. 4096, components 1 .. 255 bytes,
#	                    relative, "/"-separated, no NUL / control / "\"
#	validate_*_id       value: 1 .. 64 characters of [A-Za-z0-9._-], not
#	                    starting with ".", "_" or "-"
#	parse_since/until   value: undef, 1 .. 15 ASCII digits, or a real
#	                    YYYY-MM-DD from 1970-01-01 to 9999-12-31
#	conflict_name       path x client id x epoch: name at most 200 bytes
#	check_delete_limit  deletions, base_size, max_deletes >= 0;
#	                    max_delete_percent 0 .. 100
#	Delta::block_size   size: undef or >= 0
#	SSH->new            port 1 .. 65535; role; host_key_checking; server
#	parse_locale        locale: ll, lll, ll_CC, LL (a country), with any
#	                    .codeset or @modifier
#	Settings::logger    level: one of @VALID_LEVELS, any case
#	Protocol            payload length 0 .. $MAX_WIRE; line .. $MAX_LINE
#	Ignore              patterns and paths in any bytes or characters
#
# Text is written with escapes, so this file stays ASCII.
use strict;
use warnings;

use Encode ();
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use Readonly;
use Test::Mockingbird;
use Test::Most;
use Test::Returns;

use App::FileSync::Platform;
use App::FileSync;
use App::FileSync::Constants qw($MAX_DELETES $MAX_DELETE_PERCENT $MAX_DELTA_BLOCK $MAX_ID_LENGTH $MAX_PERCENT $SECONDS_PER_DAY);
use App::FileSync::Delta;
use App::FileSync::I18N qw(message strip_location);
use App::FileSync::Ignore;
use App::FileSync::Merge;
use App::FileSync::Protocol;
use App::FileSync::Settings;
use App::FileSync::Transport::SSH;

Readonly my %CONFIG => (
	path_bytes      => $App::FileSync::MAX_PATH_BYTES,	# 4096
	component_bytes => $App::FileSync::MAX_COMPONENT_BYTES,	# 255
	conflict_bytes  => 200,	# documented cap on a conflict copy's name
	epoch_digits    => 15,
	max_port        => 65_535,
	wire_limit      => 8,	# $MAX_WIRE, shrunk for the test
	line_limit      => 16,	# $MAX_LINE, shrunk for the test
	kib             => 1024,
	epoch           => 1_792_627_200,	# 2026-10-22T00:00:00Z
	percent_known   => 100,
	small_repo      => 5,
	piece           => 240,	# 17 of these and 16 slashes are 4096 bytes
	pieces          => 17,
	seen            => 'pc-1',
);

# Text partitions, as bytes (what the scanner reads from disk) and as Perl
# characters (what a caller may pass in).
Readonly my %TEXT => (
	umlaut => "M\x{fc}ller-Stra\x{df}e",	# Latin-1 range
	emoji  => "\x{1F468}\x{200D}\x{1F469}\x{200D}\x{1F467}",	# family: a ZWJ sequence
	zalgo  => "Z\x{336}\x{301}\x{352}a\x{334}\x{30D}l\x{335}g\x{337}o",
	rtl    => "invoice\x{202E}fdp.exe",	# RIGHT-TO-LEFT OVERRIDE
	hebrew => "\x{5E9}\x{5DC}\x{5D5}\x{5DD}",
);

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub verbose { diag(@_) if $ENV{TEST_VERBOSE}; return }
sub bytes_of { my ($text) = @_; return Encode::encode_utf8($text) }

# Purpose: the bytes a name has on disk, whichever form it is in.
sub on_disk { my ($text) = @_; return utf8::is_utf8($text) ? Encode::encode_utf8($text) : $text }

# Purpose: a printable ASCII form of any value, for test names.
sub shown {
	my ($value) = @_;
	return 'undef' unless defined $value;
	return join '', map { /[\x20-\x7e]/ ? $_ : sprintf('\\x{%x}', ord) } split //, $value;
}

# Purpose: the reason validate_relpath gives, or undef when it accepts.
sub path_reason {
	my ($path) = @_;
	my ($ok, $reason) = App::FileSync::validate_relpath($path);
	return $ok ? undef : $reason;
}

sub id_reason {
	my ($value) = @_;
	my ($ok, $reason) = App::FileSync::validate_client_id($value);
	return $ok ? undef : $reason;
}

# Purpose: the error text of $code, without its location, or undef.
sub error_of {
	my ($code) = @_;
	local $@;
	return eval { $code->(); 1 } ? undef : strip_location($@);
}

# Purpose: a Protocol reading $bytes from a real file (read_bytes uses sysread,
# which in-memory handles do not support).
sub protocol_from {
	my ($bytes) = @_;
	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), 'wire');
	open my $fh, '>', $path or die "Cannot write $path: $!";
	binmode $fh;
	print {$fh} $bytes;
	close $fh;
	open my $in, '<', $path or die "Cannot read $path: $!";
	open my $out, '>', File::Spec->devnull() or die "Cannot open the null device: $!";
	return App::FileSync::Protocol->new(in => $in, out => $out);
}

# Purpose: build an SSH transport without starting ssh, and return its argv.
sub ssh_command {
	my (%args) = @_;
	my $guard = mock_scoped 'App::FileSync::Transport::SSH::_spawn' => sub { return { pid => 0 } };
	my $ssh = App::FileSync::Transport::SSH->new(server => 'host', repo => 'docs', client => 'pc', %args);
	$ssh->{closed} = 1;	# nothing was started, so there is nothing to close
	return $ssh->command();
}

sub limit {
	my (%args) = @_;
	return App::FileSync::Merge::check_delete_limit(%args);
}

# ===========================================================================
# validate_relpath
# ===========================================================================

subtest 'validate_relpath: equivalence partitions' => sub {
	my %rejected = (
		'path.missing'          => undef,
		'path.not_text'         => [ 'a' ],
		'path.empty'            => '',
		'path.absolute'         => '/etc/passwd',
		'path.drive'            => 'C:x',
		'path.backslash'        => 'a\\b',
		'path.nul'              => "a\0b",
		'path.control'          => "a\tb",
		'path.empty_component'  => 'a//b',
		'path.dot_component'    => 'a/./b',
		'path.parent_component' => 'a/../b',
	);
	for my $key (sort keys %rejected) {
		is(path_reason($rejected{$key}), message($key), "$key: the documented reason");
	}
	is(path_reason('docs/report.txt'), undef, 'a typical relative path is valid');
	is(path_reason('.hidden/x'), undef, 'a dot file is valid (only "." and ".." are not)');
	is(path_reason("a\x7f"), message('path.control'), 'DEL is a control character');
	is(path_reason("a\x{80}"), undef, 'a C1 byte is not: it is part of UTF-8');
};

subtest 'validate_relpath: length boundaries' => sub {
	my ($max, $piece) = @CONFIG{qw(path_bytes component_bytes)};
	is(path_reason('a'), undef, 'one byte (the minimum)');
	is(path_reason('a' x $piece), undef, "a component of $piece bytes");
	is(path_reason('a' x ($piece + 1)), message('path.component_too_long'), '... one more is too long');

	my $exact = join('/', ('a' x $CONFIG{piece}) x $CONFIG{pieces});
	is(length $exact, $max, "the probe is $max bytes");
	is(path_reason($exact), undef, "exactly $max bytes is valid");
	is(path_reason($exact . 'b'), message('path.too_long'), '... one more is too long');
	is(path_reason(substr($exact, 1)), undef, '... one fewer is valid');

	# Combinatorial: every component at its limit, the path one byte under
	# its own; then one more component tips the path over.
	my $count = int(($max + 1) / ($piece + 1));
	my $both = join('/', ('c' x $piece) x $count);
	is(length $both, $max - 1, "$count maximal components make " . ($max - 1) . ' bytes');
	is(path_reason($both), undef, '... which is valid');
	is(path_reason("$both/cc"), message('path.too_long'), '... and two bytes more is too long, not a long component');
};

subtest 'validate_relpath: multibyte partitions (limits are in bytes)' => sub {
	for my $name (sort keys %TEXT) {
		my $chars = $TEXT{$name};
		is(path_reason("dir/$chars.txt"), undef, "$name as characters is valid");
		is(path_reason(bytes_of("dir/$chars.txt")), undef, "$name as UTF-8 bytes is valid");
	}

	# A 4-byte emoji: 63 of them are 252 bytes, 64 are 256.
	my $emoji = "\x{1F600}";
	my $fits = int($CONFIG{component_bytes} / length bytes_of($emoji));
	is(path_reason($emoji x $fits), undef, "$fits emoji as characters fit a component");
	is(path_reason(bytes_of($emoji x $fits)), undef, '... and as bytes');
	is(path_reason($emoji x ($fits + 1)), message('path.component_too_long'), 'one more is too long as characters');
	is(path_reason(bytes_of($emoji x ($fits + 1))), message('path.component_too_long'), '... the same as bytes');

	# Old: a character string was measured in characters, so 1100 emoji
	# (4400 bytes) passed the 4096-byte limit.
	my $long = join('/', ($emoji x $fits) x $CONFIG{pieces});
	cmp_ok(length bytes_of($long), '>', $CONFIG{path_bytes}, 'a path of emoji over the byte limit');
	is(path_reason($long), message('path.too_long'), '... is too long even though it has fewer characters');
};

# ===========================================================================
# validate_repo_name / validate_client_id
# ===========================================================================

subtest 'validate_*_id: equivalence partitions' => sub {
	my $what = message('id.client_id');
	is(id_reason(undef), message('id.missing', { what => $what }), 'undef: missing');
	is(id_reason({}), message('id.not_text', { what => $what }), 'a reference: not text');
	is(id_reason(''), message('id.empty', { what => $what }), 'empty');
	for my $good (qw(pc 0 laptop-2 a.b a_b A9)) {
		is(id_reason($good), undef, "'$good' is valid");
	}
	for my $bad ('.hidden', '-x', '_x', 'a b', 'a/b', '../etc', "a\n", 'a:b', 'a@b') {
		is(id_reason($bad), message('id.bad', { what => $what, value => $bad }), "'" . shown($bad) . "' is a bad id");
	}
	my ($ok, $reason) = App::FileSync::validate_repo_name('../etc');
	is($reason, message('id.bad', { what => message('id.repo_name'), value => '../etc' }), 'a repo name names itself in the reason');
	returns_ok([ App::FileSync::validate_repo_name('docs') ], { type => 'arrayref', min => 2, max => 2 }, 'two values, always');
};

subtest 'validate_*_id: length boundaries' => sub {
	my $what = message('id.client_id');
	is(id_reason('a'), undef, 'one character (the minimum)');
	is(id_reason('a' x $MAX_ID_LENGTH), undef, "$MAX_ID_LENGTH characters (the maximum)");
	is(id_reason('a' x ($MAX_ID_LENGTH - 1)), undef, 'one fewer');
	is(id_reason('a' x ($MAX_ID_LENGTH + 1)), message('id.too_long', { what => $what }), 'one more is too long');
	is(id_reason('.' x ($MAX_ID_LENGTH + 1)), message('id.too_long', { what => $what }), 'length is checked before the alphabet');
};

subtest 'validate_*_id: multibyte partitions are outside the alphabet' => sub {
	my $what = message('id.client_id');
	my $bad_prefix = message('id.bad', { what => $what, value => '' }) =~ s/''\z/'/r;
	my $too_long = message('id.too_long', { what => $what });
	for my $name (sort keys %TEXT) {
		for my $form ([ characters => $TEXT{$name} ], [ bytes => bytes_of($TEXT{$name}) ]) {
			my ($kind, $value) = @{$form};
			my $reason = id_reason($value);
			ok(defined $reason, "$name as $kind is refused");
			like($reason // '', qr/\A(?:\Q$bad_prefix\E|\Q$too_long\E)/, '... as a bad or overlong id, not a crash');
		}
	}
	is(id_reason("pc\x{0660}"), message('id.bad', { what => $what, value => "pc\x{0660}" }), 'an Arabic-Indic digit is not 0-9');
};

# ===========================================================================
# parse_since / parse_until
# ===========================================================================

subtest 'parse_since: epoch partition and its digit boundary' => sub {
	is(App::FileSync::parse_since(undef), undef, 'undef: no cutoff');
	is(App::FileSync::parse_since('0'), 0, '0: the start of the epoch');
	is(App::FileSync::parse_since($CONFIG{epoch}), $CONFIG{epoch}, 'a typical epoch');
	my $longest = '9' x $CONFIG{epoch_digits};
	is(App::FileSync::parse_since($longest), $longest, "$CONFIG{epoch_digits} digits (the maximum)");
	for my $bad ('9' x ($CONFIG{epoch_digits} + 1), '', '-1', '1.5', '1e9', ' 1', "1\n", "\x{0661}", "\x{FF11}") {
		throws_ok { App::FileSync::parse_since($bad) } qr/\A\QBad --since '$bad' (use YYYY-MM-DD or an epoch)\E/, "'" . shown($bad) . "' is refused";
	}
	throws_ok { App::FileSync::parse_since('x', '--after') } qr/\ABad --after 'x'/, 'the option name is the one given';
};

subtest 'parse_since: date partition and calendar boundaries' => sub {
	is(App::FileSync::parse_since('1970-01-01'), 0, '1970-01-01 (the minimum)');
	is(App::FileSync::parse_since('1970-01-02'), $SECONDS_PER_DAY, 'one day later');
	is(App::FileSync::parse_since('2026-10-22'), $CONFIG{epoch}, 'a typical date');
	ok(defined App::FileSync::parse_since('9999-12-31'), '9999-12-31 (the maximum)');
	is(App::FileSync::parse_since('2024-02-29'), App::FileSync::parse_since('2024-02-28') + $SECONDS_PER_DAY, 'a leap day');
	is(App::FileSync::parse_since('2000-02-29'), App::FileSync::parse_since('2000-02-28') + $SECONDS_PER_DAY, 'a leap day in a 400th year');
	is(App::FileSync::parse_since('2026-12-31') + $SECONDS_PER_DAY, App::FileSync::parse_since('2027-01-01'), 'the last day of a year');

	# Old: "1969-12-31" gave -86400, and a year below 1000 was read as a
	# rolling century, so "0050-01-01" meant 2050 and "0999-01-01" 2899.
	for my $bad (qw(1969-12-31 0050-01-01 0999-01-01 0000-01-01 2023-02-29 1900-02-29 2026-02-30 2026-04-31
			2026-13-01 2026-00-10 2026-01-00 2026-01-32 2026-1-01 2026-01-1 26-01-01 2026/01/01 20260101T000000Z)) {
		throws_ok { App::FileSync::parse_since($bad) } qr/\A\QBad --since '$bad'\E/, "'$bad' is refused";
	}
};

subtest 'parse_until: a date reaches the last second of its day' => sub {
	is(App::FileSync::parse_until(undef), undef, 'undef: no cutoff');
	is(App::FileSync::parse_until('1970-01-01'), $SECONDS_PER_DAY - 1, 'the minimum date');
	is(App::FileSync::parse_until('2026-10-22'), $CONFIG{epoch} + $SECONDS_PER_DAY - 1, 'a typical date');
	is(App::FileSync::parse_until($CONFIG{epoch}), $CONFIG{epoch}, 'an epoch is exact');
	is(App::FileSync::parse_until('0'), 0, '... including 0');
	throws_ok { App::FileSync::parse_until('2026-02-30') } qr/\A\QBad --until '2026-02-30'\E/, 'the same invalid partition, named --until';
	cmp_ok(App::FileSync::parse_until('2026-10-22'), '<', App::FileSync::parse_since('2026-10-23'), 'until a day is before since the next');
};

# ===========================================================================
# conflict_name
# ===========================================================================

subtest 'conflict_name: path partitions' => sub {
	my $name = sub { App::FileSync::conflict_name($_[0], 'pc', 0) };
	is($name->('a.txt'), 'a.conflict-pc-19700101T000000Z.txt', 'a typical name keeps its extension');
	is($name->('dir/sub/a.txt'), 'dir/sub/a.conflict-pc-19700101T000000Z.txt', 'the directory is kept');
	is($name->('Makefile'), 'Makefile.conflict-pc-19700101T000000Z', 'no extension');
	is($name->('.bashrc'), '.bashrc.conflict-pc-19700101T000000Z', 'a dot file is a stem, not an extension');
	is($name->('a.tar.gz'), 'a.tar.conflict-pc-19700101T000000Z.gz', 'only the last extension moves');
};

subtest 'conflict_name: client id partitions' => sub {
	my $name = sub { App::FileSync::conflict_name('a.txt', $_[0], 0) };
	like($name->(undef), qr/\Aa\.conflict-[A-Za-z0-9._-]+-19700101T000000Z\.txt\z/, 'undef: a placeholder id');
	is($name->('a/b c'), 'a.conflict-a_b_c-19700101T000000Z.txt', 'characters outside the alphabet are flattened');
	unlike($name->('/'), qr/conflict--/, 'an id of nothing but bad characters still names something');
	like($name->($TEXT{umlaut}), qr/\Aa\.conflict-M_ller-Stra_e-/, 'non-ASCII in an id is flattened');
};

subtest 'conflict_name: byte boundaries and multibyte stems' => sub {
	my $max = $CONFIG{conflict_bytes};
	my $length = sub { length on_disk($_[0] =~ m{([^/]+)\z} ? $1 : $_[0]) };
	my $tail = length('.conflict-pc-19700101T000000Z.txt');
	my $fits = 'a' x ($max - $tail);
	is(App::FileSync::conflict_name("$fits.txt", 'pc', 0), "$fits.conflict-pc-19700101T000000Z.txt", 'a stem that just fits is kept whole');
	is($length->(App::FileSync::conflict_name("${fits}b.txt", 'pc', 0)), $max, 'one byte more is trimmed to the limit');

	# Combinatorial: the longest id with a long extension and a long stem.
	my $long_id = 'i' x $MAX_ID_LENGTH;
	my $result = App::FileSync::conflict_name(('s' x $CONFIG{component_bytes}) . '.' . ('e' x $max), $long_id, 0);
	cmp_ok($length->($result), '<=', $CONFIG{component_bytes}, 'long id, stem and extension together still make a creatable name');

	# Old: a character string was cut by characters, so 100 emoji (400
	# bytes) made a 433-byte name that no filesystem would create.
	for my $form ([ characters => "\x{1F600}" x 100 ], [ bytes => bytes_of("\x{1F600}" x 100) ]) {
		my ($kind, $stem) = @{$form};
		my $made = App::FileSync::conflict_name("$stem.txt", 'pc', 0);
		cmp_ok($length->($made), '<=', $max, "an emoji stem as $kind fits in $max bytes");
		my $copy = $made;
		ok(utf8::is_utf8($copy) || utf8::decode($copy), '... and is still valid UTF-8');
		is(utf8::is_utf8($made) ? 1 : 0, $kind eq 'characters' ? 1 : 0, '... in the form it was given');
	}
	for my $name (qw(zalgo rtl hebrew)) {
		my $made = App::FileSync::conflict_name(($TEXT{$name} x 40) . '.txt', 'pc', 0);
		cmp_ok($length->($made), '<=', $max, "$name: within the limit");
		is(path_reason($made), undef, '... and a valid path');
	}
};

subtest 'conflict_name: epoch partition' => sub {
	like(App::FileSync::conflict_name('a', 'pc', 0), qr/-19700101T000000Z\z/, '0: the start of the epoch');
	like(App::FileSync::conflict_name('a', 'pc', $CONFIG{epoch}), qr/-20261022T000000Z\z/, 'a typical epoch');
	like(App::FileSync::conflict_name('a', 'pc', undef), qr/-\d{8}T\d{6}Z\z/a, 'undef: now');
};

# ===========================================================================
# Merge::check_delete_limit
# ===========================================================================

subtest 'check_delete_limit: deletions against max_deletes' => sub {
	is(limit(deletions => 0, base_size => 0), undef, 'none to delete');
	is(limit(deletions => $MAX_DELETES, base_size => $MAX_DELETES * $MAX_PERCENT), undef, "$MAX_DELETES (the default limit) is allowed");
	like(limit(deletions => $MAX_DELETES + 1, base_size => $MAX_DELETES * $MAX_PERCENT), qr/\Arefusing to delete \Q${\ ($MAX_DELETES + 1)}\E files \(limit is $MAX_DELETES\)/, '... one more is refused');
	is(limit(deletions => 1, base_size => 1, max_deletes => 1, max_delete_percent => $MAX_PERCENT), undef, 'a limit of one allows one');
	like(limit(deletions => 2, base_size => 2, max_deletes => 1, max_delete_percent => $MAX_PERCENT), qr/limit is 1\)/, '... and refuses two');
	is(limit(deletions => 1_000_000, base_size => 1_000_000, max_deletes => 0, max_delete_percent => 0), undef, 'both limits 0: unlimited');
	is(limit(deletions => 1_000_000, base_size => 1, force => 1), undef, 'force overrides every limit');
};

subtest 'check_delete_limit: deletions against max_delete_percent' => sub {
	my $known = $CONFIG{percent_known};
	my $allowed = int($known * $MAX_DELETE_PERCENT / $MAX_PERCENT);
	is(limit(deletions => $allowed, base_size => $known, max_deletes => 0), undef, "$allowed of $known ($MAX_DELETE_PERCENT%) is allowed");
	like(limit(deletions => $allowed + 1, base_size => $known, max_deletes => 0), qr/\Arefusing to delete \d+ of $known known files \(limit is $MAX_DELETE_PERCENT%\)/, '... one more is refused');
	is(limit(deletions => 1, base_size => $CONFIG{small_repo}, max_deletes => 0), undef, 'a small repo may always lose one file');
	ok(defined limit(deletions => 2, base_size => $CONFIG{small_repo}, max_deletes => 0), '... but not two');
	is(limit(deletions => $known, base_size => $known, max_deletes => 0, max_delete_percent => $MAX_PERCENT), undef, "$MAX_PERCENT% (the maximum) allows everything");
	is(limit(deletions => 1, base_size => 0), undef, 'an empty base: the percentage does not apply');
};

subtest 'check_delete_limit: invalid partitions' => sub {
	for my $bad ([ deletions => -1 ], [ base_size => -1 ], [ max_deletes => -1 ], [ max_delete_percent => -1 ],
			[ max_delete_percent => $MAX_PERCENT + 0.5 ], [ deletions => 1.5 ], [ deletions => 'many' ]) {
		my ($field, $value) = @{$bad};
		throws_ok { limit($field => $value) } qr/\AMerge::check_delete_limit: /, "$field => $value is refused";
	}
	lives_ok { limit(max_delete_percent => 0.5) } 'a fractional percentage is a number';
};

# ===========================================================================
# Delta::block_size
# ===========================================================================

subtest 'Delta::block_size: size partitions and boundaries' => sub {
	my $block = $App::FileSync::Delta::BLOCK;
	my $edge = $block * $App::FileSync::Delta::MAX_BLOCKS;
	is(App::FileSync::Delta::block_size(undef), $block, 'undef: the default block');
	is(App::FileSync::Delta::block_size(0), $block, '0 bytes');
	is(App::FileSync::Delta::block_size($edge), $block, "$edge bytes (the edge) still uses the default");
	for my $size ($edge + 1, $edge * 2, $edge * 16) {
		my $size_of = App::FileSync::Delta::block_size($size);
		cmp_ok($size_of, '>', $block, "$size bytes: a larger block");
		is($size_of % $CONFIG{kib}, 0, '... a whole number of KiB');
		cmp_ok(int(($size + $size_of - 1) / $size_of), '<=', $App::FileSync::Delta::MAX_BLOCKS, '... and at most MAX_BLOCKS of them');
	}
	is(App::FileSync::Delta::block_size(2**40), $MAX_DELTA_BLOCK, 'a terabyte: capped at MAX_DELTA_BLOCK');
};

# ===========================================================================
# Transport::SSH->new
# ===========================================================================

subtest 'SSH->new: port boundaries' => sub {
	my $bad = sub { qr/\A\QSSH transport: bad port '$_[0]'\E/ };
	for my $good (1, 22, $CONFIG{max_port}) {
		my $argv = ssh_command(port => $good);
		my ($at) = grep { $argv->[$_] eq '-p' } 0 .. $#{$argv};
		is($argv->[$at + 1], $good, "$good is passed to ssh");
	}
	ok(!grep({ $_ eq '-p' } @{ ssh_command(port => '') }), 'empty: no -p at all');
	for my $value (0, $CONFIG{max_port} + 1, 999_999, -1, '22a', ' 22', '2.2', "\x{0662}\x{0662}") {
		throws_ok { ssh_command(port => $value) } $bad->($value), "'" . shown($value) . "' is refused";
	}
};

subtest 'SSH->new: enumerated and patterned fields' => sub {
	lives_ok { ssh_command(role => $_) } "role $_" for qw(client replica);
	throws_ok { ssh_command(role => 'admin') } qr/\ASSH transport: bad role 'admin'/, 'an unknown role';
	lives_ok { ssh_command(host_key_checking => $_) } "host_key_checking $_" for qw(yes accept-new);
	throws_ok { ssh_command(host_key_checking => 'no') } qr/\ASSH transport: bad host_key_checking 'no'/, '"no" is outside the domain';
	for my $server (qw(host user@host 10.0.0.1 [::1] a)) {
		lives_ok { ssh_command(server => $server) } "server $server";
	}
	for my $server ('-oProxyCommand=x', 'host;rm', 'host ', '.host', 'host.', bytes_of("h\x{fc}st")) {
		throws_ok { ssh_command(server => $server) } qr/\ASSH transport: bad server /, "server '" . shown($server) . "' is refused";
	}
	throws_ok { ssh_command(server => '') } qr/\ASSH transport: no server given/, 'an empty server is missing';
	throws_ok { ssh_command(extra_args => [ "a\nb" ]) } qr/\ASSH transport: bad extra_args /, 'an extra argument with a newline';
	lives_ok { ssh_command(extra_args => [ bytes_of($TEXT{umlaut}) ]) } 'an extra argument may be any other bytes';
};

# ===========================================================================
# I18N::parse_locale
# ===========================================================================

subtest 'parse_locale: format partitions' => sub {
	my $parse = \&App::FileSync::I18N::parse_locale;
	my %cases = (
		'de'            => [ 'de', undef ],
		'de_DE'         => [ 'de', 'DE' ],
		'de-de'         => [ 'de', 'DE' ],
		'de_DE.UTF-8'   => [ 'de', 'DE' ],
		'ca_ES@valencia' => [ 'ca', 'ES' ],
		'eng'           => [ 'eng', undef ],
		'DE'            => [ undef, 'DE' ],
	);
	for my $locale (sort keys %cases) {
		is_deeply($parse->($locale), { language => $cases{$locale}[0], country => $cases{$locale}[1] }, "'$locale'");
	}
	my $nothing = { language => undef, country => undef };
	for my $none (undef, '', 'C', 'POSIX', 'C.UTF-8', 'e', 'engl', 'de_DEU', 'de_D', '1de', $TEXT{umlaut}, bytes_of($TEXT{emoji}), $TEXT{rtl}) {
		is_deeply($parse->($none), $nothing, "'" . shown($none) . "' names nothing");
	}
};

# ===========================================================================
# Settings::logger
# ===========================================================================

subtest 'Settings::logger: level partition' => sub {
	# An empty settings file, so only the level argument is in play.
	my $config = File::Spec->catfile(tempdir(CLEANUP => 1), 'settings.yml');
	open my $fh, '>', $config or die "Cannot write $config: $!";
	close $fh;
	my $valid = join(', ', @App::FileSync::Settings::VALID_LEVELS);
	for my $level ($App::FileSync::Settings::VALID_LEVELS[0], $App::FileSync::Settings::VALID_LEVELS[-1], 'Warning', 'ERROR') {
		lives_ok { App::FileSync::Settings::logger(config_file => $config, level => $level) } "'$level' is a level";
	}
	for my $level ('verbose', 'warnings', ' warn', $TEXT{umlaut}) {
		throws_ok { App::FileSync::Settings::logger(config_file => $config, level => $level) }
			qr/\A\QInvalid log_level '$level' (want $valid)\E/, "'" . shown($level) . "' is not";
	}
};

# ===========================================================================
# Protocol
# ===========================================================================

subtest 'Protocol read_data: payload length partition and boundary' => sub {
	local $App::FileSync::Protocol::MAX_WIRE = $CONFIG{wire_limit};
	my $max = $CONFIG{wire_limit};
	is(protocol_from('')->read_data({ len => 0 }), '', '0 bytes');
	is(protocol_from('')->read_data({}), '', 'no length: no payload');
	is(protocol_from('x' x $max)->read_data({ len => $max }), 'x' x $max, "$max bytes (the maximum)");
	for my $bad ($max + 1, -1, '1.0', '1e1', ' 1', "\x{0661}") {
		throws_ok { protocol_from('x' x ($max + 1))->read_data({ len => $bad }) } qr/\AProtocol: bad payload length/, "'" . shown($bad) . "' is refused";
	}
	throws_ok { protocol_from('x')->read_data({ len => 2 }) } qr/\AProtocol: connection closed by the peer/, 'a length past the end of the stream';
};

subtest 'Protocol read_line: line length boundary' => sub {
	local $App::FileSync::Protocol::MAX_LINE = $CONFIG{line_limit};
	is(protocol_from(('a' x ($CONFIG{line_limit} - 1)) . "\n")->read_line(), 'a' x ($CONFIG{line_limit} - 1), 'a line under the limit');
	is(protocol_from("\n")->read_line(), '', 'an empty line');
	is(protocol_from(bytes_of("\x{1F600}") . "\n")->read_line(), bytes_of("\x{1F600}"), 'multibyte bytes come back unchanged');
	is(protocol_from(('a' x $CONFIG{line_limit}) . "\n")->read_line(), 'a' x $CONFIG{line_limit}, 'a line at the limit');
	# Old: the limit was only checked between reads, so a line that ended
	# inside the same 64 KiB read passed however far over the limit it was.
	throws_ok { protocol_from(('a' x ($CONFIG{line_limit} + 1)) . "\n")->read_line() }
		qr/\AProtocol: a message from the peer is longer than $CONFIG{line_limit} bytes/, 'one byte past the limit';
};

# ===========================================================================
# Ignore
# ===========================================================================

subtest 'Ignore: patterns and paths in every character partition' => sub {
	for my $name (sort keys %TEXT) {
		for my $form ([ characters => $TEXT{$name} ], [ bytes => bytes_of($TEXT{$name}) ]) {
			my ($kind, $text) = @{$form};
			my $ignore = App::FileSync::Ignore->new(patterns => [ "$text*" ]);
			is($ignore->match("dir/${text}.bak"), 1, "$name as $kind: a glob on it matches");
			is($ignore->match('dir/other.bak'), 0, '... and nothing else');
		}
	}
	my $ignore = App::FileSync::Ignore->new(patterns => [ '*.log', "!$TEXT{umlaut}.log" ]);
	is($ignore->match("$TEXT{umlaut}.log"), 0, 'a negation in non-ASCII text');
	is(App::FileSync::Ignore->new(patterns => [ uc $TEXT{umlaut} ], case_insensitive => 1)->match(lc $TEXT{umlaut}), 1, 'case folding of characters');
	is(App::FileSync::Ignore->new(patterns => [])->match('x'), 0, 'no patterns: nothing ignored');
	is(App::FileSync::Ignore->new()->match(''), 0, 'an empty path is never ignored');
	throws_ok { App::FileSync::Ignore->new(patterns => '*.log') } qr/\AIgnore->new: /, 'patterns must be a list';
};

subtest 'No global state is disturbed' => sub {
	local $_ = 'sentinel';
	local $@ = 'sentinel';
	App::FileSync::validate_relpath($TEXT{emoji});
	App::FileSync::conflict_name("$TEXT{zalgo}.txt", 'pc', 0);
	eval { App::FileSync::parse_since('bad') };
	$@ = 'sentinel';
	App::FileSync::parse_since('2026-10-22');
	is($_, 'sentinel', '$_ is untouched');
	is($@, 'sentinel', '$@ is untouched by a successful parse');
};

done_testing();
