#!/usr/bin/env perl
# Logic tests: each documented rule is restated here as an independent
# oracle, taken from the FORMAL SPECIFICATION in the POD, and the code is
# checked against it over every combination of its inputs (truth-table
# exhaustion), not a sample.  Invariants are checked before and after a plan
# is applied, and contradictory inputs are shown to be refused at once.
#
# Premises proven here:
#
#	Merge::plan          the nine-row decision table; a converged path is
#	                     left alone; applying a plan reaches a fixed point;
#	                     client and master are symmetric; replica actions
#	                     are only pulls and local deletions
#	Merge conflicts      a file beats a directory; between files the newer
#	                     by more than the tolerance wins, else the master
#	check_delete_limit   refused <=> not force and (over max or over percent)
#	Server %MAY          a request is allowed <=> its path is planned and
#	                     the planned action is in the request's row
#	Ignore               the last matching pattern decides; a path inside
#	                     an ignored directory is ignored
#	validate_relpath     the first failing rule, in documented order, is
#	                     the one reported
#
# Private subs are callable here because Sub::Private allows it under
# HARNESS_ACTIVE; run this file with prove, not perl.
use strict;
use warnings;

use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use Readonly;
use Test::Most;
use Test::Returns;

use App::FileSync::Platform;
use App::FileSync;
use App::FileSync::Admin;
use App::FileSync::Constants qw($MTIME_TOLERANCE $ROLE_REPLICA $TYPE_DIR $TYPE_FILE);
use App::FileSync::I18N qw(message strip_location);
use App::FileSync::Ignore;
use App::FileSync::Merge;
use App::FileSync::Server;
use App::FileSync::Store;

BEGIN {
	plan skip_all => 'run under prove: private subs need HARNESS_ACTIVE' unless $ENV{HARNESS_ACTIVE};
}

Readonly my %CONFIG => (
	client_id    => 'pc',
	now          => 1_792_627_200,
	mtime        => 1_700_000_000,
	paths        => 6,	# paths per random state
	trials       => 300,	# random states for the fixed-point proof
	seed         => 20_261_128,
	deletions    => 10,	# the planned deletions in the delete-limit table
	known        => 100,	# so a percentage equals a number of files
	path         => 'p',
);

# The values one side may hold for a path: absent, three file contents, a
# directory.  Every triple of these is a row of the merge truth table.
Readonly my @STATES => (undef, 'x', 'y', 'z', $TYPE_DIR);

# The %MAY table of Server.pm, restated as the specification.
Readonly my %MAY => (
	read   => [ 'pull', 'conflict:remote' ],
	write  => [ 'push', 'conflict:client' ],
	delta  => [ 'push' ],
	pull   => [ 'pull' ],
	mkdir  => [ 'push' ],
	delete => [ 'delete_remote' ],
	ack    => [ 'pull', 'delete_local', 'conflict:remote' ],
);
Readonly my @LABELS => qw(pull push delete_local delete_remote conflict:client conflict:remote);

# ---------------------------------------------------------------------------
# Helpers and oracles
# ---------------------------------------------------------------------------

sub verbose { diag(@_) if $ENV{TEST_VERBOSE}; return }
sub shown { my ($state) = @_; return defined $state ? $state : '-' }

