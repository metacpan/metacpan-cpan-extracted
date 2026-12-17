package Monitoring::Sneck::DangerNoodle::App::Command::secret;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English      qw(-no_match_vars);
use File::Slurp  qw(read_file);
use MIME::Base64 qw(encode_base64);
use POSIX        ();
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::secret - manage secrets jobs use

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle secret list
    dangernoodle secret show <name>
    dangernoodle secret create <name> [--value-file <file>] [-d <description>] [-s <slug>] [-g <group>] [-i <instance>]
    dangernoodle secret edit <name> [-n <new name>] [--value-file <file>|--value] [any create option]
    dangernoodle secret delete <name>
    dangernoodle secret history <name>
    dangernoodle secret where <name>

=head1 DESCRIPTION

A secret is a named value, such as a password or a key, that jobs use by
name, so the value is never stored with the job or shown by the CLI.

    dangernoodle job create -t shell -r 'mysqldump --all-databases > /backup/all.sql' -g db \
        --secret-env MYSQL_PWD=db_password

The value is read from --value-file, or else from standard input, with
a prompt that does not echo when standard input is a terminal. It is
never taken on the command line, where other users could see it. On
edit, --value asks for a new value the same way, and --value-file
replaces it from a file. A trailing newline is removed from a value
typed or piped in, but kept from a file.

-s, -g, and -i limit which instances it may be used on by slug, group,
and instance patterns, the same as job targets. Jobs targeting anything
outside that are refused. Each may be given more than once or comma
separated, and on edit replaces the list, with C<-s ''> clearing it.

Values are encrypted with the key in C<secret_key_file>. Jobs need the
secret.use permission too. See L<Monitoring::Sneck::DangerNoodle::Secrets>.

where lists what uses a secret, so rotating it says what it touches:
the CMDB systems naming it in C<users> as C<password_hash_secret> or in
C<bmc> as C<password_secret>, how many hosts that is, and the crons,
templates, and pending jobs naming it in C<secret_env> or
C<secret_files>. A system is stale when its host has had no
C<user_config>, C<bmc_config>, or ensure task end ok, not a dry run,
since the value last changed, so it still has the old one. Systems your
ACL does not let you list are counted, not named.

    dangernoodle secret where root_pw

=cut

sub abstract { return 'manage secrets jobs use' }

sub usage_desc { return '%c secret <list|show|create|edit|delete|history|where> [name] %o' }

sub opt_spec {
	return (
		[ 'value-file=s',    'read the value from this file' ],
		[ 'value',           'read a new value from standard input, for edit' ],
		[ 'description|d=s', 'description' ],
		[ 'new-name|n=s',    'new name, for edit' ],
		[ 'slug|s=s@',       'slug patterns it may be used on' ],
		[ 'group|g=s@',      'group patterns it may be used on' ],
		[ 'instance|i=s@',   'instance patterns it may be used on' ],
	);
} ## end sub opt_spec

sub actions {
	return {
		list    => 'action_list',
		show    => 'action_show',
		create  => 'action_create',
		edit    => 'action_edit',
		delete  => 'action_delete',
		history => 'action_history',
		where   => 'action_where',
	};
} ## end sub actions

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my %option_actions = ( value => ['edit'], 'new-name' => ['edit'] );
	foreach my $option (qw(value-file description slug group instance)) {
		$option_actions{$option} = [ 'create', 'edit' ];
	}

	return \%option_actions;
}

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show    => 'secret',
		edit    => 'secret',
		delete  => 'secret',
		history => 'secret',
		where   => 'secret',
	};
}

