#!/usr/bin/env perl

# State transition tests for the hot-reload state machine documented in the
# POD's "STATE DIAGRAM" section, and for the life cycle of a registered object.
#
# States (read through get_signal_handler_info() and the installation guard):
#	S0  IDLE       no handler saved, no watcher
#	S1  HANDLER    Object::Configure's SIGUSR1 handler installed, no watcher
#	S2  WATCHING   handler installed and a watcher running
#	S3  FORBIDDEN  a watcher with no handler: the watcher's SIGUSR1 would meet
#	               Perl's default action and end the program.  The diagram
#	               has no such state, and no sequence of API calls may reach it.
#	R   RELOADING  inside the handler (transient)
#
# Every subtest starts in S0 with all module state localised, and always stops
# any watcher it started, so a failure cannot leave a process behind.

use strict;
use warnings;

use Config;
use File::Spec;
use File::Temp qw(tempdir);
use POSIX ();
use Readonly;
use Scalar::Util qw(weaken);
use Test::Most;
use Test::Mockingbird;
use Test::Mockingbird::TimeTravel qw(now freeze_time advance_time);
use Time::HiRes ();

use Object::Configure;

if($^O eq 'MSWin32') {
	plan skip_all => 'The hot-reload state machine does not exist on Windows (no SIGUSR1)';
}

Readonly my %CFG => (
	sig_default    => 'DEFAULT',	# Perl's default SIGUSR1 action: end the program
	idle_interval  => 3600,	# watcher poll interval that never fires during a test
	watch_interval => 1,	# shortest interval the watcher accepts
	signal_wait    => 6,	# seconds to wait for a signal or an exit
	quiet_wait     => 2.5,	# seconds to wait to show that nothing happens
	poll_step      => 0.05,	# seconds between checks while waiting
	prune_floor    => 64,	# mirrors $REGISTRY_PRUNE_MIN in the module
	kill_timeout   => 5,	# mirrors $KILL_TIMEOUT in the module
	epoch          => 1_700_000_000,	# arbitrary frozen epoch for time travel
	time_step      => 3,	# simulated seconds per time() call
	child_lifetime => 60,	# a stubborn watcher stub sleeps this long unless killed
	pipe_fd_limit  => 1024,	# $^F value that keeps a pipe open across exec
	class          => 'Tr::Obj',
	section        => 'Tr__Obj',
	windows        => 'MSWin32',
);

Readonly my %STATE => (
	idle      => 'S0',
	handler   => 'S1',
	watching  => 'S2',
	forbidden => 'S3',
);

Readonly my %MSG => (
	register_usage   => 'Object::Configure::register_object: Usage ($class, $obj)',
	register_blessed => 'Object::Configure::register_object: $obj must be a blessed reference',
	callback_code    => 'Object::Configure::enable_hot_reload: callback must be a code reference',
	hot_failed       => 'Object::Configure: hot reload failed: ',
);

# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

sub verbose_diag { diag(@_) if $ENV{TEST_VERBOSE}; return; }

# Current state, from the module's public snapshot.  "Handler" is the saved
# previous handler (hot_reload_active): it stays set while another module's
# handler sits on top of ours, which the diagram counts as the same state.
sub state_of {
	my $info     = Object::Configure::get_signal_handler_info();
	my $handler  = $info->{hot_reload_active} ? 1 : 0;
	my $watching = defined($info->{watcher_pid}) ? 1 : 0;
	return $handler
		? ($watching ? $STATE{watching} : $STATE{handler})
		: ($watching ? $STATE{forbidden} : $STATE{idle});
}

# True while Object::Configure's own handler is the one in $SIG{USR1}
sub our_handler_live {
	my $guard = $Object::Configure::_usr1_guard;
	return ($guard && ref($SIG{USR1}) eq 'CODE' && $SIG{USR1} == $guard->{handler}) ? 1 : 0;
}

