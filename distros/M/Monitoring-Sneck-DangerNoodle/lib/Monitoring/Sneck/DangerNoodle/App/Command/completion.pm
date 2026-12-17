package Monitoring::Sneck::DangerNoodle::App::Command::completion;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English    qw(-no_match_vars);
use List::Util qw(first);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::completion - prints shell completion for dangernoodle

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Seconds to wait for the daemon when asking it for names only it knows,
# see _reported_names.
our $NAMES_TIMEOUT = 5;

=head1 SYNOPSIS

    dangernoodle completion bash
    dangernoodle completion zsh
    dangernoodle completion names <kind>

=head1 DESCRIPTION

Prints a bash or zsh completion script, generated from the commands,
their actions, and their options, so it matches the installed version.
Options are only offered for the actions they apply to, as set by each
command's C<option_actions>.

Names and IDs, such as slugs, templates, and job IDs, are looked up
from the management daemon as they are completed, via C<completion
names>, for the options and args each command's C<option_names> and
C<arg_names> name. See L</name_sources> for the kinds. Lookups are kept
for 60 seconds by the shell. Only names the ACL allows listing are
offered, and nothing is if the daemon cannot be reached. A -S or
--socket already on the line is used for the lookup. Inventory and job
types are looked up the same way, as the daemon knows of area sections
and job types from other distros the CLI does not, but the CLI's own
are offered even if the daemon cannot be reached.

Options taking fixed values, such as job states, ACL
permissions, CMDB formats, and timezones, complete from those, set by
each command's C<option_values>. Other option values and args fall back
to file names.

C<completion names> prints the names of one kind, one per line, for the
scripts. IDs and fingerprints are followed by a tab and a short
description, which zsh shows beside them.

Load it for the current shell:

    eval "$(dangernoodle completion bash)"
    eval "$(dangernoodle completion zsh)"

Or install it where the shell looks for completions, such as:

- bash, FreeBSD :: /usr/local/share/bash-completion/completions/dangernoodle

- bash, Debian :: /usr/share/bash-completion/completions/dangernoodle

- zsh, FreeBSD :: /usr/local/share/zsh/site-functions/_dangernoodle

- zsh, Debian :: /usr/share/zsh/vendor-completions/_dangernoodle

=cut

sub abstract { return 'print shell completion for bash or zsh' }

sub usage_desc { return '%c completion <bash|zsh|names> [kind]' }

sub actions {
	return {
		bash  => 'action_bash',
		zsh   => 'action_zsh',
		names => 'action_names',
	};
}

sub action_bash {
	my ($self) = @_;

	print $self->bash_script;

	return;
}

sub action_zsh {
	my ($self) = @_;

	print $self->zsh_script;

	return;
}