# The order fields are shown in.
my @ORDER = qw(id name description slugs groups instances has_value value_mtime created_by ctime mtime);

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'secret.list', {} );
	$self->print_table(
		columns => [ 'name', 'description', 'slugs', 'groups', 'instances', 'has_value', 'value_mtime' ],
		rows    => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_where {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( 'secret.where', { name => $self->need_arg( $name, 'secret name' ) } );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	print $result->{row}{name} . ': '
		. $result->{hosts}
		. ' host(s), '
		. $result->{stale}
		. ' stale, value changed '
		. ( $result->{row}{value_mtime} // 'never' ) . "\n";
	print $result->{hidden_systems} . " more system(s) not shown by your ACL\n" if $result->{hidden_systems};
	if ( defined( $result->{systems}[0] ) ) {
		print "\n";
		$self->print_table(
			columns => [qw(system full_name via applied stale)],
			rows    => [
				map {
					{ %{$_}, via => join( ',', @{ $_->{via} } ) }
				} @{ $result->{systems} }
			],
		);
	} ## end if ( defined( $result->{systems}[0] ) )
	foreach my $kind (qw(crons templates)) {
		print "\n" . $kind . ': ' . join( ', ', @{ $result->{$kind} } ) . "\n" if defined( $result->{$kind}[0] );
	}
	if ( defined( $result->{jobs}[0] ) ) {
		print "\n";
		$self->print_table( columns => [qw(id name state)], rows => $result->{jobs} );
	}

	return;
} ## end sub action_where

sub action_show {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( 'secret.show', { name => $self->need_arg( $name, 'secret name' ) } );
	$self->print_row( row => $result->{row}, order => \@ORDER );

	return;
}

sub action_create {
	my ( $self, $opt, $name ) = @_;

	my %args = ( %{ $self->_args($opt) }, name => $self->need_arg( $name, 'secret name' ) );
	$args{value_base64} = encode_base64( $self->_read_value($opt), '' );

	my $result = $self->call( 'secret.create', \%args );
	$self->print_row( row => $result->{row}, order => \@ORDER );

	return;
} ## end sub action_create

sub action_edit {
	my ( $self, $opt, $name ) = @_;

	my %args = ( %{ $self->_args($opt) }, name => $self->need_arg( $name, 'secret name' ) );
	$args{new_name} = $opt->{new_name} if defined( $opt->{new_name} );
	if ( $opt->{value} || defined( $opt->{value_file} ) ) {
		$args{value_base64} = encode_base64( $self->_read_value($opt), '' );
	}

	my $has_changes = 0;
	foreach my $change_key (qw(description slugs groups instances new_name value_base64)) {
		if ( exists( $args{$change_key} ) ) {
			$has_changes = 1;
		}
	}
	if ( !$has_changes ) {
		die( 'nothing to change' . "\n" );
	}

	my $result = $self->call( 'secret.edit', \%args );
	$self->print_row( row => $result->{row}, order => \@ORDER );
	if ( defined( $result->{signed_crons}[0] ) ) {
		my $cron_names = join( ', ', @{ $result->{signed_crons} } );
		print STDERR 'these signed crons use it and need signing again: ' . $cron_names . "\n";
	}

	return;
} ## end sub action_edit

sub action_delete {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( 'secret.delete', { name => $self->need_arg( $name, 'secret name' ) } );
	$self->print_json_or( $result, 'deleted secret ' . $result->{deleted} . "\n" );

	return;
}

sub action_history {
	my ( $self, $opt, $name ) = @_;

	$self->need_arg( $name, 'secret name or ID' );
	my %args = ( name => $name );
	if ( $name =~ /\A[0-9]+\z/ ) {
		%args = ( id => $name );
	}
	$self->print_history( $self->call( 'secret.history', \%args ) );

	return;
} ## end sub action_history

# _args
#
# Picks the secret columns out of the options.
#
# Args...
#   - opt :: The options.
#
# Returns a hash ref with description, slugs, groups, and instances, for
# the ones given, the patterns split via split_list.
#
# Example...
#   $self->_args($opt);
#   # { description => 'backup user', groups => ['db'] }
sub _args {
	my ( $self, $opt ) = @_;

	my %args;
	$args{description} = $opt->{description} if defined( $opt->{description} );
	foreach my $pair ( [ 'slug', 'slugs' ], [ 'group', 'groups' ], [ 'instance', 'instances' ] ) {
		my ( $option_name, $arg_name ) = @{$pair};
		$args{$arg_name} = $self->split_list( $opt->{$option_name} ) if defined( $opt->{$option_name} );
	}

	return \%args;
} ## end sub _args

# _read_value
#
# Reads a secret value from --value-file, or else standard input,
# prompting without echo when it is a terminal.
#
# Args...
#   - opt :: The options, with value_file if given.
#
# Returns the value as bytes. A trailing newline is removed unless it came
# from a file. Dies if it can not be read or is empty.
#
# Example...
#   my $value = $self->_read_value($opt);
sub _read_value {
	my ( $self, $opt ) = @_;

	if ( defined( $opt->{value_file} ) ) {
		my $value = read_file( $opt->{value_file}, binmode => ':raw', err_mode => 'quiet' );
		if ( !defined($value) ) {
			die( 'failed to read "' . $opt->{value_file} . '"' . "\n" );
		}
		return $value;
	}

	my $value;
	if ( POSIX::isatty( fileno(STDIN) ) ) {
		print STDERR 'value: ';
		system( 'stty', '-echo' );
		$value = <STDIN>;
		system( 'stty', 'echo' );
		print STDERR "\n";
	} else {
		binmode(STDIN);
		local $INPUT_RECORD_SEPARATOR;
		$value = <STDIN>;
	}
	$value //= '';
	$value =~ s/\r?\n\z//;
	if ( $value eq '' ) {
		die( 'no value given' . "\n" );
	}

	return $value;
} ## end sub _read_value

1;