# Purpose: a manifest entry for a state from @STATES, or undef.
sub entry {
	my ($state, $mtime) = @_;
	return undef unless defined $state;	## no critic (Subroutines::ProhibitExplicitReturnUndef)
	return { t => $TYPE_DIR } if $state eq $TYPE_DIR;
	return { t => $TYPE_FILE, h => $state x 64, s => 1, m => $mtime // $CONFIG{mtime}, mode => oct(644) };
}

# Oracle: same(e1, e2) of the spec, both present.
sub same_oracle {
	my ($left, $right) = @_;
	return 0 unless $left->{t} eq $right->{t};
	return 1 if $left->{t} eq $TYPE_DIR;
	return $left->{h} eq $right->{h} ? 1 : 0;
}

# Oracle: the action for one path, row by row from Merge's FORMAL
# SPECIFICATION.  Returns the action name or undef for "no action".
sub merge_oracle {
	my ($b, $a, $m) = @_;
	return undef if !$a && !$m;	## no critic (Subroutines::ProhibitExplicitReturnUndef)
	return ($b && same_oracle($m, $b)) ? 'delete_remote' : 'pull' if !$a;
	return ($b && same_oracle($a, $b)) ? 'delete_local' : 'push' if !$m;
	return undef if same_oracle($a, $m);	## no critic (Subroutines::ProhibitExplicitReturnUndef)
	return 'pull' if $b && same_oracle($a, $b);
	return 'push' if $b && same_oracle($m, $b);
	return 'conflict';
}

# Purpose: a one-path manifest holding $entry, or an empty one.
sub side { my ($entry) = @_; return $entry ? { $CONFIG{path} => $entry } : {} }

sub plan_of {
	my (%args) = @_;
	return App::FileSync::Merge::plan(client_id => $CONFIG{client_id}, now => $CONFIG{now}, %args);
}

# Purpose: a deterministic pseudo-random generator, so a failure reproduces.
sub generator {
	my ($seed) = @_;
	return sub { $seed = ($seed * 1_103_515_245 + 12_345) % 2**31; return $seed % $_[0] };
}

# Purpose: apply a plan to copies of the client and master manifests the way
# a session would, and return the new (base, client, master).
sub apply_plan {
	my ($plan, $client, $master) = @_;
	my %a = %{$client};
	my %m = %{$master};
	for my $action (@{ $plan->{actions} }) {
		my $path = $action->{p};
		if    ($action->{a} eq 'pull')          { $a{$path} = $m{$path} }
		elsif ($action->{a} eq 'push')          { $m{$path} = $a{$path} }
		elsif ($action->{a} eq 'delete_local')  { delete $a{$path} }
		elsif ($action->{a} eq 'delete_remote') { delete $m{$path} }
		elsif ($action->{a} eq 'conflict') {
			my ($winner, $loser) = $action->{winner} eq 'client' ? ($a{$path}, $m{$path}) : ($m{$path}, $a{$path});
			$a{$path} = $m{$path} = $winner;
			$a{ $action->{loser_name} } = $m{ $action->{loser_name} } = $loser if $action->{loser_name};
		}
	}
	return ({ %m }, \%a, \%m);
}

# Purpose: a white-box server whose plan is the single action given.
{
	package Logic::Logger;
	sub new { return bless {}, shift }
	for my $level (qw(trace debug info notice warn warning error)) {
		no strict 'refs';
		*{$level} = sub { return 1 };
	}
}
{
	package Logic::Connection;
	sub new { return bless {}, shift }
	sub send { return 1 }
	sub recv { die "connection closed\n" }
}
my $SERVER = do {
	my $admin = App::FileSync::Admin->new(root => tempdir(CLEANUP => 1), logger => Logic::Logger->new());
	$admin->repo_create(name => 'docs');
	my $server = App::FileSync::Server->new(root => $admin->root(), repo => 'docs', client => $CONFIG{client_id}, role => 'client',
		connection => Logic::Connection->new(), logger => Logic::Logger->new());
	$server->{store} = App::FileSync::Store->new(root => $admin->root(), repo => 'docs');
	$server;
};

sub error_of {
	my ($code) = @_;
	local $@;
	return eval { $code->(); 1 } ? undef : strip_location($@);
}

# ===========================================================================
# Merge::plan
# ===========================================================================

subtest 'Merge: the decision table holds for all 125 (base, client, master) rows' => sub {
	# Exhaustion: every combination of absent / three contents / directory
	# on each of the three sides.
	my $rows = 0;
	for my $b (@STATES) {
		for my $a (@STATES) {
			for my $m (@STATES) {
				my ($eb, $ea, $em) = map { entry($_) } $b, $a, $m;
				my $plan = plan_of(base => side($eb), client => side($ea), master => side($em));
				my @got = map { $_->{a} } @{ $plan->{actions} };
				my $want = merge_oracle($eb, $ea, $em);
				is_deeply(\@got, [ grep { defined } $want ], sprintf('B=%s A=%s M=%s => %s', map({ shown($_) } $b, $a, $m), $want // 'nothing'));
				$rows++;
			}
		}
	}
	is($rows, @STATES ** 3, 'every row was visited');
};

subtest 'Merge: a warning is given exactly when a change or a deletion is undone' => sub {
	# Premise: one side deleted, the other changed (base present) => the
	# change wins and one warning says so; a conflict always warns; nothing
	# else does.
	for my $b (@STATES) {
		for my $a (@STATES) {
			for my $m (@STATES) {
				my ($eb, $ea, $em) = map { entry($_) } $b, $a, $m;
				my $want = merge_oracle($eb, $ea, $em) // '';
				my $undone = ($want eq 'push' && !$em && $eb) || ($want eq 'pull' && !$ea && $eb) ? 1 : 0;
				my $expected = ($want eq 'conflict' || $undone) ? 1 : 0;
				my $plan = plan_of(base => side($eb), client => side($ea), master => side($em));
				is(scalar @{ $plan->{warnings} }, $expected, sprintf('B=%s A=%s M=%s: %d warning(s)', map({ shown($_) } $b, $a, $m), $expected));
			}
		}
	}
};

subtest 'Merge: client and master are symmetric (push <-> pull)' => sub {
	# Syllogism: the table treats the two sides alike except for the name of
	# the move; so swapping them must swap push with pull and the two
	# deletions, row for row.  Conflicts are excluded: their tie-break
	# deliberately favours the master.
	my %mirror = (push => 'pull', pull => 'push', delete_local => 'delete_remote', delete_remote => 'delete_local');
	for my $b (@STATES) {
		for my $a (@STATES) {
			for my $m (@STATES) {
				my ($eb, $ea, $em) = map { entry($_) } $b, $a, $m;
				my $forward = merge_oracle($eb, $ea, $em) // 'none';
				next if $forward eq 'conflict';
				my $plan = plan_of(base => side($eb), client => side($em), master => side($ea));
				my ($swapped) = map { $_->{a} } @{ $plan->{actions} };
				is($swapped // 'none', $mirror{$forward} // 'none', sprintf('B=%s A=%s M=%s', map({ shown($_) } $b, $a, $m)));
			}
		}
	}
};

subtest 'Merge: plan invariants, and applying a plan reaches a fixed point' => sub {
	# Invariants of every plan: at most one action per path, only paths that
	# some side holds, deletions before transfers, and counts that match.
	# Fixed point: after the plan is applied and the result becomes the new
	# base, planning again finds nothing to do and both sides agree.
	my $random = generator($CONFIG{seed});
	my @paths = map { "dir/f$_" } 1 .. $CONFIG{paths};
	my $failures = 0;
	for my $trial (1 .. $CONFIG{trials}) {
		my %side = map {
			my $side = $_;
			($side => { map { my $state = $STATES[ $random->(scalar @STATES) ]; defined $state ? ($_ => entry($state, $CONFIG{mtime} + $random->(10))) : () } @paths });
		} qw(base client master);
		my $plan = plan_of(%side);

		my %seen;
		my @problems;
		push @problems, 'a path has two actions' if grep { $seen{ $_->{p} }++ } @{ $plan->{actions} };
		push @problems, 'an action on a path no side holds' if grep { my $p = $_->{p}; !grep { exists $side{$_}{$p} } keys %side } @{ $plan->{actions} };
		my @kinds = map { $_->{a} =~ /\Adelete_/ ? 0 : 1 } @{ $plan->{actions} };
		push @problems, 'a deletion after a transfer' if join('', @kinds) =~ /10/;
		push @problems, 'wrong deletion count' unless $plan->{deletions} == grep { !$_ } @kinds;
		push @problems, 'wrong conflict count' unless $plan->{conflicts} == grep { $_->{a} eq 'conflict' } @{ $plan->{actions} };

		my ($base, $client, $master) = apply_plan($plan, $side{client}, $side{master});
		push @problems, 'the sides still differ after the plan' unless join(',', sort keys %{$client}) eq join(',', sort keys %{$master})
			&& !grep { !same_oracle($client->{$_}, $master->{$_}) } keys %{$client};
		my $again = plan_of(base => $base, client => $client, master => $master);
		push @problems, 'a second plan is not empty' if @{ $again->{actions} };

		if (@problems) {
			$failures++;
			diag("trial $trial: @problems");
			verbose(explain(\%side, $plan));
		}
	}
	is($failures, 0, "all $CONFIG{trials} random states satisfy the invariants and converge");
};

subtest 'Merge: replica role => actions are only pulls and local deletions' => sub {
	# Premise from the spec: role = replica => actions are a subset of
	# {pull, delete_local}; and the replica then equals the master.
	for my $b (@STATES) {
		for my $a (@STATES) {
			for my $m (@STATES) {
				my ($eb, $ea, $em) = map { entry($_) } $b, $a, $m;
				my %client = %{ side($ea) };
				my %master = %{ side($em) };
				my $plan = plan_of(role => $ROLE_REPLICA, base => side($eb), client => \%client, master => \%master);
				my $label = sprintf('B=%s A=%s M=%s', map { shown($_) } $b, $a, $m);
				ok(!grep({ $_->{a} ne 'pull' && $_->{a} ne 'delete_local' } @{ $plan->{actions} }), "$label: only pull and delete_local");
				my (undef, $after) = apply_plan($plan, \%client, \%master);
				is_deeply([ sort keys %{$after} ], [ sort keys %master ], "$label: the replica holds what the master holds");
			}
		}
	}
};

subtest 'Merge: an identical client, master and base => nothing to do' => sub {
	# Reflexivity: same(x, x) for every state, so a converged tree is idle.
	for my $state (grep { defined } @STATES) {
		my %tree = (p => entry($state));
		my $plan = plan_of(base => \%tree, client => \%tree, master => \%tree);
		is_deeply([ $plan->{actions}, $plan->{warnings}, $plan->{deletions}, $plan->{conflicts} ], [ [], [], 0, 0 ], "state $state");
	}
};

# ===========================================================================
# Conflict resolution
# ===========================================================================

subtest 'Conflict: winner truth table over types and mtimes' => sub {
	# winner = remote if the client side is not a file
	#        = client if the master side is not a file
	#        = client if client.m > master.m + tolerance
	#        = remote otherwise (the master wins ties)
	my @offsets = (-$MTIME_TOLERANCE - 1, 0, $MTIME_TOLERANCE, $MTIME_TOLERANCE + 1);
	for my $client_type ($TYPE_FILE, $TYPE_DIR) {
		for my $master_type ($TYPE_FILE, $TYPE_DIR) {
			next if $client_type eq $TYPE_DIR && $master_type eq $TYPE_DIR;	# two directories are the same
			for my $offset (@offsets) {
				my $client = $client_type eq $TYPE_DIR ? entry($TYPE_DIR) : entry('x', $CONFIG{mtime} + $offset);
				my $master = $master_type eq $TYPE_DIR ? entry($TYPE_DIR) : entry('y', $CONFIG{mtime});
				my $want = $client_type ne $TYPE_FILE ? 'remote'
					: $master_type ne $TYPE_FILE ? 'client'
					: $offset > $MTIME_TOLERANCE ? 'client'
					: 'remote';
				my ($action) = @{ plan_of(client => { p => $client }, master => { p => $master })->{actions} };
				my $label = "client $client_type, master $master_type, offset $offset";
				is($action->{a}, 'conflict', "$label: a conflict");
				is($action->{winner}, $want, "$label: $want wins");
				my $loser_type = $want eq 'client' ? $master_type : $client_type;
				# A losing file is kept under a conflict name; a losing
				# directory has nothing to keep.
				is(defined $action->{loser_name} ? 1 : 0, $loser_type eq $TYPE_FILE ? 1 : 0, "$label: a loser name iff the loser is a file");
			}
		}
	}
};

# ===========================================================================
# check_delete_limit
# ===========================================================================

subtest 'Delete limit: refused <=> !force && (over max || over percent), all 64 rows' => sub {
	# Six propositions: F force, ME max on, OM over max, PE percent on,
	# K base not empty, OP over percent.  Numbers are chosen to make each
	# proposition true or false; with an empty base the percentage cannot be
	# exceeded, so OP is only meaningful under K.
	my $d = $CONFIG{deletions};
	my $rows = 0;
	for my $row (0 .. 2**6 - 1) {
		my ($F, $ME, $OM, $PE, $K, $OP) = map { ($row >> $_) & 1 } 0 .. 5;
		next if !$K && $OP;
		my %args = (
			deletions          => $d,
			base_size          => $K ? $CONFIG{known} : 0,
			max_deletes        => $ME ? ($OM ? $d - 1 : $d) : 0,
			# With 100 known files, the percentage is the number allowed.
			max_delete_percent => $PE ? ($OP || !$K ? $d - 1 : $d) : 0,
			force              => $F,
		);
		my $refused = defined App::FileSync::Merge::check_delete_limit(%args) ? 1 : 0;
		my $want = (!$F && (($ME && $OM) || ($PE && $K && $OP))) ? 1 : 0;
		# De Morgan: accepted <=> F || (!(ME && OM) && !(PE && K && OP))
		#                     <=> F || ((!ME || !OM) && (!PE || !K || !OP))
		my $accepted = ($F || ((!$ME || !$OM) && (!$PE || !$K || !$OP))) ? 1 : 0;
		is($refused, $want, "F=$F ME=$ME OM=$OM PE=$PE K=$K OP=$OP");
		is($accepted, 1 - $want, '... and De Morgan\'s form agrees');
		$rows++;
	}
	is($rows, 48, 'every consistent row was visited');
};

subtest 'Delete limit: the count limit is reported before the percentage' => sub {
	# Both limits exceeded: the first clause of the disjunction names itself.
	my $refusal = App::FileSync::Merge::check_delete_limit(deletions => $CONFIG{deletions}, base_size => $CONFIG{known},
		max_deletes => 1, max_delete_percent => 1);
	like($refusal, qr/\Arefusing to delete \d+ files \(limit is 1\)/, 'the max_deletes message');
};

subtest 'Delete limit: contradictory limits are refused at once' => sub {
	for my $bad ([ max_delete_percent => 101 ], [ max_delete_percent => -1 ], [ deletions => -1 ], [ max_deletes => 0.5 ]) {
		throws_ok { App::FileSync::Merge::check_delete_limit(@{$bad}) } qr/\AMerge::check_delete_limit: /, "@{$bad}";
	}
};

# ===========================================================================
# Server %MAY
# ===========================================================================

subtest 'Server: a request is allowed <=> its planned action is in its %MAY row' => sub {
	# 7 request kinds x 6 planned actions, plus the unplanned case for each.
	for my $kind (sort keys %MAY) {
		my $what = message("server.op.$kind");
		for my $label (@LABELS) {
			my ($verb, $winner) = split /:/, $label;
			local $SERVER->{plan} = { $CONFIG{path} => { a => $verb, p => $CONFIG{path}, ($winner ? (winner => $winner) : ()) } };
			my $allowed = grep { $_ eq $label } @{ $MAY{$kind} };
			my $error = error_of(sub { $SERVER->_expect($kind, $CONFIG{path}) });
			if ($allowed) {
				is($error, undef, "$kind of a planned $label: allowed");
			} else {
				is($error, "$what of '$CONFIG{path}' is not in the plan", "$kind of a planned $label: refused");
			}
		}
		local $SERVER->{plan} = {};
		is(error_of(sub { $SERVER->_expect($kind, $CONFIG{path}) }), "$what of unplanned path '$CONFIG{path}'", "$kind of an unplanned path: refused");
		is(error_of(sub { $SERVER->_expect($kind, undef) }), "$what of unplanned path ''", "$kind with no path: refused");
	}
};

subtest 'Server: %MAY never lets one action both read and write the master' => sub {
	# Premise: a pull only reads the master and a push only writes it, so no
	# planned action may appear in both the read and the write rows, and
	# deletion of the master is allowed by delete_remote alone.
	my %reads = map { $_ => 1 } @{ $MAY{read} };
	ok(!grep({ $reads{$_} } @{ $MAY{write} }), 'read and write rows are disjoint');
	for my $label (@LABELS) {
		local $SERVER->{plan} = { $CONFIG{path} => { a => (split /:/, $label)[0], p => $CONFIG{path}, winner => (split /:/, $label)[1] } };
		my $read  = defined error_of(sub { $SERVER->_expect('read', $CONFIG{path}) }) ? 0 : 1;
		my $write = defined error_of(sub { $SERVER->_expect('write', $CONFIG{path}) }) ? 0 : 1;
		ok(!($read && $write), "$label: not both read and written");
		my $delete = defined error_of(sub { $SERVER->_expect('delete', $CONFIG{path}) }) ? 0 : 1;
		is($delete, $label eq 'delete_remote' ? 1 : 0, "$label: may delete from the master only if it is delete_remote");
	}
};

# ===========================================================================
# Ignore
# ===========================================================================

subtest 'Ignore: the last matching pattern decides, for every ordering' => sub {
	# Patterns and the paths each one matches (as globs).
	my %matches = (
		'*.log'     => { 'a.log' => 1, 'keep.log' => 1 },
		'!keep.log' => { 'keep.log' => 1 },
		'keep.*'    => { 'keep.log' => 1, 'keep.txt' => 1 },
	);
	my @paths = qw(a.log keep.log keep.txt other);
	# Every ordered selection of the patterns: 1 + 3 + 6 + 6 = 16.
	my @orders = ([]);
	my @frontier = ([]);
	for my $depth (1 .. keys %matches) {
		@frontier = map { my $order = $_; map { [ @{$order}, $_ ] } grep { my $p = $_; !grep { $_ eq $p } @{$order} } sort keys %matches } @frontier;
		push @orders, @frontier;
	}
	is(scalar @orders, 16, 'sixteen orderings');
	for my $order (@orders) {
		my $ignore = App::FileSync::Ignore->new(patterns => $order);
		for my $path (@paths) {
			my ($last) = grep { $matches{$_}{$path} } reverse @{$order};
			my $want = defined $last && $last !~ /\A!/ ? 1 : 0;
			is($ignore->match($path), $want, sprintf('[%s] %s => %d', join(' ', @{$order}), $path, $want));
		}
	}
};

subtest 'Ignore: inside an ignored directory => ignored, whatever the file rules say' => sub {
	# match(p) <=> some candidate in {p} u ancestors(p) is ignored.  So a
	# negation of the file cannot rescue it from an ignored directory, but a
	# negation of the directory can.
	my $file_negated = App::FileSync::Ignore->new(patterns => [ 'build', '!*.c' ]);
	is($file_negated->match('build/x.c'), 1, 'a re-included file in an ignored directory is still ignored');
	is($file_negated->match('src/x.c'), 0, '... and outside it is not');
	my $dir_negated = App::FileSync::Ignore->new(patterns => [ 'build', '!build' ]);
	is($dir_negated->match('build/x.c'), 0, 'a re-included directory is not');
	my $deep = App::FileSync::Ignore->new(patterns => [ 'a/b' ]);
	is($deep->match('a/b/c/d/e'), 1, 'an ignored ancestor at any depth');
	is($deep->match('a/bc/d'), 0, 'a prefix that is not a whole component is not an ancestor');
};

# ===========================================================================
# validate_relpath
# ===========================================================================

subtest 'validate_relpath: the first failing rule is the one reported' => sub {
	# Paths that break two rules at once; the rule earlier in the documented
	# order must win, and whole-path rules come before component rules.
	my @cases = (
		[ '/' . ('a' x 5000), 'path.too_long',   'too long and absolute' ],
		[ "/a\\b",            'path.absolute',   'absolute and a backslash' ],
		[ "C:\\x",            'path.drive',      'a drive and a backslash' ],
		[ "a\\\0",            'path.backslash',  'a backslash and NUL' ],
		[ "a\0\t",            'path.nul',        'NUL and a control character' ],
		[ "../\t",            'path.control',    'a control character and a parent component' ],
		[ 'a//..',            'path.empty_component', 'components are checked left to right' ],
		[ '../' . ('a' x 300), 'path.parent_component', '... the first bad component is reported' ],
	);
	for my $case (@cases) {
		my ($path, $key, $why) = @{$case};
		my ($ok, $reason) = App::FileSync::validate_relpath($path);
		is($reason, message($key), "$why => $key");
	}
	# The verdict and the reason agree: ok <=> no reason.
	for my $path ('a', '', 'a/../b', undef) {
		my ($ok, $reason) = App::FileSync::validate_relpath($path);
		is(($ok ? 1 : 0) + (defined $reason ? 1 : 0), 1, 'exactly one of ok and a reason');
	}
};

# ===========================================================================
# Contradictions caught by guard clauses
# ===========================================================================

subtest 'Contradictions: impossible plan inputs fail fast' => sub {
	throws_ok { plan_of(role => 'admin') } qr/\AMerge::plan: /, 'a role outside {client, replica}';
	throws_ok { plan_of(base => []) } qr/\AMerge::plan: /, 'a base that is not a manifest';
	throws_ok { plan_of(now => 'yesterday') } qr/\AMerge::plan: /, 'a time that is not a number';
	returns_ok(plan_of(), { type => 'hashref' }, 'no manifests at all is not a contradiction: nothing to do');
	is_deeply(plan_of()->{actions}, [], '... and plans nothing');
};

done_testing();
