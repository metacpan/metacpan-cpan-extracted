#!/usr/bin/env perl
# t/alert-unit.t -- Database::BI::Alert called directly.
#
# t/alert.t runs script/bi-alert and t/alerts-panel.t the canvas panel; both
# take the common paths.  This file takes the rest: the measure functions
# nobody's threshold used, the fallbacks for a canvas missing a part, the
# clearing of a threshold without recovery, and every way a state or log
# file cannot be read or written.  The failures are forced without changing
# permissions (a file where a folder should be, a folder where the file
# should be, a replaced tempfile), so they hold as root and on Windows.

use strict;
use warnings;

use lib 'lib';

use Cwd ();
use File::Spec;
use File::Temp qw(tempdir);
use Mojo::File;
use Mojo::JSON qw(encode_json decode_json);
use Test::More;

# deliver's fork is replaced here, before Alert.pm is compiled, so a test can
# make it fail; otherwise it is the real one.
our $FORK;
BEGIN {
	no warnings 'once';
	*CORE::GLOBAL::fork = sub { $FORK ? $FORK->() : CORE::fork() };
}

use Database::BI::Alert qw(
	measures_of measure_results evaluate parse_duration iso
	load_state save_state load_log append_log deliver check_for
);

my $dir = tempdir(CLEANUP => 1);

sub files_in {
	my ($d) = @_;
	opendir(my $dh, $d) or return ();
	my @f = sort grep { !/\A\.\.?\z/ } readdir $dh;
	closedir $dh;
	return @f;
}

subtest 'operators and functions' => sub {
	is_deeply [ Database::BI::Alert::operators() ], [qw(eq ge gt le lt ne)], 'the six comparisons, sorted';
	is_deeply [ Database::BI::Alert::functions() ], [qw(count count_distinct sum avg min max)], 'the six functions';
};