# Errors print nothing, as this runs while completing.
sub action_names {
	my ( $self, $opt, $kind ) = @_;

	my $source = $self->name_sources->{ $kind // '' };
	return if !defined($source);

	my @names;
	if ( ref($source) ) {
		my ( $command, $column, $described ) = @{$source};
		my $result = eval { $self->call( $command, {} ) };
		if ( !defined($result) ) {
			return;
		}
		if ( ref( $result->{rows} ) ne 'ARRAY' ) {
			return;
		}
		my @described_columns;
		if ( defined($described) ) {
			@described_columns = @{$described};
		}
		foreach my $row ( @{ $result->{rows} } ) {
			next if !defined( $row->{$column} );
			my $description = _describe_row( $row, @described_columns );
			push( @names, [ $row->{$column}, $description ] );
		}
	} else {
		my @entries = eval { $self->$source };
		foreach my $entry (@entries) {
			if ( ref($entry) ) {
				push( @names, $entry );
			} else {
				push( @names, [$entry] );
			}
		}
	} ## end else [ if ( ref($source) ) ]

	my %names;
	foreach my $name_pair (@names) {
		my ( $name, $description ) = @{$name_pair};
		$names{$name} = $description;
	}
	foreach my $name ( sort( keys(%names) ) ) {
		my $description = $names{$name} // '';
		$description =~ s/\s+/ /g;
		my $line = $name;
		if ( $description ne '' ) {
			$line .= "\t" . $description;
		}
		print $line . "\n";
	}

	return;
} ## end sub action_names

# _describe_row
#
# Builds a short description of a row from some of its columns, for
# showing beside a ID when completing.
#
# Args...
#   - row :: Hash ref of the row, as returned by the daemon.
#   - columns :: List of the column names to use, in order.
#
# Returns the non-empty values joined by ", ", array refs being joined
# by spaces, or a empty string if none have a value.
#
# Example...
#   _describe_row( { state => 'done', job_type => 'shell', name => undef }, 'state', 'job_type', 'name' );
#   # 'done, shell'
sub _describe_row {
	my ( $row, @columns ) = @_;

	my @values;
	foreach my $column (@columns) {
		my $value = $row->{$column};
		if ( ref($value) eq 'ARRAY' ) {
			push( @values, join( ' ', grep { defined($_) } @{$value} ) );
		} else {
			push( @values, $value );
		}
	}

	return join( ', ', grep { defined($_) && $_ ne '' } @values );
} ## end sub _describe_row

# _slug_group_names
#
# Lists every slug:group: pair, for completing the start of a new full
# name, such as for instance move, where the slug and group need not
# have a instance yet.
#
# Args...
#   None.
#
# Returns a list of strings in the form slug:group:, each ending in a
# colon so the shell adds no space after it. Dies if listing fails.
#
# Example...
#   my @pairs = $self->_slug_group_names;
#   # ( 'mail:mx:', 'mail:web:', 'www:mx:', 'www:web:' )
sub _slug_group_names {
	my ($self) = @_;

	my @groups = map { $_->{name} } @{ $self->call( 'group.list', {} )->{rows} };

	my $slugs = $self->call( 'slug.list', {} )->{rows};

	my @pairs;
	foreach my $slug_row ( @{$slugs} ) {
		my $slug = $slug_row->{name};
		foreach my $group (@groups) {
			push( @pairs, $slug . ':' . $group . ':' );
		}
	}

	return @pairs;
} ## end sub _slug_group_names

# _task_ids
#
# Lists the IDs of the 100 newest tasks the user may see.
#
# Args...
#   None.
#
# Returns a list of array refs, each of a task ID and a description of
# it, its job, instance, and state. Dies if listing them fails.
#
# Example...
#   my @ids = $self->_task_ids;
#   # ( [ 101, 'job 12, www:web:host1, done' ], ... )
sub _task_ids {
	my ($self) = @_;

	my $tasks = $self->call( 'task.list', { limit => 100 } )->{rows};

	my @ids;
	foreach my $task ( @{$tasks} ) {
		my %described_task = %{$task};
		$described_task{job} = 'job ' . $task->{job_id};
		my $description = _describe_row( \%described_task, 'job', 'full_name', 'state' );
		push( @ids, [ $task->{id}, $description ] );
	}

	return @ids;
} ## end sub _task_ids

# _reported_names
#
# Asks the daemon, via inventory.names, for the names only it knows,
# the area sections instances have sent and the job types of units from
# other distros agents report. Gives up after $NAMES_TIMEOUT seconds.
#
# Args...
#   - list :: Which list, 'sections' or 'unit_job_types'.
#
# Returns a list of the names, each lower case letters, digits, and _,
# anything else being dropped. Empty on any error, such as the daemon
# not being reachable, a timeout, or no inventory.list.
#
# Example...
#   $self->_reported_names('sections');          # ( 'poudriere_jails', 'poudriere_ports' )
#   $self->_reported_names('unit_job_types');    # ( 'poudriere_config' )
sub _reported_names {
	my ( $self, $list ) = @_;

	my $result = eval {
		local $SIG{ALRM} = sub { die( 'timed out' . "\n" ) };
		alarm($NAMES_TIMEOUT);
		my $names = $self->call( 'inventory.names', {} );
		alarm(0);
		$names;
	};
	alarm(0);
	return () if ref($result) ne 'HASH' || ref( $result->{$list} ) ne 'ARRAY';

	return grep { defined($_) && !ref($_) && /\A[a-z][a-z0-9_]*\z/ } @{ $result->{$list} };
} ## end sub _reported_names

# _inventory_type_names
#
# Lists the inventory types, for -t of inventory and evidence, those
# the CLI knows plus the area sections the daemon knows of, falling back
# to only those the CLI knows if it can not be asked.
#
# Args...
#   None.
#
# Returns a list of type names, unsorted, possibly with repeats.
#
# Example...
#   my @types = $self->_inventory_type_names;
#   # ( 'agent_settings', 'audit', ..., 'poudriere_jails' )
sub _inventory_type_names {
	my ($self) = @_;

	require Monitoring::Sneck::DangerNoodle::Inventory;

	return ( keys(%Monitoring::Sneck::DangerNoodle::Inventory::TYPES), $self->_reported_names('sections') );
}

# _job_type_names
#
# Lists the job types, for -t of job, cron, template, and task, those
# the CLI knows plus those of units from other distros agents report,
# falling back to only those the CLI knows if the daemon can not be
# asked.
#
# Args...
#   None.
#
# Returns a list of job type names, unsorted, possibly with repeats.
#
# Example...
#   my @job_types = $self->_job_type_names;
#   # ( 'ansible', 'shell', ..., 'poudriere_config' )
sub _job_type_names {
	my ($self) = @_;

	require Monitoring::Sneck::DangerNoodle::Jobs;

	return ( keys(%Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES), $self->_reported_names('unit_job_types') );
}

=head1 METHODS

=head2 name_sources

Returns a hash ref of the kinds of name C<completion names> can look up,
each to one of:

- an array ref :: The daemon command listing them, the column of each
row holding the name, and optionally an array ref of the columns
describing it.

- a method name :: A method of this class returning the names, each a
name or an array ref of a name and its description.

The kinds are:

- slug, group :: Slug and group names.

- instance :: Instance names, as matched by -i.

- full-name :: Instance full names, C<slug:group:instance>.

- slug-group :: Every C<slug:group:> pair, for the start of a new full
name.

- template, cron, secret :: Template, cron, and secret names.

- cmdb :: CMDB system full names.

- job :: IDs of the 50 newest jobs.

- task :: IDs of the 100 newest tasks.

- regkey :: Registration key IDs.

- agent-build :: Agent build IDs.

- acl :: ACL entry IDs.

- waiver :: IDs of waivers that have not expired.

- vuln-exception :: IDs of vulnerability exceptions that have not expired.

- key :: Signing key fingerprints.

- inventory-type :: Inventory types, plus the area sections any instance
has sent.

- job-type :: Job types, plus those of the units from other distros
agents report.

Those two always offer the types the CLI knows, adding those from
C<inventory.names> when the daemon answers within 5 seconds and
C<inventory.list> allows it.

Beyond these, the scripts complete two kinds themselves, see
L</shell_kinds>, and a kind starting with C<pair->, such as C<pair-secret>,
is for values in the form C<NAME=value>, completing what follows the
C<=> as the rest of the kind.

    my ( $command, $column ) = @{ $self->name_sources->{'full-name'} };
    # ( 'instance.list', 'full_name' )

=cut

sub name_sources {
	return {
		'slug-group'     => '_slug_group_names',
		task             => '_task_ids',
		'inventory-type' => '_inventory_type_names',
		'job-type'       => '_job_type_names',
		slug             => [ 'slug.list',           'name' ],
		group            => [ 'group.list',          'name' ],
		instance         => [ 'instance.list',       'name' ],
		'full-name'      => [ 'instance.list',       'full_name' ],
		template         => [ 'template.list',       'name' ],
		cron             => [ 'cron.list',           'name' ],
		secret           => [ 'secret.list',         'name' ],
		cmdb             => [ 'cmdb.list',           'full_name' ],
		job              => [ 'job.list',            'id', [ 'state',       'job_type', 'name',   'description' ] ],
		regkey           => [ 'regkey.list',         'id', [ 'description', 'slugs',    'groups', 'instances' ] ],
		'agent-build'    => [ 'agent_build.list',    'id', [ 'state',       'agent_version', 'ctime' ] ],
		acl              => [ 'acl.list',            'id', [ 'permission', 'nss_users', 'nss_groups', 'description' ] ],
		waiver           => [ 'waiver.list',         'id', [ 'description', 'until' ] ],
		'vuln-exception' => [ 'vuln_exception.list', 'id', [ 'state',       'description', 'until' ] ],
		key              => [ 'key.list',            'fingerprint', [ 'key_type', 'comment' ] ],
	};
} ## end sub name_sources

=head2 shell_kinds

Returns the kinds of name the completion scripts complete themselves,
via the shell, not the daemon.

- local-user, local-group :: Users and groups from NSS. The CLI reaches
the daemon over a local socket, so it runs on the same host and sees the
same NSS users and groups.

    my @kinds = $self->shell_kinds;
    # ( 'local-group', 'local-user' )

=cut

sub shell_kinds {
	return ( 'local-group', 'local-user' );
}

=head2 completion_data

Collects what the completion scripts are generated from. Returns a hash
ref:

- globals :: Array ref of the global options, as returned by
L</parse_opt_spec>.

- commands :: Array ref of hash refs, sorted by name, each with:

    - name :: The command name.

    - abstract :: Its one line description.

    - actions :: Array ref of its action names, sorted. Empty if it takes
      none.

    - options :: Array ref of all its options, as returned by
      L</parse_opt_spec>, each plus:

        - kind :: The kind of name the value is, from its option_names.

        - values :: Array ref of the fixed values, from its option_values.
          Values it cannot get, such as from a module failing to load,
          are left out.

        - values_key :: C<command option>, when values is set.

    - action_options :: Hash ref of action names to array refs of the
      options that apply to that action.

    - arg_kinds :: Hash ref of action names to array refs of the kinds of
      name their args are, by position, undef for none, from its arg_names.

    my $data = $self->completion_data;
    # $data->{commands}[0]{name} is 'acl'

=cut

sub completion_data {
	my ($self) = @_;

	my $app  = $self->app;
	my %data = ( globals => [ map { $self->parse_opt_spec($_) } $app->global_opt_spec ], commands => [] );

	my %seen;
	foreach my $plugin ( sort $app->command_plugins ) {
		my $name = first { /\A\w/ } $plugin->command_names;
		next if !defined($name);
		next if $seen{$name};
		$seen{$name} = 1;

		my @options = map { $self->parse_opt_spec($_) } $plugin->opt_spec($app);
		my $actions = {};
		if ( $plugin->can('actions') ) {
			$actions = $plugin->actions;
		}
		my $applies = {};
		if ( $plugin->can('option_actions') ) {
			$applies = $plugin->option_actions;
		}
		my $kinds = {};
		if ( $plugin->can('option_names') ) {
			$kinds = $plugin->option_names;
		}
		my $args = {};
		if ( $plugin->can('arg_names') ) {
			$args = $plugin->arg_names;
		}
		my $values = {};
		if ( $plugin->can('option_values') ) {
			$values = eval { $plugin->option_values } // {};
		}

		foreach my $option ( grep { defined( $_->{value} ) } @options ) {
			my $long = $option->{names}[0];
			$option->{kind} = $kinds->{$long};
			next if ref( $values->{$long} ) ne 'ARRAY';
			$option->{values}     = $values->{$long};
			$option->{values_key} = $name . ' ' . $long;
		}

		my %action_options;
		foreach my $action ( keys( %{$actions} ) ) {
			my @applicable_options;
			foreach my $option (@options) {
				my $long = $option->{names}[0];
				if ( !defined( $applies->{$long} ) ) {
					push( @applicable_options, $option );
					next;
				}
				my $applies_to_action = first { $_ eq $action } @{ $applies->{$long} };
				if ( defined($applies_to_action) ) {
					push( @applicable_options, $option );
				}
			} ## end foreach my $option (@options)
			$action_options{$action} = \@applicable_options;
		} ## end foreach my $action ( keys( %{$actions} ) )

		my %arg_kinds;
		foreach my $action ( grep { $actions->{$_} } keys( %{$args} ) ) {
			if ( ref( $args->{$action} ) ) {
				$arg_kinds{$action} = $args->{$action};
			} else {
				$arg_kinds{$action} = [ $args->{$action} ];
			}
		}

		push(
			@{ $data{commands} },
			{
				name           => $name,
				abstract       => $plugin->abstract,
				actions        => [ sort( keys( %{$actions} ) ) ],
				options        => \@options,
				action_options => \%action_options,
				arg_kinds      => \%arg_kinds,
			}
		);
	} ## end foreach my $plugin ( sort $app->command_plugins)

	return \%data;
} ## end sub completion_data

=head2 parse_opt_spec

Parses one L<Getopt::Long::Descriptive> option spec entry, such as
C<[ 'slug|s=s@', 'slug patterns' ]>. Returns a list of one hash ref, or
an empty list for spacers and other entries without a spec.

- names :: Array ref of the names, without dashes, the first being the
long one used in C<option_actions>.

- value :: C<required> for C<=>, C<optional> for C<:>, or undef if it
takes none.

- repeat :: True for C<@> and C<+>, which may be given more than once.

- negate :: True for C<!>, which also gives a C<--no-> form.

- description :: The description.

    my ($option) = $self->parse_opt_spec( [ 'slug|s=s@', 'slug patterns' ] );
    # { names => [ 'slug', 's' ], value => 'required', repeat => 1, negate => 0,
    #   description => 'slug patterns' }

=cut

sub parse_opt_spec {
	my ( $self, $entry ) = @_;

	if ( ref($entry) ne 'ARRAY' ) {
		return;
	}
	my $spec = $entry->[0];
	if ( !defined($spec) ) {
		return;
	}
	if ( $spec eq '' ) {
		return;
	}

	my $names;
	my $type;
	if ( $spec =~ /\A([\w|?-]+)(.*)\z/ ) {
		$names = $1;
		$type  = $2;
	} else {
		return;
	}

	my %option = (
		names       => [ grep { /\A\w/ } split( /\|/, $names ) ],
		value       => undef,
		repeat      => 0,
		negate      => 0,
		description => $entry->[1] // '',
	);
	if ( $type =~ /\A=/ ) {
		$option{value} = 'required';
	} elsif ( $type =~ /\A:/ ) {
		$option{value} = 'optional';
	}
	if ( $type =~ /[\@+]\z/ ) {
		$option{repeat} = 1;
	}
	if ( $type eq '!' ) {
		$option{negate} = 1;
	}

	return \%option;
} ## end sub parse_opt_spec

=head2 option_flags

Returns the command line forms of an option from L</parse_opt_spec>,
such as C<-s> and C<--slug>, plus C<--no-stream> for negatable ones.

    my @flags = $self->option_flags($option);
    # ( '--slug', '-s' )

=cut

sub option_flags {
	my ( $self, $option ) = @_;

	my @flags;
	foreach my $name ( @{ $option->{names} } ) {
		if ( length($name) == 1 ) {
			push( @flags, '-' . $name );
		} else {
			push( @flags, '--' . $name );
		}
	}
	push( @flags, '--no-' . $option->{names}[0] ) if $option->{negate};

	return @flags;
} ## end sub option_flags

=head2 bash_script

Returns the bash completion script. Needs bash 4.2 or newer.

    print $self->bash_script;

=cut

sub bash_script {
	my ($self) = @_;

	my $data = $self->completion_data;

	# Options are listed by their flags, with a trailing = on the ones
	# taking a value, so the script knows to skip that value.
	my $flags = sub {
		my @options = @_;
		my @flag_words;
		foreach my $option (@options) {
			my $suffix = '';
			if ( defined( $option->{value} ) ) {
				$suffix = '=';
			}
			foreach my $flag ( $self->option_flags($option) ) {
				push( @flag_words, $flag . $suffix );
			}
		}
		return join( ' ', @flag_words );
	}; ## end $flags = sub

	# Case patterns for a command's option, such as 'job --slug'|'job -s'.
	my $option_patterns = sub {
		my ( $command_name, $option ) = @_;
		my @patterns;
		foreach my $flag ( $self->option_flags($option) ) {
			push( @patterns, "'" . $command_name . ' ' . $flag . "'" );
		}
		return join( '|', @patterns );
	};

	my $option_cases = "\t\t'') echo '" . $flags->( @{ $data->{globals} } ) . "' ;;\n";
	my $action_cases = '';
	my $kind_cases   = '';
	my $values_cases = '';
	my $arg_cases    = '';
	foreach my $command ( @{ $data->{commands} } ) {
		my $name = $command->{name};
		$option_cases
			.= "\t\t'" . $name . "') echo '" . $flags->( @{ $data->{globals} }, @{ $command->{options} } ) . "' ;;\n";
		foreach my $option ( @{ $command->{options} } ) {
			next if !defined( $option->{values} );
			my $patterns = $option_patterns->( $name, $option );
			$values_cases .= "\t\t" . $patterns . ") echo '" . join( ' ', @{ $option->{values} } ) . "' ;;\n";
		}
		foreach my $option ( @{ $command->{options} } ) {
			next if !defined( $option->{kind} );
			my $patterns = $option_patterns->( $name, $option );
			$kind_cases .= "\t\t" . $patterns . ') echo ' . $option->{kind} . " ;;\n";
		}
		foreach my $action ( sort( keys( %{ $command->{arg_kinds} } ) ) ) {
			$arg_cases
				.= "\t\t'"
				. $name . ' '
				. $action
				. "') echo '"
				. _arg_kinds( $command->{arg_kinds}{$action} )
				. "' ;;\n";
		}
		next if !@{ $command->{actions} };
		$action_cases .= "\t\t'" . $name . "') echo '" . join( ' ', @{ $command->{actions} } ) . "' ;;\n";
		foreach my $action ( @{ $command->{actions} } ) {
			$option_cases
				.= "\t\t'"
				. $name . ' '
				. $action
				. "') echo '"
				. $flags->( @{ $data->{globals} }, @{ $command->{action_options}{$action} } )
				. "' ;;\n";
		}
	} ## end foreach my $command ( @{ $data->{commands} } )

	my $commands = join( ' ', map { $_->{name} } @{ $data->{commands} } );

	return <<"EOF";
# bash completion for dangernoodle, made by "dangernoodle completion bash"

_dangernoodle_commands='$commands'

# Prints the options for "", "command", or "command action". Ones
# taking a value end in =.
_dangernoodle_options() {
	case \$1 in
$option_cases	esac
}

# Prints the actions for a command, if it takes any.
_dangernoodle_actions() {
	case \$1 in
$action_cases	esac
}

# Prints the kind of name a option's value is, for "command flag".
_dangernoodle_option_kind() {
	case \$1 in
$kind_cases	esac
}

# Prints the fixed values a option takes, for "command flag".
_dangernoodle_option_values() {
	case \$1 in
$values_cases	esac
}

# Prints the kinds of name the args are, by position, - for none, for
# "command action".
_dangernoodle_arg_kind() {
	case \$1 in
$arg_cases	esac
}

declare -gA _dangernoodle_cache _dangernoodle_cache_time

# Sets names to the names of a kind from the management daemon, kept
# for 60 seconds. Uses socket from _dangernoodle.
_dangernoodle_names() {
	local key="\$socket|\$1"
	if [[ -z \${_dangernoodle_cache_time[\$key]} ]] || (( SECONDS - _dangernoodle_cache_time[\$key] > 60 )); then
		_dangernoodle_cache[\$key]=\$(dangernoodle \${socket:+-S "\$socket"} completion names "\$1" 2>/dev/null)
		_dangernoodle_cache_time[\$key]=\$SECONDS
	fi
	# drop the descriptions after a tab, which bash can not show
	local -a lines
	mapfile -t lines <<< "\${_dangernoodle_cache[\$key]}"
	lines=( "\${lines[@]%%\$'\\t'*}" )
	local IFS=\$'\\n'
	names="\${lines[*]}"
}

# Sets COMPREPLY to the names of a kind starting with the given text.
_dangernoodle_reply() {
	local kind=\$1 text=\$2 names
	# pair-kind is for NAME=value, completing after the =, which bash
	# also splits words at
	if [[ \$kind == pair-* ]]; then
		kind=\${kind#pair-}
		[[ \$text == *=* ]] || return
		text=\${text#*=}
	fi
	case \$kind in
		local-user) COMPREPLY=( \$(compgen -u -- "\$text") ); return ;;
		local-group) COMPREPLY=( \$(compgen -g -- "\$text") ); return ;;
	esac
	_dangernoodle_names "\$kind"
	local IFS=\$'\\n'
	COMPREPLY=( \$(compgen -W "\$names" -- "\$text") )
	# names ending in :, such as slug:group:, have more to type after them
	[[ \${COMPREPLY[0]} == *: ]] && compopt -o nospace
	# bash splits words at :, only replacing what follows the last one
	if [[ \$text == *:* && \$COMP_WORDBREAKS == *:* ]]; then
		local colon_word=\${text%"\${text##*:}"} index=\${#COMPREPLY[@]}
		while (( index-- > 0 )); do
			COMPREPLY[index]=\${COMPREPLY[index]#"\$colon_word"}
		done
	fi
}

_dangernoodle() {
	# Split the line up to the cursor on spaces, as COMP_WORDS is also
	# split at = and :, breaking up --opt=value and full names.
	local line=\${COMP_LINE:0:COMP_POINT}
	local -a words
	read -ra words <<< "\$line"
	[[ -z \$line || \$line == *[[:space:]] ]] && words+=( '' )
	local count=\${#words[@]}
	local cur=\${words[count-1]} prev=''
	(( count > 1 )) && prev=\${words[count-2]}
	local command='' action='' help_target='' socket='' word index known kind option='' value positional=0
	COMPREPLY=()

	# Find the command, action, and socket, skipping options and the
	# values of those taking one. For help, the command it is for goes
	# in help_target and its action is the first positional.
	for (( index = 1; index < count - 1; index++ )); do
		word=\${words[index]}
		if [[ \$word == -* ]]; then
			case \$word in
				--socket=*) socket=\${word#--socket=} ;;
				-S|--socket) socket=\${words[index+1]} ;;
				-S?*) socket=\${word#-S} ;;
			esac
			[[ \$word == *=* ]] && continue
			known=" \$(_dangernoodle_options "\$command") "
			[[ \$known == *" \$word= "* ]] && (( index++ ))
			continue
		fi
		if [[ -z \$command ]]; then
			command=\$word
		elif [[ \$command == help && -z \$help_target ]]; then
			help_target=\$word
		elif [[ -z \$action && -n \$(_dangernoodle_actions "\$command") ]]; then
			action=\$word
		else
			(( positional++ ))
		fi
	done
	socket=\${socket/#\\~/\$HOME}

	# A value for a option, after a space or =.
	if [[ \$cur == -*=* ]]; then
		option=\${cur%%=*}
		value=\${cur#*=}
	elif [[ \$prev == -* && \$prev != *=* ]]; then
		known=" \$(_dangernoodle_options "\$command") "
		if [[ \$known == *" \$prev= "* ]]; then
			option=\$prev
			value=\$cur
		fi
	fi
	if [[ -n \$option ]]; then
		local values
		values=\$(_dangernoodle_option_values "\$command \$option")
		if [[ -n \$values ]]; then
			COMPREPLY=( \$(compgen -W "\$values" -- "\$value") )
			return
		fi
		kind=\$(_dangernoodle_option_kind "\$command \$option")
		if [[ -n \$kind ]]; then
			_dangernoodle_reply "\$kind" "\$value"
			return
		fi
		compopt -o default
		return
	fi

	if [[ \$cur == -* ]]; then
		local key=\$command
		[[ -n \$action ]] && key="\$command \$action"
		local options
		options=\$(_dangernoodle_options "\$key")
		COMPREPLY=( \$(compgen -W "\${options//=/}" -- "\$cur") )
		return
	fi

	if [[ -z \$command || ( \$command == help && -z \$help_target ) ]]; then
		COMPREPLY=( \$(compgen -W "\$_dangernoodle_commands" -- "\$cur") )
		return
	fi

	local actions
	if [[ \$command == help ]]; then
		(( positional == 0 )) && actions=\$(_dangernoodle_actions "\$help_target")
		COMPREPLY=( \$(compgen -W "\$actions" -- "\$cur") )
		return
	fi

	actions=\$(_dangernoodle_actions "\$command")
	if [[ -n \$actions && -z \$action ]]; then
		COMPREPLY=( \$(compgen -W "\$actions" -- "\$cur") )
		return
	fi

	local -a kinds
	kinds=( \$(_dangernoodle_arg_kind "\$command \$action") )
	kind=\${kinds[positional]}
	if [[ -n \$kind && \$kind != - ]]; then
		_dangernoodle_reply "\$kind" "\$cur"
		return
	fi

	compopt -o default
}

complete -F _dangernoodle dangernoodle
EOF
} ## end sub bash_script

=head2 zsh_script

Returns the zsh completion script, usable both from fpath as
C<_dangernoodle> and via eval.

    print $self->zsh_script;

=cut

sub zsh_script {
	my ($self) = @_;

	my $data = $self->completion_data;

	my $spec_cases   = "\t\t('') reply=(\n" . $self->_zsh_specs( @{ $data->{globals} } ) . "\t\t) ;;\n";
	my $action_cases = '';
	my $values_cases = '';
	my $arg_cases    = '';
	foreach my $command ( @{ $data->{commands} } ) {
		my $name = $command->{name};
		foreach my $option ( @{ $command->{options} } ) {
			next if !defined( $option->{values} );
			my $quoted_values = join( ' ', map { _zsh_quote($_) } @{ $option->{values} } );
			$values_cases .= "\t\t('" . $option->{values_key} . "') values=( " . $quoted_values . " ) ;;\n";
		}
		$spec_cases
			.= "\t\t('"
			. $name
			. "') reply=(\n"
			. $self->_zsh_specs( @{ $data->{globals} }, @{ $command->{options} } )
			. "\t\t) ;;\n";
		foreach my $action ( sort( keys( %{ $command->{arg_kinds} } ) ) ) {
			$arg_cases
				.= "\t\t('"
				. $name . ' '
				. $action
				. "') reply=( "
				. _arg_kinds( $command->{arg_kinds}{$action} )
				. " ) ;;\n";
		}
		next if !@{ $command->{actions} };
		$action_cases .= "\t\t('" . $name . "') reply=( " . join( ' ', @{ $command->{actions} } ) . " ) ;;\n";
		foreach my $action ( @{ $command->{actions} } ) {
			$spec_cases
				.= "\t\t('"
				. $name . ' '
				. $action
				. "') reply=(\n"
				. $self->_zsh_specs( @{ $data->{globals} }, @{ $command->{action_options}{$action} } )
				. "\t\t) ;;\n";
		}
	} ## end foreach my $command ( @{ $data->{commands} } )

	my $commands = join( '',
		map { "\t\t" . _zsh_quote( $_->{name} . ':' . _zsh_escape( $_->{abstract} ) ) . "\n" }
			@{ $data->{commands} } );

	return <<"EOF";
#compdef dangernoodle
# zsh completion for dangernoodle, made by "dangernoodle completion zsh"

(( \${+_dangernoodle_cache} )) || typeset -gA _dangernoodle_cache _dangernoodle_cache_time
zmodload -F zsh/datetime p:EPOCHSECONDS

# Sets reply to the _arguments specs for "", "command", or "command action".
_dangernoodle_specs() {
	case \$1 in
$spec_cases	esac
}

# Sets reply to the actions for a command, if it takes any.
_dangernoodle_actions() {
	reply=()
	case \$1 in
$action_cases	esac
}

# Sets reply to the kinds of name the args are, by position, - for none,
# for "command action".
_dangernoodle_arg_kind() {
	reply=()
	case \$1 in
$arg_cases	esac
}

# Completes the names of a kind from the management daemon, kept for 60
# seconds by EPOCHSECONDS, as _main_complete resets SECONDS to 0 for
# every completion. The kind is the last arg, after the compadd options
# _arguments passes. pair-kind is for NAME=value, completing after the =.
# Local users and groups come from the system. Uses _dangernoodle_socket
# from _dangernoodle.
_dangernoodle_names() {
	local kind=\$argv[-1] ret=1
	local -a compadd_args names socket_args
	compadd_args=( "\${(@)argv[1,-2]}" )
	if [[ \$kind == pair-* ]]; then
		kind=\${kind#pair-}
		compset -P '*=' || return 1
	fi
	case \$kind in
		(local-user) _users \$compadd_args; return ;;
		(local-group) _groups \$compadd_args; return ;;
	esac

	local key="\$_dangernoodle_socket|\$kind"
	[[ -n \$_dangernoodle_socket ]] && socket_args=( -S \$_dangernoodle_socket )
	if (( ! \${+_dangernoodle_cache_time[\$key]} || EPOCHSECONDS - _dangernoodle_cache_time[\$key] > 60 )); then
		_dangernoodle_cache[\$key]=\$(dangernoodle \$socket_args completion names \$kind 2>/dev/null)
		_dangernoodle_cache_time[\$key]=\$EPOCHSECONDS
	fi
	names=( \${(f)_dangernoodle_cache[\$key]} )

	# IDs come with a description after a tab
	if [[ \$_dangernoodle_cache[\$key] == *\$'\\t'* ]]; then
		local -a described
		local name
		for name in \$names; do
			if [[ \$name == *\$'\\t'* ]]; then
				described+=( "\${\${name%%\$'\\t'*}//:/\\\\:}:\${name#*\$'\\t'}" )
			else
				described+=( "\${name//:/\\\\:}" )
			fi
		done
		_describe -t \$kind "\${kind//-/ }" described && ret=0
		return ret
	fi

	# names ending in :, such as slug:group:, have more to type after them
	local -a partial whole
	partial=( \${(M)names:#*:} )
	whole=( \${names:#*:} )
	compadd \$compadd_args -S '' -a partial && ret=0
	compadd \$compadd_args -a whole && ret=0
	return ret
}

# Completes the fixed values a option takes. The last two args are the
# command and long option name, after the compadd options. Leaves reply
# alone, as _arguments is still using it.
_dangernoodle_values() {
	local -a values
	case "\$argv[-2] \$argv[-1]" in
$values_cases	esac
	compadd "\${(@)argv[1,-3]}" -a values
}

_dangernoodle() {
	local curcontext=\$curcontext state state_descr line ret=1
	local -a reply commands actions specs
	local -A opt_args
	local _dangernoodle_socket='' index

	for (( index = 2; index < CURRENT; index++ )); do
		case \$words[index] in
			(-S|--socket) _dangernoodle_socket=\${(Q)words[index+1]} ;;
			(--socket=*) _dangernoodle_socket=\${(Q)words[index]#--socket=} ;;
			(-S?*) _dangernoodle_socket=\${(Q)words[index]#-S} ;;
		esac
	done
	_dangernoodle_socket=\${_dangernoodle_socket/#\\~/\$HOME}

	commands=(
$commands	)

	_dangernoodle_specs ''
	_arguments -C -s \$reply '1:command:->command' '*::arg:->args' && ret=0
	case \$state in
		(command)
			_describe -t commands 'dangernoodle command' commands && ret=0
			return ret
			;;
	esac

	local command=\$words[1]
	curcontext=\${curcontext%:*:*}:dangernoodle-\$command:
	if [[ \$command == help ]]; then
		if (( CURRENT == 2 )); then
			_describe -t commands 'dangernoodle command' commands && ret=0
		elif (( CURRENT == 3 )); then
			_dangernoodle_actions \$words[2]
			actions=( \$reply )
			_describe -t actions 'action' actions && ret=0
		fi
		return ret
	fi

	_dangernoodle_actions \$command
	if (( ! \$#reply )); then
		_dangernoodle_specs \$command
		_arguments -s \$reply '*:arg:_default' && ret=0
		return ret
	fi

	actions=( \$reply )
	_dangernoodle_specs \$command
	_arguments -C -s \$reply '1:action:->action' '*::arg:->args' && ret=0
	case \$state in
		(action)
			_describe -t actions 'action' actions && ret=0
			return ret
			;;
	esac

	_dangernoodle_specs "\$command \$words[1]"
	specs=( \$reply )
	_dangernoodle_arg_kind "\$command \$words[1]"
	for (( index = 1; index <= \$#reply; index++ )); do
		[[ \$reply[index] == - ]] && continue
		specs+=( "\$index:\${\${reply[index]#pair-}//-/ }:_dangernoodle_names \$reply[index]" )
	done
	_arguments -s \$specs '*:arg:_default' && ret=0
	return ret
}

if [[ \$zsh_eval_context[-1] == loadautofunc ]]; then
	_dangernoodle "\$@"
else
	compdef _dangernoodle dangernoodle
fi
EOF
} ## end sub zsh_script

# _zsh_specs
#
# Turns options into zsh _arguments specs, one line per flag, each
# indented and single quoted for a reply=( ... ) array in the script.
# Flags of a option that may only be given once exclude each other.
# Values of options with fixed values are completed via
# _dangernoodle_values, those with a kind via _dangernoodle_names, and
# others as files.
#
# Args...
#   - options :: List of option hash refs, from parse_opt_spec, with kind,
#     values, and values_key set as in completion_data.
#
# Returns a string of the quoted specs, each line ending in a newline.
#
# Example...
#   my $specs = $self->_zsh_specs( $self->parse_opt_spec( [ 'type|t=s', 'job type' ] ) );
#   # \t\t\t'(-t --type)--type=[job type]:value:_default'
#   # \t\t\t'(-t --type)-t+[job type]:value:_default'
sub _zsh_specs {
	my ( $self, @options ) = @_;

	my $specs = '';
	foreach my $option (@options) {
		my @flags  = $self->option_flags($option);
		my $prefix = '(' . join( ' ', @flags ) . ')';
		if ( $option->{repeat} ) {
			$prefix = '*';
		}
		my $description = '[' . _zsh_escape( $option->{description} ) . ']';
		my $value;
		if ( defined( $option->{values} ) ) {
			my $message = $option->{names}[0];
			$message =~ s{-}{ }g;
			$value = ':' . $message . ':_dangernoodle_values ' . $option->{values_key};
		} elsif ( defined( $option->{kind} ) ) {
			my $message = $option->{kind};
			$message =~ s{\Apair-}{};
			$message =~ s{-}{ }g;
			$value = ':' . $message . ':_dangernoodle_names ' . $option->{kind};
		} else {
			$value = ':value:_default';
		}
		foreach my $flag (@flags) {
			my $spec    = $prefix . $flag;
			my $negated = $option->{negate} && $flag eq '--no-' . $option->{names}[0];
			if ( !defined( $option->{value} ) || $negated ) {
				$spec .= $description;
			} elsif ( $option->{value} eq 'optional' ) {
				$spec .= '=-' . $description . ':' . $value;
			} else {
				if ( $flag =~ /\A--/ ) {
					$spec .= '=' . $description . $value;
				} else {
					$spec .= '+' . $description . $value;
				}
			}
			$specs .= "\t\t\t" . _zsh_quote($spec) . "\n";
		} ## end foreach my $flag (@flags)
	} ## end foreach my $option (@options)

	return $specs;
} ## end sub _zsh_specs

# _arg_kinds
#
# Joins the kinds of a action's args for the scripts, with - for args
# without one, as the scripts pick them out by position.
#
# Args...
#   - kinds :: Array ref of kinds, undef for args without one.
#
# Returns the kinds joined by spaces.
#
# Example...
#   _arg_kinds( [ 'full-name', undef, 'slug-group' ] );
#   # 'full-name - slug-group'
sub _arg_kinds {
	my ($kinds) = @_;

	return join( ' ', map { $_ // '-' } @{$kinds} );
}

# _zsh_escape
#
# Escapes the characters zsh treats as special in a _arguments
# description or a _describe item, the backslash, brackets, and colon.
#
# Args...
#   - text :: The description.
#
# Returns the escaped text.
#
# Example...
#   _zsh_escape('as NAME=pattern [x]: y');
#   # 'as NAME=pattern \[x\]\: y'
sub _zsh_escape {
	my ($text) = @_;

	$text =~ s/([\\\[\]:])/\\$1/g;

	return $text;
}

# _zsh_quote
#
# Single quotes a string for the shell, ending the quote around any
# single quotes in it.
#
# Args...
#   - text :: The string to quote.
#
# Returns the quoted string.
#
# Example...
#   _zsh_quote("it's");
#   # 'it'\''s'
sub _zsh_quote {
	my ($text) = @_;

	$text =~ s/'/'\\''/g;

	return "'" . $text . "'";
}

1;
