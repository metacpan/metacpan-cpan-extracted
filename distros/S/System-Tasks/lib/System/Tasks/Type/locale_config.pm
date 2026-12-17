package System::Tasks::Type::locale_config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::Locale::Config;
use System::InvAndConf::Packages::Target;
use System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::FreeBSD;
use System::Tasks             qw(job_config);
use System::Tasks::UnitConfig ();

=head1 NAME

System::Tasks::Type::locale_config - setting the default locale and which locales are there from a config

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'locale_config',
            job_details => { config => { default => { LANG => 'en_US.UTF-8' }, available => [ 'en_US.UTF-8', 'de_DE.UTF-8' ] } },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Sets the default locale and which locales are there up as the C<config> in the job details says, see L<System::InvAndConf::Locale::Config/Config>.

On FreeBSD, each running jail is set up the same way after the host,
but for those in C<exclude_jails>, or all with C<*>. A jail's files are
written from the host, and only C<cap_mkdb> is run inside it, via
C<jexec>. A jail sharing the host's root is left out, as it is the
host's.

A failed step stops the rest of that host or jail, but not the others.
A refused locale fails the task, see
L<System::InvAndConf::Locale::Config/Locales>. Only new logins and
services started after see a new default. Nothing is restarted.

The job details are...

- dry_run :: Only say what would be done.

=head1 METHODS

=head2 run

Runs a locale_config task: plans it via L</plan>, then does the steps and
writes the report via L<System::Tasks::UnitConfig/run_plan>.

Takes and returns what a type's C<run> does, see
L<System::Tasks/TASK TYPES>. The task fails with exit 1 if it could not
be planned, such as not running as root, or with the first failed
step's state and exit. Dies if the config is not valid.

    my $result = System::Tasks::Type::locale_config->run( $tasks, { id => 4, job_type => 'locale_config', job_details => { config => $config } },
        $out, $opts );
    # { state => 'ok', exit => 0, start_time => ..., end_time => ... }

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $plan = plan( details => $task->{job_details} );

	return System::Tasks::UnitConfig->run_plan( $tasks, $task, $out, $opts, $plan, \&report );
}

=head1 FUNCTIONS

These are what L</run> is made of, for planning or reporting a task
without running it.

=head2 plan

Works out what a locale_config task does. Dies if the config is not
valid, before anything is changed.

- details :: The job details, with C<config>.

- os :: As C<$OSNAME>, for tests.

- jails :: Array ref of the running jails, hash refs of C<name> and
C<path>, for tests. Found via
L<System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::FreeBSD/jails>
on FreeBSD if not given.

- facts :: Code ref given a target, as for
L<System::InvAndConf::Locale::Config/facts>, returning its facts, for
tests.