sub registry_size {
	my $list = $Object::Configure::_object_registry{ $_[0] // $CFG{class} };
	return $list ? scalar(@{$list}) : 0;
}

# Run $code in a fresh S0.  Whatever happens, the watcher is stopped before
# the localised state is put back.
sub in_fresh_state {
	my ($code) = @_;

	local $SIG{USR1} = $CFG{sig_default};
	local $Object::Configure::_original_usr1_handler;
	local $Object::Configure::_usr1_guard;
	local %Object::Configure::_config_watchers   = ();
	local %Object::Configure::_object_registry   = ();
	local %Object::Configure::_registry_prune_at = ();
	local %Object::Configure::_config_file_stats = ();
	local %Object::Configure::_config_sources    = ();

	is(state_of(), $STATE{idle}, 'starts in S0');
	my $ok  = eval { $code->(); 1 };
	my $err = $@;
	Object::Configure::disable_hot_reload();
	die $err unless $ok;
	return;
}

# Poll $cond until true or $limit seconds pass (signals cut each sleep short)
sub wait_until {
	my ($cond, $limit) = @_;
	my $deadline = Time::HiRes::time() + $limit;
	until($cond->()) {
		return 0 if Time::HiRes::time() > $deadline;
		Time::HiRes::sleep($CFG{poll_step});
	}
	return 1;
}

# Wait until every process holding the write end of a pipe has exited.  Exit
# closes all of a process's descriptors, even if it is left as a zombie (a
# container's PID 1 often never reaps), so this works where kill(0) cannot.
sub eof_within {
	my ($reader, $limit) = @_;
	my $deadline = Time::HiRes::time() + $limit;
	while((my $left = $deadline - Time::HiRes::time()) > 0) {
		my $bits = '';
		vec($bits, fileno($reader), 1) = 1;
		next unless select(my $ready = $bits, undef, undef, $left) > 0;
		return 1 unless sysread($reader, my $byte, 1);	# 0: end of file
	}
	return 0;
}

# A pipe whose ends survive exec, for child processes started with system()
sub inheritable_pipe {
	my ($reader, $writer);
	local $^F = $CFG{pipe_fd_limit};
	pipe($reader, $writer) or die "pipe: $!";
	return ($reader, $writer);
}

sub write_config {
	my ($path, $value) = @_;
	open(my $fh, '>', $path) or die "$path: $!";
	binmode($fh);
	print $fh "$CFG{section}:\n  value: $value\n";
	close($fh) or die "$path: $!";
	return $path;
}

# A configured, blessed object for $file (registration is up to the caller)
sub new_object {
	my ($file) = @_;
	return bless Object::Configure::configure($CFG{class}, { config_file => $file, logger => 'NULL' }), $CFG{class};
}

sub config_path { return File::Spec->catfile(tempdir(CLEANUP => 1), 'tr-obj.yml'); }

# The triggers of the transition table that are plain API calls
my %TRIGGER = (
	register  => sub { Object::Configure::register_object($CFG{class}, $_[0]) },
	enable    => sub { Object::Configure::enable_hot_reload(interval => $CFG{idle_interval}) },
	disable   => sub { Object::Configure::disable_hot_reload() },
	restore   => sub { Object::Configure::restore_signal_handlers() },
	configure => sub { Object::Configure::configure($CFG{class}, { config_file => $_[1], logger => 'NULL' }) },
);

# Bring a fresh S0 to the named state using documented transitions only
my %REACH = (
	$STATE{idle}     => sub { return },
	$STATE{handler}  => sub { $TRIGGER{register}->($_[0]) },
	$STATE{watching} => sub { $TRIGGER{register}->($_[0]); $TRIGGER{enable}->() },
);

# --------------------------------------------------------------------------
# Diagram compliance: every API trigger from every state
# --------------------------------------------------------------------------

# Expected next state for each (state, trigger), copied from the POD's
# transition table.  Any cell where the code disagrees fails, so the table
# and the code cannot drift apart unnoticed.
my %EXPECT = (
	$STATE{idle} => {
		register => $STATE{handler},  enable  => $STATE{watching}, disable   => $STATE{idle},
		restore  => $STATE{idle},     configure => $STATE{idle},
	},
	$STATE{handler} => {
		register => $STATE{handler},  enable  => $STATE{watching}, disable   => $STATE{handler},
		restore  => $STATE{idle},     configure => $STATE{handler},
	},
	$STATE{watching} => {
		register => $STATE{watching}, enable  => $STATE{watching}, disable   => $STATE{handler},
		restore  => $STATE{idle},     configure => $STATE{watching},
	},
);

foreach my $from (sort keys %EXPECT) {
	foreach my $trigger (sort keys %{ $EXPECT{$from} }) {
		my $to = $EXPECT{$from}{$trigger};
		subtest "State: $from -> Trigger: $trigger -> State: $to" => sub {
			in_fresh_state(sub {
				my $file = write_config(config_path(), 'v1');
				my $obj  = new_object($file);
				$REACH{$from}->($obj);
				is(state_of(), $from, "reached $from");

				$TRIGGER{$trigger}->(new_object($file), $file);
				is(state_of(), $to, "now in $to");
				isnt(state_of(), $STATE{forbidden}, 'never a watcher without a handler');
				is(our_handler_live(), ($to eq $STATE{idle} ? 0 : 1), 'our handler is live exactly when installed');
			});
			done_testing();
		};
	}
}

# --------------------------------------------------------------------------
# Valid transitions: side effects, one documented row each
# --------------------------------------------------------------------------

subtest 'State: S0 -> Trigger: register_object (first call) -> State: S1' => sub {
	in_fresh_state(sub {
		my $obj = new_object(write_config(config_path(), 'v1'));
		Object::Configure::register_object($CFG{class}, $obj);

		my $info = Object::Configure::get_signal_handler_info();
		is($info->{original_usr1}, $CFG{sig_default}, 'previous $SIG{USR1} saved');
		is(ref($SIG{USR1}), 'CODE', 'handler installed');
		isa_ok($Object::Configure::_usr1_guard, 'Object::Configure::_Usr1Chain', 'guard');
		is(registry_size(), 1, 'weak reference added to the registry');
	});
	done_testing();
};

subtest 'State: S1 -> Trigger: register_object -> State: S1 (handler kept)' => sub {
	in_fresh_state(sub {
		my $file = write_config(config_path(), 'v1');
		my $obj  = new_object($file);
		$REACH{ $STATE{handler} }->($obj);
		my $handler = $SIG{USR1};

		Object::Configure::register_object($CFG{class}, my $second = new_object($file));
		is($SIG{USR1}, $handler, 'same handler: not installed twice');
		is(Object::Configure::get_signal_handler_info()->{original_usr1}, $CFG{sig_default}, 'saved handler unchanged');
		is(registry_size(), 2, 'both objects registered');
	});
	done_testing();
};

subtest 'State: S0 -> Trigger: enable_hot_reload -> State: S2 (no object needed)' => sub {
	in_fresh_state(sub {
		my $pid = Object::Configure::enable_hot_reload(interval => $CFG{idle_interval});
		ok($pid && kill(0, $pid), 'watcher forked and running');
		is(ref($SIG{USR1}), 'CODE', 'handler installed before the fork');
		is(Object::Configure::get_signal_handler_info()->{original_usr1}, $CFG{sig_default}, 'previous handler saved');
		is(registry_size(), 0, 'nothing registered');
	});
	done_testing();
};

subtest 'State: S1 -> Trigger: enable_hot_reload -> State: S2 (handler kept)' => sub {
	in_fresh_state(sub {
		$REACH{ $STATE{handler} }->(new_object(write_config(config_path(), 'v1')));
		my $handler = $SIG{USR1};
		my $pid = Object::Configure::enable_hot_reload(interval => $CFG{idle_interval});
		ok($pid && kill(0, $pid), 'watcher forked');
		is($SIG{USR1}, $handler, 'same handler');
	});
	done_testing();
};

subtest 'State: S2 -> Trigger: enable_hot_reload -> State: S2 (idempotent)' => sub {
	in_fresh_state(sub {
		$REACH{ $STATE{watching} }->(new_object(write_config(config_path(), 'v1')));
		my $pid = Object::Configure::get_signal_handler_info()->{watcher_pid};
		my @ret = Object::Configure::enable_hot_reload(interval => $CFG{idle_interval});
		is(scalar(@ret), 0, 'returns empty');
		is(Object::Configure::get_signal_handler_info()->{watcher_pid}, $pid, 'same watcher');
	});
	done_testing();
};

subtest 'State: S2 -> Trigger: disable_hot_reload -> State: S1' => sub {
	in_fresh_state(sub {
		$REACH{ $STATE{watching} }->(new_object(write_config(config_path(), 'v1')));
		my $pid = Object::Configure::get_signal_handler_info()->{watcher_pid};
		my @ret = Object::Configure::disable_hot_reload();
		is(scalar(@ret), 0, 'returns nothing');
		ok(!kill(0, $pid), 'watcher stopped and reaped');
		is(our_handler_live(), 1, 'handler still installed');
	});
	done_testing();
};

subtest 'State: S1 -> Trigger: restore_signal_handlers -> State: S0' => sub {
	in_fresh_state(sub {
		my $previous = sub { return };
		$SIG{USR1} = $previous;
		$REACH{ $STATE{handler} }->(new_object(write_config(config_path(), 'v1')));
		Object::Configure::restore_signal_handlers();
		is($SIG{USR1}, $previous, 'previous handler back');
		ok(!defined($Object::Configure::_usr1_guard), 'guard released');
		is(registry_size(), 1, 'objects stay registered');
	});
	done_testing();
};

subtest 'State: S2 -> Trigger: restore_signal_handlers -> State: S0 (watcher stopped first)' => sub {
	in_fresh_state(sub {
		$REACH{ $STATE{watching} }->(new_object(write_config(config_path(), 'v1')));
		my $pid = Object::Configure::get_signal_handler_info()->{watcher_pid};
		Object::Configure::restore_signal_handlers();
		ok(!kill(0, $pid), 'watcher stopped and reaped');
		is($SIG{USR1}, $CFG{sig_default}, 'previous handler back');
	});
	done_testing();
};

# RELOADING: a real SIGUSR1 sent with kill().  The steps must run in the
# documented order, the previous handler must run even when the reload dies,
# and the machine must return to the state it came from.
subtest 'State: S1 -> Trigger: SIGUSR1 -> State: R -> State: S1' => sub {
	in_fresh_state(sub {
		my $file = write_config(config_path(), 'v1');
		my $obj  = new_object($file);
		my @order;
		$SIG{USR1} = sub { push @order, 'previous' };
		$REACH{ $STATE{handler} }->($obj);

		write_config($file, 'v2, a longer value');
		kill('USR1', $$);
		ok(wait_until(sub { grep { $_ eq 'previous' } @order }, $CFG{signal_wait}), 'signal handled');
		is($obj->{value}, 'v2, a longer value', 'object updated in place');
		is_deeply(\@order, ['previous'], 'previous handler called once');
		is(state_of(), $STATE{handler}, 'back in S1');
	});
	done_testing();
};

subtest 'State: S2 -> Trigger: SIGUSR1 -> State: R (reload, callback, previous) -> State: S2' => sub {
	in_fresh_state(sub {
		my @order;
		$SIG{USR1} = sub { push @order, 'previous' };
		Object::Configure::enable_hot_reload(interval => $CFG{idle_interval}, callback => sub { push @order, 'callback' });
		my $real = \&Object::Configure::reload_config;
		my $guard = mock_scoped('Object::Configure::reload_config' => sub { push @order, 'reload'; return $real->(@_) });

		kill('USR1', $$);
		ok(wait_until(sub { @order >= 3 }, $CFG{signal_wait}), 'signal handled');
		is_deeply(\@order, [qw(reload callback previous)], 'steps in the documented order');
		is(state_of(), $STATE{watching}, 'back in S2');

		# A dying reload is reported; the later steps still run
		undef $guard;
		@order = ();
		my @warnings;
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		my $die = mock_scoped('Object::Configure::reload_config' => sub { die "boom\n" });
		kill('USR1', $$);
		ok(wait_until(sub { @order >= 2 }, $CFG{signal_wait}), 'signal handled after a failed reload');
		is_deeply(\@order, [qw(callback previous)], 'callback and previous handler still run');
		ok((grep { index($_, "$MSG{hot_failed}boom") == 0 } @warnings), 'failure reported with carp');
		is(state_of(), $STATE{watching}, 'still S2');
	});
	done_testing();
};

# The full loop with a real watcher: edit -> watcher -> SIGUSR1 -> R -> S2
subtest 'State: S2 -> Trigger: config file changes (watcher sends SIGUSR1) -> State: R -> State: S2' => sub {
	in_fresh_state(sub {
		my $file  = write_config(config_path(), 'v1');
		my $obj   = new_object($file);
		my $calls = 0;
		Object::Configure::register_object($CFG{class}, $obj);
		Object::Configure::enable_hot_reload(interval => $CFG{watch_interval}, callback => sub { $calls++ });

		write_config($file, 'v2, a longer value');
		ok(wait_until(sub { $calls }, $CFG{signal_wait}), 'watcher signalled the edit');
		is($obj->{value}, 'v2, a longer value', 'object updated');
		is(state_of(), $STATE{watching}, 'back in S2');
	});
	done_testing();
};

# "configure() reads a file -> same; the file is remembered; a watcher
# started LATER checks it": a running watcher does not see the new file, and
# a restarted one does.
subtest 'State: S2 -> Trigger: configure() reads a new file -> State: S2 (watched only by a later watcher)' => sub {
	in_fresh_state(sub {
		my $calls = 0;
		Object::Configure::register_object($CFG{class}, new_object(write_config(config_path(), 'v1')));
		Object::Configure::enable_hot_reload(interval => $CFG{watch_interval}, callback => sub { $calls++ });

		my $late = write_config(config_path(), 'late1');
		my $obj  = new_object($late);
		Object::Configure::register_object($CFG{class}, $obj);
		ok(exists($Object::Configure::_config_file_stats{$late}), 'file remembered');
		is(state_of(), $STATE{watching}, 'still S2');

		write_config($late, 'late2, a longer value');
		ok(!wait_until(sub { $calls }, $CFG{quiet_wait}), 'the running watcher does not see it');

		Object::Configure::disable_hot_reload();
		Object::Configure::enable_hot_reload(interval => $CFG{watch_interval}, callback => sub { $calls++ });
		write_config($late, 'late3, a longer value still');
		ok(wait_until(sub { $calls }, $CFG{signal_wait}), 'a watcher started later sees it');
		is($obj->{value}, 'late3, a longer value still', 'object updated');
	});
	done_testing();
};

# "other code assigns $SIG{USR1} -> same*": our handler is no longer live,
# reloads stop, the other code's handler gets the signal, and releasing the
# guard (what END does) keeps that handler.
subtest 'State: S1 -> Trigger: other code assigns $SIG{USR1} -> State: S1 (handler not live)' => sub {
	in_fresh_state(sub {
		my $file = write_config(config_path(), 'v1');
		my $obj  = new_object($file);
		$REACH{ $STATE{handler} }->($obj);

		my $theirs = 0;
		my $other  = sub { $theirs++ };
		$SIG{USR1} = $other;
		is(state_of(), $STATE{handler}, 'state unchanged');
		is(our_handler_live(), 0, 'our handler is no longer live');

		write_config($file, 'v2, a longer value');
		kill('USR1', $$);
		ok(wait_until(sub { $theirs }, $CFG{signal_wait}), 'their handler got the signal');
		is($obj->{value}, 'v1', 'no reload');

		undef $Object::Configure::_usr1_guard;
		is($SIG{USR1}, $other, 'teardown keeps their handler');
	});
	done_testing();
};

# --------------------------------------------------------------------------
# Temporal trigger: SIGTERM ignored -> SIGKILL after $KILL_TIMEOUT
# --------------------------------------------------------------------------

# A watcher stub that ignores SIGTERM stands in for a stuck watcher.  The
# module's clock is warped forward on every call, so the escalation happens
# at once instead of after five real seconds.
subtest 'State: S2 -> Trigger: disable_hot_reload, SIGTERM ignored, timeout passes -> State: S1' => sub {
	in_fresh_state(sub {
		$REACH{ $STATE{handler} }->(new_object(write_config(config_path(), 'v1')));

		pipe(my $rd, my $wr) or die "pipe: $!";
		my $pid = fork();
		die "fork: $!" unless defined $pid;
		if($pid == 0) {
			close($rd);
			$SIG{TERM} = 'IGNORE';
			syswrite($wr, 'R');	# ready: SIGTERM is now ignored
			close($wr);
			sleep($CFG{child_lifetime});
			POSIX::_exit(0);
		}
		close($wr);
		sysread($rd, my $ready, 1);
		close($rd);
		%Object::Configure::_config_watchers = (pid => $pid);
		is(state_of(), $STATE{watching}, 'S2 with a stubborn watcher');

		freeze_time($CFG{epoch});
		my $clock = mock_scoped('Object::Configure::time' => sub {
			my $t = now();
			advance_time($CFG{time_step} => 'seconds');
			return $t;
		});
		# Without the escalation, disable_hot_reload() would block until the
		# stub exits by itself; the alarm turns that into a prompt failure
		my $started = Time::HiRes::time();
		my $finished = eval {
			local $SIG{ALRM} = sub { die "timed out\n" };
			alarm($CFG{signal_wait});
			Object::Configure::disable_hot_reload();
			alarm(0);
			1;
		};
		alarm(0);
		my $took = Time::HiRes::time() - $started;
		undef $clock;
		Test::Mockingbird::TimeTravel::restore_all();

		ok($finished, 'disable_hot_reload() returned') or verbose_diag("disable_hot_reload(): $@");
		cmp_ok($took, '<', $CFG{kill_timeout}, 'no real wait for the timeout');
		my $killed = (waitpid($pid, POSIX::WNOHANG()) != 0) || !kill(0, $pid);
		ok($killed, 'stubborn watcher killed and reaped');
		if(!$killed) {	# never leave the stub behind
			kill('KILL', $pid);
			waitpid($pid, 0);
		}
		%Object::Configure::_config_watchers = ();
		is(state_of(), $STATE{handler}, 'now in S1');
	});
	done_testing();
};

# --------------------------------------------------------------------------
# Transitions out of the machine
# --------------------------------------------------------------------------

# "the program dies without END -> the watcher exits by itself".  A forked
# child enables hot reload and leaves with _exit (no END blocks); the
# watcher holds the write end of a pipe, so EOF means it has exited.
subtest 'State: S2 -> Trigger: program dies without END -> watcher exits by itself' => sub {
	in_fresh_state(sub {
		pipe(my $reader, my $writer) or die "pipe: $!";
		my $pid = fork();
		die "fork: $!" unless defined $pid;
		if($pid == 0) {
			close($reader);
			Object::Configure::enable_hot_reload(interval => $CFG{watch_interval});
			POSIX::_exit(0);
		}
		close($writer);
		waitpid($pid, 0);
		ok(eof_within($reader, $CFG{signal_wait}), 'watcher exited after its parent died');
		close($reader);
	});
	done_testing();
};

# "program END -> watcher stopped, then the saved handler put back".  A real
# program (separate perl) whose END block is compiled before the module's, so
# it runs after it.  The watcher's interval is an hour, so EOF on its pipe
# can only mean END stopped it.
subtest 'State: S2 -> Trigger: program END -> watcher stopped, previous handler back' => sub {
	in_fresh_state(sub {
		my $dir    = tempdir(CLEANUP => 1);
		my $out    = File::Spec->catfile($dir, 'end.out');
		my $script = File::Spec->catfile($dir, 'end.pl');
		open(my $fh, '>', $script) or die "$script: $!";
		print $fh <<'CHILD';
use strict;
use warnings;
my ($out, $interval) = @ARGV;
our $program;
END {
	open(my $fh, '>>', $out) or die "$out: $!";
	print $fh 'after_end=', ((ref($SIG{USR1}) && $SIG{USR1} == $program) ? 'program' : 'other'), "\n";
	close($fh);
}
use Object::Configure;
$program = sub { return };
$SIG{USR1} = $program;
my $pid = Object::Configure::enable_hot_reload(interval => $interval);
open(my $fh, '>', $out) or die "$out: $!";
print $fh "watcher=$pid\n";
close($fh);
CHILD
		close($fh) or die "$script: $!";

		my ($reader, $writer) = inheritable_pipe();
		local $ENV{PERL5LIB} = join($Config{path_sep}, grep { !ref } @INC);
		is(system($^X, $script, $out, $CFG{idle_interval}), 0, 'program ran and exited cleanly');
		close($writer);
		ok(eof_within($reader, $CFG{signal_wait}), 'END stopped the watcher');
		close($reader);

		open(my $in, '<', $out) or die "$out: $!";
		my %got = map { chomp; split /=/, $_, 2 } <$in>;
		close($in);
		like($got{watcher} // '', qr/\A\d+\z/, 'a watcher was running');
		is($got{after_end}, 'program', "the program's handler was put back");
	});
	done_testing();
};

# --------------------------------------------------------------------------
# Invalid transitions: refused without changing the state
# --------------------------------------------------------------------------

subtest 'State: S0 -> Trigger: register_object with bad arguments -> refused, State: S0' => sub {
	in_fresh_state(sub {
		throws_ok { Object::Configure::register_object($CFG{class}) } qr/\Q$MSG{register_usage}\E/, 'missing object';
		throws_ok { Object::Configure::register_object($CFG{class}, {}) } qr/\Q$MSG{register_blessed}\E/, 'unblessed object';
		is(state_of(), $STATE{idle}, 'still S0');
		is($SIG{USR1}, $CFG{sig_default}, 'no handler installed');
		is(registry_size(), 0, 'nothing registered');
	});
	done_testing();
};

subtest 'State: S1 -> Trigger: register_object with an unblessed object -> refused, State: S1' => sub {
	in_fresh_state(sub {
		$REACH{ $STATE{handler} }->(new_object(write_config(config_path(), 'v1')));
		my $handler = $SIG{USR1};
		throws_ok { Object::Configure::register_object($CFG{class}, []) } qr/\Q$MSG{register_blessed}\E/, 'refused';
		is(state_of(), $STATE{handler}, 'still S1');
		is($SIG{USR1}, $handler, 'handler untouched');
		is(registry_size(), 1, 'registry untouched');
	});
	done_testing();
};

# The callback is checked before anything changes: no handler is installed
# and no watcher is forked, from S0 or from S2.
subtest 'State: S0 / S2 -> Trigger: enable_hot_reload with a bad callback -> refused, state unchanged' => sub {
	in_fresh_state(sub {
		throws_ok { Object::Configure::enable_hot_reload(callback => 'main::handler') } qr/\Q$MSG{callback_code}\E/, 'refused in S0';
		is(state_of(), $STATE{idle}, 'still S0: no handler, no watcher');

		$REACH{ $STATE{watching} }->(new_object(write_config(config_path(), 'v1')));
		my $pid = Object::Configure::get_signal_handler_info()->{watcher_pid};
		throws_ok { Object::Configure::enable_hot_reload(callback => {}) } qr/\Q$MSG{callback_code}\E/, 'refused in S2';
		is(state_of(), $STATE{watching}, 'still S2');
		is(Object::Configure::get_signal_handler_info()->{watcher_pid}, $pid, 'same watcher');
	});
	done_testing();
};

# The diagram has no SIGUSR1 edge out of S0.  With the program's own handler
# in place (Perl's default would end this test), the signal reaches only that
# handler: objects that stayed registered after a restore are not reloaded.
subtest 'State: S0 -> Trigger: SIGUSR1 -> no transition (Object::Configure does nothing)' => sub {
	in_fresh_state(sub {
		my $file = write_config(config_path(), 'v1');
		my $obj  = new_object($file);
		$REACH{ $STATE{handler} }->($obj);
		Object::Configure::restore_signal_handlers();

		my $theirs = 0;
		$SIG{USR1} = sub { $theirs++ };
		write_config($file, 'v2, a longer value');
		kill('USR1', $$);
		ok(wait_until(sub { $theirs }, $CFG{signal_wait}), "the program's handler ran");
		is($obj->{value}, 'v1', 'no reload');
		is(state_of(), $STATE{idle}, 'still S0');
	});
	done_testing();
};

# Row "any / reload_config(), called directly / same": a self-loop that runs
# step 1 of RELOADING only - objects are updated, but neither the callback
# nor the previous handler is called.
subtest 'State: S0 / S1 / S2 -> Trigger: reload_config() called directly -> same state' => sub {
	in_fresh_state(sub {
		my $file = write_config(config_path(), 'v1');
		my $obj  = new_object($file);
		my $previous = 0;
		$SIG{USR1} = sub { $previous++ };
		foreach my $state ($STATE{idle}, $STATE{handler}, $STATE{watching}) {
			Object::Configure::register_object($CFG{class}, $obj) if $state eq $STATE{handler};
			Object::Configure::enable_hot_reload(interval => $CFG{idle_interval}) if $state eq $STATE{watching};
			is(state_of(), $state, "in $state");
			Object::Configure::reload_config();
			is(state_of(), $state, "still $state after reload_config()");
		}
		is($previous, 0, 'the previous handler is not called by a direct reload');
	});
	done_testing();
};

# The Windows paragraph under the table: there is no SIGUSR1, so the process
# stays in S0.  register_object() saves the previous handler without
# installing one, no watcher is started, and get_signal_handler_info()
# reports hot_reload_active false.  Windows is simulated through $^O.
subtest 'Windows (simulated): no trigger installs a handler or starts a watcher' => sub {
	in_fresh_state(sub {
		local $^O = $CFG{windows};
		my $obj = new_object(write_config(config_path(), 'v1'));
		Object::Configure::register_object($CFG{class}, $obj);
		my @ret = Object::Configure::enable_hot_reload(interval => $CFG{idle_interval});
		is(scalar(@ret), 0, 'enable_hot_reload() returns empty');
		ok(!defined(Object::Configure::get_signal_handler_info()->{watcher_pid}), 'no watcher');
		is($SIG{USR1}, $CFG{sig_default}, 'no handler installed');
		ok(!Object::Configure::get_signal_handler_info()->{hot_reload_active}, 'reported inactive');
		is(state_of(), $STATE{idle}, 'still in S0');
		Object::Configure::restore_signal_handlers();
	});
	done_testing();
};

# --------------------------------------------------------------------------
# Life cycle of a registered object
# --------------------------------------------------------------------------

subtest 'Object: REGISTERED -> Trigger: reload_config -> UPDATED IN PLACE -> REGISTERED' => sub {
	in_fresh_state(sub {
		my $file = write_config(config_path(), 'v1');
		my $obj  = new_object($file);
		$obj->{_private} = 'mine';
		Object::Configure::register_object($CFG{class}, $obj);

		write_config($file, 'v2, a longer value');
		is(Object::Configure::reload_config(), 1, 'one object reloaded');
		is($obj->{value}, 'v2, a longer value', 'settings updated in place');
		is($obj->{_private}, 'mine', 'keys starting with _ untouched');
		is(registry_size(), 1, 'still registered');
	});
	done_testing();
};

subtest 'Object: REGISTERED -> Trigger: last reference dropped -> FREED -> Trigger: reload_config -> removed' => sub {
	in_fresh_state(sub {
		my $obj = new_object(write_config(config_path(), 'v1'));
		Object::Configure::register_object($CFG{class}, $obj);
		my $watch = $obj;
		weaken($watch);
		undef $obj;
		ok(!defined($watch), 'object freed');
		is(registry_size(), 1, 'dead reference still listed');
		is(Object::Configure::reload_config(), 0, 'nothing to reload');
		is(registry_size(), 0, 'dead reference removed');
	});
	done_testing();
};

# Pruning on registration happens when the list reaches the floor (64): the
# live object and the one being registered stay; every dead one goes.
subtest 'Object: FREED -> Trigger: register_object once the list has doubled -> removed' => sub {
	in_fresh_state(sub {
		my $file = write_config(config_path(), 'v1');
		my $live = new_object($file);
		Object::Configure::register_object($CFG{class}, $live);
		Object::Configure::register_object($CFG{class}, bless({}, $CFG{class})) for 1 .. $CFG{prune_floor} - 2;
		is(registry_size(), $CFG{prune_floor} - 1, 'below the floor: nothing removed');

		Object::Configure::register_object($CFG{class}, bless({}, $CFG{class}));
		is(registry_size(), 2, 'at the floor: dead references removed');
		is(Object::Configure::reload_config(), 1, 'the live object survived');
	});
	done_testing();
};

done_testing();