subtest 'measures_of: where a canvas keeps its measures' => sub {
	is_deeply [ measures_of(undef) ], [], 'no canvas: none';
	is_deeply [ measures_of('text') ], [], 'not a hash: none';
	is_deeply scalar(measures_of({})), [], 'an arrayref in scalar context';

	my $own = { col => 'amount', fn => 'sum', as => 'total' };
	is_deeply [ measures_of({ measures => [$own], visuals => [ { measures => [ { as => 'other' } ] } ] }) ],
		[$own], "the canvas's own measures, not its visuals'";
	is_deeply [ measures_of({ measures => 'x', visuals => [ { measures => [$own] }, {} ] }) ],
		[$own], 'measures that are not a list: the visuals\', and a visual without any adds none';

	my @got = measures_of({
		measures => [ $own, { alias => 'rows', fn => 'count' }, { fn => 'count' }, 'not a hash' ],
		alerts   => { thresholds => [
			{ measure => 'big', fn => 'max', col => 'amount', op => 'gt', value => 1 },
			{ measure => 'big', fn => 'min', col => 'amount' },
			{ measure => 'total', fn => 'avg', col => 'amount' },
			{ measure => 'rows', fn => 'sum', col => 'amount' },
			{ measure => 'nofn' },
			{ fn => 'sum' },
			{ measure => 'whole', fn => 'count' },
			'not a hash',
		] },
	});
	is_deeply [ @got[4 .. $#got] ], [
		{ col => 'amount', fn => 'max', as => 'big' },
		{ col => '', fn => 'count', as => 'whole' },
	], 'a threshold adds its own measure once, never over one of that name (as or alias), and only with a function and a name';

	is_deeply [ measures_of({ alerts => 'x' }) ], [], 'alerts that are not a hash add nothing';
	is_deeply [ measures_of({ alerts => { thresholds => 'x' } }) ], [], 'nor do thresholds that are not a list';
};

subtest 'measure_results: every function' => sub {
	my @rows = (
		{ region => 'North', amount => 10 },
		{ region => 'South', amount => '2.5' },
		{ region => 'North', amount => 'n/a' },
		{ region => undef,   amount => undef },
		'not a hash',
	);
	my $r = measure_results([
		{ col => 'region', fn => 'count_distinct', as => 'regions' },
		{ col => 'amount', fn => 'sum', as => 'total' },
		{ col => 'amount', fn => 'avg', as => 'mean' },
		{ col => 'amount', fn => 'min', as => 'low' },
		{ col => 'amount', fn => 'max', as => 'high' },
		{ column => 'amount', func => 'max', alias => 'top' },
		{ col => 'amount', fn => 'max' },
		{ col => 'amount' },
		{ col => 'amount', fn => 'median', as => 'unknown' },
		{ fn => 'count', as => '' },
		'not a hash',
	], \@rows);
	is $r->{regions}, 3, 'count_distinct: North, South and the empty cells as one value';
	is $r->{total}, 12.5, 'sum reads only the numbers';
	is $r->{mean}, 6.25, 'avg over the numbers only';
	is $r->{low}, 2.5, 'min';
	is $r->{high}, 10, 'max';
	is $r->{top}, 10, 'the longer names column, func and alias';
	is $r->{amount_max}, 10, 'no alias: column_function';
	is $r->{amount_count}, 5, 'no function: a count of the rows';
	ok !exists $r->{unknown}, 'an unknown function gives nothing';
	ok !exists $r->{''}, 'an empty alias is skipped';
	is $r->{count}, 5, 'the count of rows is always there';

	my $none = measure_results([
		{ col => 'amount', fn => 'sum', as => 's' },
		{ col => 'amount', fn => 'avg', as => 'a' },
		{ col => 'amount', fn => 'min', as => 'lo' },
		{ col => 'amount', fn => 'max', as => 'hi' },
	], [ { amount => 'x' } ]);
	is $none->{s}, 0, 'a sum of no numbers is 0';
	is $none->{a}, 0, 'so is an average';
	ok !exists $none->{lo} && !exists $none->{hi}, 'a min or max of no numbers is left out';

	is measure_results([ { col => 'n', fn => 'max', as => 'm' } ], [ { n => 1 }, { n => 9 }, { n => 4 } ])->{m}, 9,
		'max finds a larger number after the first';
	is_deeply measure_results(undef, undef), { count => 0 }, 'nothing to work out: a count of 0';
	is measure_results([ { fn => 'sum', col => 'amount', as => 'count' } ], [ { amount => 7 } ])->{count}, 7,
		'a measure named count is not replaced by the row count';
};

subtest 'evaluate: clearing, naming and a bad operator' => sub {
	my $state = {};
	my $out = evaluate(id => 'abc', results => { total => 5 }, state => $state, now => 1000,
		checks => [ { alias => 'total', op => 'gt', value => 1 } ], multi => 1, keep => 1);
	is_deeply $out->{lines}, ['THRESHOLD CROSSED: [abc] total (5) gt 1'], 'several canvases: each line names its own';
	is $state->{alerts}{'abc|total:gt:1'}{since}, 1000, 'the crossing is remembered from now';

	$out = evaluate(id => 'abc', results => { total => 5 }, state => $state, now => 2000,
		checks => [ { alias => 'total', op => 'gt', value => 1 } ], keep => 1);
	is $state->{alerts}{'abc|total:gt:1'}{since}, 1000, 'still crossed: it keeps the time it started';
	is $state->{alerts}{'abc|total:gt:1'}{last_alert}, 2000, 'and when it was last said';

	$out = evaluate(id => 'abc', results => { total => 0 }, state => $state, now => 3000,
		checks => [ { alias => 'total', op => 'gt', value => 1 } ]);
	is_deeply $out->{lines}, [
		'Threshold not crossed: total (0) gt 1',
		'THRESHOLD CLEARED: total (0) gt 1; crossed since 1970-01-01T00:16:40Z',
	], 'without recovery, a cleared threshold says so in its lines';
	is_deeply $out->{recoveries}, [], 'and announces no recovery';
	ok !exists $state->{alerts}{'abc|total:gt:1'}, 'its entry is gone';
	is $out->{changed}, 1, 'which changed the state';

	$state = { alerts => { 'abc|total:gt:1' => {} } };
	$out = evaluate(id => 'abc', results => { total => 0 }, state => $state, now => 60,
		checks => [ { alias => 'total', op => 'gt', value => 1 } ], recovery => 1);
	like $out->{lines}[1], qr/crossed since 1970-01-01T00:00:00Z, cleared 1970-01-01T00:01:00Z\z/,
		'an entry without a start time recovers from the epoch';

	$state = { alerts => { 'abc|total:gt:1' => { since => 0 } } };
	$out = evaluate(id => 'abc', results => { total => 5 }, state => $state, now => 500,
		checks => [ { alias => 'total', op => 'gt', value => 1 } ], suppress => 60, suppress_text => '1m', keep => 1);
	is_deeply $out->{crossings}, ['THRESHOLD CROSSED: total (5) gt 1'], 'an entry never alerted is news';
	is $state->{alerts}{'abc|total:gt:1'}{since}, 500, 'and one with no start time starts now';

	$state = {};
	$out = evaluate(id => 'abc', results => { total => 5 }, state => $state, now => 9,
		checks => [ { alias => 'total', op => 'gt', value => 1 } ]);
	is scalar @{ $out->{crossings} }, 1, 'a crossing is announced without keep';
	is_deeply $state, { alerts => {} }, 'but not remembered';
	is $out->{changed}, 0, 'so the state is unchanged';

	$state = {};
	$out = evaluate(id => 'abc', results => {}, state => $state, now => 1);
	is_deeply $out, { lines => [], crossings => [], recoveries => [], changed => 0 }, 'no checks: nothing to say';
	is_deeply $state, { alerts => {} }, 'and the state gains its alerts';

	eval { evaluate(id => 'abc', results => { total => 1 }, state => {}, now => 1,
		checks => [ { alias => 'total', op => 'like', value => 1 } ]) };
	like $@, qr/\Aunsupported operator 'like'/, 'an unknown operator croaks';
};

subtest 'parse_duration and iso' => sub {
	is parse_duration(undef), undef, 'undef';
	is parse_duration(''), undef, 'empty';
	is parse_duration('soon'), undef, 'words';
	is parse_duration('-5m'), undef, 'a negative';
	is parse_duration('30'), 30, 'a bare number is seconds';
	is parse_duration(' 1.5 H '), 5400, 'a fraction, a capital and spaces';
	is parse_duration('1w'), 604_800, 'a week';
	is parse_duration("2 \t "), 2, 'no unit, with white space after';
	is parse_duration('1 m m'), undef, 'two units';

	# Took over half a minute when the runs of white space could backtrack
	my $hostile = '1' . (' ' x 400_000) . 'x';
	local $SIG{ALRM} = sub { die "too slow\n" };
	alarm 10;
	my $done = eval { is parse_duration($hostile), undef, 'a long run of spaces'; 1 };
	alarm 0;
	ok $done, 'and it is refused quickly';
	is iso(undef), '1970-01-01T00:00:00Z', 'iso of nothing is the epoch';
	is iso(86_400 * 366), '1971-01-02T00:00:00Z', 'iso is UTC';
};

subtest 'check_for' => sub {
	is_deeply check_for({ measure => 'total', op => 'ge', value => 3, fn => 'sum' }),
		{ alias => 'total', op => 'ge', value => 3 }, 'the parts evaluate reads';
};

subtest 'load_state: every way a state file can fail' => sub {
	my $path = File::Spec->catfile($dir, 'state.json');
	is_deeply [ load_state($path) ], [ { version => 1, alerts => {} } ], 'no file: an empty state, no problem';

	Mojo::File->new($path)->spew('{ not json');
	my ($state, $problem) = load_state($path);
	is_deeply $state, { version => 1, alerts => {} }, 'not JSON: an empty state';
	like $problem, qr/is not a throttle state file; starting from nothing/, 'and a problem to report';

	Mojo::File->new($path)->spew(encode_json({ alerts => [] }));
	(undef, $problem) = load_state($path);
	like $problem, qr/not a throttle state file/, 'alerts that are not a hash';

	Mojo::File->new($path)->spew(encode_json([]));
	(undef, $problem) = load_state($path);
	like $problem, qr/not a throttle state file/, 'a list, not a hash';

	{
		no warnings qw(redefine once);
		local *Mojo::File::slurp = sub { Carp::croak('disk on fire') };
		($state, $problem) = load_state($path);
	}
	is_deeply $state, { version => 1, alerts => {} }, 'unreadable: an empty state';
	like $problem, qr/\Acannot read state file '\Q$path\E': disk on fire/, 'naming the file and why';

	my $good = { version => 1, alerts => { 'a|b:gt:1' => { since => 1 } } };
	Mojo::File->new($path)->spew(encode_json($good));
	is_deeply [ load_state($path) ], [$good], 'a good file reads back';
};

subtest 'save_state: every way a write can fail' => sub {
	is_deeply [ save_state(undef, {}) ], [ 0, 'cannot write a state file: no path given' ], 'no path';
	is_deeply [ save_state('', {}) ], [ 0, 'cannot write a state file: no path given' ], 'an empty path';

	my $deep = File::Spec->catfile($dir, 'new', 'folder', 'state.json');
	is_deeply [ save_state($deep, { alerts => {} }) ], [1], 'a missing folder is made';
	is_deeply decode_json(Mojo::File->new($deep)->slurp), { alerts => {} }, 'and the state is in it';

	my $blocker = File::Spec->catfile($dir, 'a-file');
	Mojo::File->new($blocker)->spew('x');
	my ($ok, $problem) = save_state(File::Spec->catfile($blocker, 'sub', 'state.json'), {});
	is $ok, 0, 'a file where the folder should be: refused';
	like $problem, qr/\Acannot create state file directory /, 'saying the folder could not be made';

	my $folder = File::Spec->catdir($dir, 'taken');
	mkdir $folder or die "mkdir: $!";
	($ok, $problem) = save_state($folder, { alerts => {} });
	is $ok, 0, 'a folder where the file should go: refused';
	like $problem, qr/\Acannot write state file '\Q$folder\E': rename /, 'saying the rename failed';
	is_deeply [ grep { !/\A(?:a-file|new|taken|state\.json)\z/ } files_in($dir) ], [],
		'and the temporary file is removed';

	{
		no warnings qw(redefine once);
		local *Database::BI::Alert::tempfile = sub { Carp::croak('no room') };
		($ok, $problem) = save_state(File::Spec->catfile($dir, 'state2.json'), {});
	}
	is $ok, 0, 'a temporary file that cannot be made: refused';
	like $problem, qr/\Acannot write a state file in '.*': no room/, 'saying where';

	my $cwd = Cwd::getcwd();
	chdir $dir or die "chdir: $!";
	my @saved = save_state('bare.json', { alerts => {} });
	chdir $cwd or die "chdir: $!";
	is_deeply \@saved, [1], 'a name with no folder is written in the current one';
	ok -f File::Spec->catfile($dir, 'bare.json'), 'which is where it is';
};

# Windows CI: C:\...\state.json lost its drive, so the folder was made on the
# current drive (D:) and the rename to C: failed.  Here File::Spec is given
# Windows' rules and the folder that would be made is recorded.
subtest 'save_state keeps the drive of a Windows path' => sub {
	require File::Spec::Win32;
	my @made;
	{
		no warnings qw(redefine once);
		local @File::Spec::ISA = ('File::Spec::Win32');
		local *Database::BI::Alert::make_path = sub { push @made, $_[0]; return };
		save_state('C:\\Users\\x\\new\\state.json', {});
		save_state('\\\\server\\share\\bi\\state.json', {});
	}
	is_deeply \@made, [ 'C:\\Users\\x\\new\\', '\\\\server\\share\\bi\\' ],
		'the folder made is on the drive, or the server, the path names';
};

subtest 'load_log and append_log' => sub {
	is_deeply [ load_log(undef) ], [], 'no path: no events';
	my $path = File::Spec->catfile($dir, 'log.json');
	is_deeply [ load_log($path) ], [], 'no file: no events';

	Mojo::File->new($path)->spew('[');
	is_deeply [ load_log($path) ], [], 'not JSON: no events';
	Mojo::File->new($path)->spew(encode_json({ events => {} }));
	is_deeply [ load_log($path) ], [], 'events that are not a list';
	Mojo::File->new($path)->spew(encode_json({ events => [ { id => 'a' }, 'x', [] ] }));
	is_deeply [ load_log($path) ], [ { id => 'a' } ], 'only the events that are hashes';
	{
		no warnings qw(redefine once);
		local *Mojo::File::slurp = sub { Carp::croak('gone') };
		is_deeply [ load_log($path) ], [], 'unreadable: no events';
	}

	unlink $path;
	is_deeply [ append_log($path, 1, 'id', undef, 'x') ], [1], 'nothing to add: done';
	ok !-e $path, 'without writing a file';

	append_log($path, 5, 'id', ['up'], ['down']);
	is_deeply [ map { "$_->{kind}:$_->{text}" } load_log($path) ], [ 'crossed:up', 'recovered:down' ],
		'crossings, then recoveries';

	append_log($path, 6, 'id', [ map { "c$_" } 1 .. 250 ], []);
	my @events = load_log($path);
	is scalar(@events), 200, 'the log keeps the newest 200';
	is $events[-1]{text}, 'c250', 'ending with the newest';
	is $events[0]{text}, 'c51', 'the oldest kept';
};

subtest 'deliver' => sub {
	plan skip_all => 'deliver runs /bin/sh, which Windows does not have' if $^O eq 'MSWin32';

	my $out = File::Spec->catfile($dir, 'delivered.txt');
	my @r = deliver(command => "cat > '$out'", event => 'crossed', subject => 's', message => "the text\n");
	is_deeply \@r, [1], 'a command that succeeds, waited for with no time limit';
	is(Mojo::File->new($out)->slurp, "the text\n", 'it read the message');

	@r = deliver(command => 'exit 3', event => 'crossed', subject => 's', message => 'm');
	is_deeply \@r, [ 0, 'the delivery command failed (exit 3)' ], 'an exit status is reported';

	@r = deliver(command => 'kill -9 $$', event => 'crossed', subject => 's', message => 'm');
	is_deeply \@r, [ 0, 'the delivery command failed (killed by signal 9)' ], 'so is a signal';

	{
		local $FORK = sub { $! = 11; return undef };
		@r = deliver(command => 'true', event => 'crossed', subject => 's', message => 'm');
	}
	is $r[0], 0, 'a command that cannot be started: not delivered';
	like $r[1], qr/\Acannot start the delivery command: \S/, 'saying why';

	{
		no warnings qw(redefine once);
		local *Database::BI::Alert::tempfile = sub { Carp::croak('tmp full') };
		@r = deliver(command => 'true', event => 'crossed', subject => 's', message => 'm');
	}
	is $r[0], 0, 'no message file: not delivered';
	like $r[1], qr/\Acannot write a message file: tmp full/, 'saying why';

	# A handle that cannot be written stands in for a full disk.
	my $readonly = File::Spec->catfile($dir, 'readonly.txt');
	Mojo::File->new($readonly)->spew('');
	{
		no warnings qw(redefine once);
		local *Database::BI::Alert::tempfile = sub {
			open(my $fh, '<', $readonly) or die "open: $!";
			return ($fh, $readonly);
		};
		local $SIG{__WARN__} = sub { };
		@r = deliver(command => 'true', event => 'crossed', subject => 's', message => 'm');
	}
	is $r[0], 0, 'a message that cannot be written: not delivered';
	like $r[1], qr/\Acannot write the message to '\Q$readonly\E': /, 'naming the file';
	ok !-e $readonly, 'and the file is removed';
};

subtest '_cmd_safe' => sub {
	is Database::BI::Alert::_cmd_safe(qq{a&b|c<d>e^f%g"h!i\r\nj}), 'a b c d e f g h i  j',
		"cmd.exe's special characters become spaces";
	is Database::BI::Alert::_cmd_safe(undef), '', 'nothing is an empty string';
};

done_testing;