Returns a hash ref of C<dry_run>, C<missing>, 1 if there was no
config, C<error>, why it can not be done at all, such as not
running as root, and C<plan>, the plans of the host and each jail
together, a hash ref of C<skipped>, C<steps>, and C<not_run>, as from
L<System::InvAndConf::Locale::Config/plan>, each with C<target>, C<''>
for the host, else C<jail/NAME>. A jail that can not be planned is a
skipped item of C<kind> C<jail>, failing the task.

    my $plan = plan( details => { config => $config } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = ref( $opts{details} ) eq 'HASH' ? $opts{details} : {};
	my %plan    = ( dry_run => ( $details->{dry_run} ? 1 : 0 ), missing => 0, error => undef, plan => undef );

	my $config = job_config( $details, 'System::InvAndConf::Locale::Config' );
	if ( !defined($config) ) {
		$plan{missing} = 1;
		return \%plan;
	}

	my %merged = ( skipped => [], steps => [], not_run => [] );
	my $add    = sub {
		my ( $label, $target_plan ) = @_;
		foreach my $list (qw(skipped steps not_run)) {
			push(
				@{ $merged{$list} },
				map {
					my %step = ( %{$_}, target => $label );
					# each target its own group, so a failure in one leaves the rest be
					$step{group} .= ':' . $label if defined( $step{group} );
					\%step;
				} @{ $target_plan->{$list} // [] }
			);
		} ## end foreach my $list (qw(skipped steps not_run))
	}; ## end $add = sub
	my $plan_target = sub {
		my ($target) = @_;
		my %manage = ( config => $config, dry_run => $plan{dry_run}, target => $target );
		$manage{os}    = $opts{os}               if defined( $opts{os} );
		$manage{facts} = $opts{facts}->($target) if defined( $opts{facts} );
		return System::InvAndConf::Locale::Config->plan(%manage);
	};

	my $host_plan = eval { $plan_target->( {} ) };
	if ( !defined($host_plan) ) {
		$plan{error} = $EVAL_ERROR || 'unknown error';
		$plan{error} =~ s/\s+\z//;
		return \%plan;
	}
	$add->( '', $host_plan );

	my $os = $opts{os} // $OSNAME;
	if ( $os eq 'freebsd' && !System::InvAndConf::Locale::Config::excluded( $config, '*' ) ) {
		my $jails = $opts{jails}
			// eval { System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::FreeBSD->jails };
		if ( !defined($jails) ) {
			my $error = $EVAL_ERROR || 'unknown error';
			$error =~ s/\s+\z//;
			push(
				@{ $merged{skipped} },
				{
					target => '',
					kind   => 'jail',
					name   => 'jails',
					why    => 'could not be listed, ' . $error,
					fail   => 1
				}
			);
			$jails = [];
		} ## end if ( !defined($jails) )
		foreach my $jail ( sort { $a->{name} cmp $b->{name} } @{$jails} ) {
			next if System::InvAndConf::Locale::Config::excluded( $config, $jail->{name} );
			my $label = 'jail/' . $jail->{name};
			my $path  = $jail->{path} // '';
			next if $path ne '' && System::InvAndConf::Packages::Target::same_root($path);
			my $jail_plan = eval {
				die("it has no path\n") if $path eq '';
				$plan_target->( { jail => $jail->{name}, root => $path } );
			};
			if ( !defined($jail_plan) ) {
				my $error = $EVAL_ERROR || 'unknown error';
				$error =~ s/\s+\z//;
				push(
					@{ $merged{skipped} },
					{ target => $label, kind => 'jail', name => $jail->{name}, why => $error, fail => 1 }
				);
				next;
			}
			$add->( $label, $jail_plan );
		} ## end foreach my $jail ( sort { $a->{name} cmp $b->{name...}})
	} ## end if ( $os eq 'freebsd' && !System::InvAndConf::Locale::Config::excluded...)
	$plan{plan} = \%merged;

	return \%plan;
} ## end sub plan

=head2 report

Says how a locale_config task went, what was done, what failed, and
what was skipped and why, or for a dry run what would have been done,
those of a jail starting with C<jail/NAME:>.

- plan :: The plan from L</plan>.

- results :: Array ref of hash refs of C<summary> and C<state>, C<ok>,
or how the step ended, in the order run. Not needed for a dry run.

    print report( $plan, [ { summary => 'set the default locale to LANG=C.UTF-8', state => 'ok' } ] );
    # did: set the default locale to LANG=C.UTF-8
    # new logins and services started from now on see the new default

=cut

sub report {
	my ( $plan, $results ) = @_;

	return "no locale config given, nothing to do\n" if $plan->{missing};
	return 'not done, ' . $plan->{error} . "\n"      if defined( $plan->{error} );

	my $where = sub { return $_[0]{target} eq '' ? '' : $_[0]{target} . ': ' };
	my @lines;
	push( @lines, 'dry run, nothing was changed' ) if $plan->{dry_run};
	foreach my $skipped ( @{ $plan->{plan}{skipped} } ) {
		push( @lines, $where->($skipped) . $skipped->{kind} . ' ' . $skipped->{name} . ': ' . $skipped->{why} );
	}
	my $new_default = 0;
	if ( $plan->{dry_run} ) {
		push( @lines, map { $where->($_) . 'would ' . $_->{summary} } @{ $plan->{plan}{not_run} } );
	} else {
		my @done = @{ $results // [] };
		foreach my $index ( 0 .. $#{ $plan->{plan}{steps} } ) {
			my $step   = $plan->{plan}{steps}[$index];
			my $result = $done[$index];
			# not run, as one before it failed or the rest were stopped
			if ( !defined($result) || $result->{state} eq 'not_run' ) {
				push( @lines, $where->($step) . 'not done: ' . $step->{summary} );
			} elsif ( $result->{state} eq 'ok' ) {
				push( @lines, $where->($step) . 'did: ' . $step->{summary} );
				$new_default = 1 if $step->{kind} eq 'default';
			} else {
				push( @lines, $where->($step) . 'failed, ' . $result->{state} . ': ' . $step->{summary} );
			}
		} ## end foreach my $index ( 0 .. $#{ $plan->{plan}{steps...}})
	} ## end else [ if ( $plan->{dry_run} ) ]
	return "nothing changed\n"                                                        if !defined( $lines[0] );
	push( @lines, 'new logins and services started from now on see the new default' ) if $new_default;

	return join( '', map { $_ . "\n" } @lines );
} ## end sub report

1;
