package App::Shotgun;

our $VERSION = '0.100';

use strict;
use warnings;

# ABSTRACT: mass upload of files via FTP and SFTP

use Moose;
use MooseX::Types::Path::Class;
use Cwd qw( abs_path getcwd );
use Path::Class::Dir;
use Path::Class::File;
use Log::Dispatch;
use Scalar::Util qw( blessed );
use Net::Netrc;

with qw( MooseX::Getopt );

# the transports that may be named in a target, checked before anything is loaded
my @TARGET_TYPES = qw( FTP SFTP );

# how often one directory link is followed before the tree is taken to be cross linked
my $MAX_LINK_FOLLOWS = 1000;

# targets carry passwords: a failed type check says what is wanted, not what was given
{
	use Moose::Util::TypeConstraints;

	subtype 'App::Shotgun::Targets', as 'ArrayRef[HashRef[Str|ArrayRef[Str]]]',
		message { 'targets is an ArrayRef of HashRefs of strings or ArrayRefs of strings (value not shown)' };
	subtype 'App::Shotgun::TargetStrings', as 'ArrayRef[Str]',
		message { 'target is an ArrayRef of strings (value not shown)' };

	no Moose::Util::TypeConstraints;
}

has logger => (
	traits  => ['NoGetopt'],
	is      => 'ro',
	isa     => 'Log::Dispatch',
	default => sub {
		Log::Dispatch->new(
			outputs => [
				[ 'Screen', min_level => 'debug', newline => 1 ],
			],
		);
	},
	handles => {
		debug => 'debug',
		info  => 'info',
		warn  => 'warn',
	},
);



has transferlog => (
	isa => 'Str',
	is => 'ro',
	predicate => 'has_transferlog',
);


has parallel => (
	isa => 'Bool',
	is => 'ro',
	default => 0,
);


has filerecursive => (
	isa => 'Bool',
	is => 'ro',
	default => 0,
);

has source => (
	isa => 'Str',
	is => 'ro',
	default => sub { getcwd },
);


has filelist => (
	isa => 'Str',
	is => 'ro',
	predicate => 'has_filelist',
);


has file => (
	traits  => ['Array'],
	is      => 'ro',
	isa     => 'ArrayRef[Str]',
	predicate => 'has_file',
);


has files => (
	traits  => ['Array','NoGetopt'],
	is      => 'ro',
	isa     => 'ArrayRef[Str]',
	lazy    => 1, # must be lazy: the default reads $self->source, which is not
	              # yet initialized when a non-lazy default is evaluated
	default => sub {
		my $self = shift;

		return \@{ $self->_recursive_filelist } if $self->filerecursive;

		my @files;
		my $ok;
		if ( $self->has_filelist ) {
			$ok = 1;
			open( my $fh, '<', $self->filelist ) or die "Unable to open " . $self->filelist . ": $!";
			while ( my $file = <$fh> ) {
				$file =~ s/\r?\n?\z//;
				next unless $file =~ /\S/;
				push @files, $file;
			}
			close( $fh ) or die "Unable to close " . $self->filelist . ": $!";
		}
		if ( $self->has_file ) {
			$ok = 1;
			@files = @{$self->file};
		}
		$ok ? \@files : die "no files given";
	},
	handles => {
		next_file => 'shift',
		num_files => 'count',
	},
);


sub _recursive_filelist {
	my $self = shift;

	my $root = abs_path( $self->source );
	die "Unable to resolve the source directory '" . $self->source . "'\n" if ! defined $root;

	# We walk the source directory and produce paths relative to the source,
	# matching the relative file list from filelist/file.
	my @files;
	$self->_walkdir(
		dir     => $root,
		rel     => undef,
		files   => \@files,
		root    => $root,
		walking => { $root => 1 },
		followed => {},
		entries => {},
		looped  => {},
	);
	return \@files;
}

# the entries of a real directory: their name, whether they are a link and, for
# directories, where they really are
sub _read_dir {
	my ( $self, $dir, $rel, $root ) = @_;

	( my $inside = $root ) =~ s{/?\z}{/};
	( my $here = $dir ) =~ s{/?\z}{/};

	my @entries;
	for my $path ( sort { $a->basename cmp $b->basename } Path::Class::Dir->new( $dir )->children ) {
		my $name    = $path->basename;
		my $is_link = -l "$path";
		my $real;

		if ( $is_link ) {
			$real = -e "$path" ? abs_path( "$path" ) : undef;
			my $shown = $self->_visible( defined $rel ? "$rel/$name" : $name );
			die "Refusing the symlink '$shown': it cannot be resolved\n" if ! defined $real;
			die "Refusing the symlink '$shown': it leads out of the source directory\n"
				if $real ne $root && index( $real, $inside ) != 0;
		}

		if ( ! $path->is_dir ) {
			$real = undef;
		} elsif ( ! $is_link ) {
			$real = $here . $name;
		}

		push @entries, [ $name, $is_link, $real ];
	}

	return \@entries;
}

sub _walkdir {
	my ( $self, %args ) = @_;

	( my $inside = $args{'root'} ) =~ s{/?\z}{/};
	( my $here = $args{'dir'} ) =~ s{/?\z}{/};

	# read once, however many ways lead here
	my $entries = $args{'entries'}{ $args{'dir'} } ||= $self->_read_dir( @args{qw( dir rel root )} );

	for my $entry ( @$entries ) {
		my ( $name, $is_link, $real ) = @$entry;
		my $rel = defined $args{'rel'} ? $args{'rel'} . "/" . $name : $name;

		if ( ! defined $real ) {
			push @{ $args{'files'} }, $rel;
			next;
		}

		# the real directories from the source down to here: one of them again is a loop
		if ( $args{'walking'}{ $real } ) {
			$self->logger->debug( "Leaving out '" . $self->_visible( $rel ) . "': it links back into a directory being walked" )
				if ! $args{'looped'}{ $here . $name }++;
			next;
		}

		# cross linked directories multiply the ways to them: end with an error,
		# never with a shortened list
		if ( $is_link && ++$args{'followed'}{ $here . $name } > $MAX_LINK_FOLLOWS ) {
			die "Refusing the symlink '" . $self->_visible( $rel ) . "': the directory link '"
				. $self->_visible( substr( $here . $name, length $inside ) )
				. "' would be followed more than $MAX_LINK_FOLLOWS times\n";
		}

		local $args{'walking'}{ $real } = 1;
		$self->_walkdir( %args, dir => $real, rel => $rel );
	}

	return;
}

# control characters, line ends first of all, would end a command sent to a
# server and start the next one
sub _has_control_character {
	my ( $self, $string ) = @_;
	return $string =~ /[\x00-\x1f\x7f]/;
}

sub _visible {
	my ( $self, $string ) = @_;
	$string =~ s/([\x00-\x1f\x7f])/sprintf( '\\x%02X', ord $1 )/ge;
	return $string;
}

# A mistyped separator in a target string leaves the password inside the value of
# another key, so none of these messages show what was given
sub _check_targets {
	my $self = shift;

	my $number = 0;
	for my $target ( @{ $self->targets } ) {
		$number++;

		# the type has a check of its own, which shows its leading word only
		for my $key ( sort grep { $_ ne 'type' } keys %$target ) {
			die "Refusing a key of target $number: it is not a single word\n" if $key !~ /\A\w*\z/;

			my $value = $target->{$key};
			for my $string ( map { "$_" } grep { defined } ref $value eq 'ARRAY' ? @$value : $value ) {
				die "Refusing the $key of target $number: it contains a control character\n"
					if ( $key eq 'username' || $key eq 'password' ) && $self->_has_control_character( $string );
				next if $key eq 'password';
				die "Refusing the $key of target $number: it contains 'password='\n" if $string =~ /password=/i;
			}
		}

		die "Refusing the hostname of target $number: it contains a space, '=', ';' or a control character\n"
			if defined $target->{'hostname'} && $target->{'hostname'} =~ /[\s=;\x00-\x1f\x7f]/;

		next if ! defined $target->{'path'};
		my $path = "$target->{'path'}";
		die "Refusing the target path '" . $self->_visible( $path ) . "': it contains a control character\n"
			if $self->_has_control_character( $path );
	}

	return;
}

# every name has to stay below the source directory, and below the path of a target
sub _check_file_names {
	my $self = shift;

	for my $name ( @{ $self->files } ) {
		die "Refusing the file name '" . $self->_visible( $name ) . "': it contains a control character\n"
			if $self->_has_control_character( $name );
		if ( length $name ) {
			my $file = Path::Class::File->new( $name );
			# A server may take a backslash for a separator and drop spaces and
			# dots at the end of a segment, so '.. ' and '...' count as '..'
			next if ! $file->is_absolute && $name !~ m{\A[/\\]}
				&& ! grep { ! /[^ .]/ && tr/.// >= 2 } split( m{[/\\]}, $name );
		}
		die "Refusing the file name '$name': names are relative to the source directory and without '..'\n";
	}

	return;
}

has targets => (
	traits => ['NoGetopt'],
	is      => 'ro',
	isa     => 'App::Shotgun::Targets',
	default => sub {
		my $self = shift;
		if ( $self->has_target ) {
			my @targets;
			for (@{$self->target}) {
				my ($type, @other) = split(/:/,$_);
				my %params;
				for (@other) {
					my ($var, @values) = split(/\=/,$_);
					my $value = @values ? join('=',@values) : 1;
					$params{$var} = $value;
				}
				push @targets, {
					type => $type,
					%params,
				};
			}
			return \@targets;
		} else {
			die "no targets given";
		}
	},
);


has target => (
	traits  => ['Array'],
	is      => 'ro',
	isa     => 'App::Shotgun::TargetStrings',
	predicate => 'has_target',
);


has connections => (
	traits => ['Array','NoGetopt'],
	isa => 'ArrayRef',
	is => 'ro',
	default => sub { [] },
	init_arg => undef,
	handles => {
		new_connection => 'push',
	},
);


has current_connection => (
	traits => ['NoGetopt'],
	isa => 'Int',
	is => 'rw',
	default => 0,
	init_arg => undef,
);


has current_file => (
	traits => ['NoGetopt'],
	isa => 'Path::Class::File',
	is => 'rw',
	coerce => 1,
	init_arg => undef,
);


has success => (
	traits => ['NoGetopt'],
	isa => 'Bool',
	is => 'rw',
	default => 0,
	init_arg => undef,
);


has error => (
	isa => 'Str',
	is => 'rw',
	init_arg => undef,
);



sub shot {
	my $self = shift;

	$self->_init;

	# fire up the POE kernel
	POE::Kernel->run;

	# All done!
	return;
}


sub shot_poe {
	my $self = shift;

	$self->_init;

	return;
}

sub _init {
	my $self = shift;

	$self->logger->debug( "Starting SHOTGUN" );

	die "no files given" if ! $self->num_files;

	$self->_check_file_names;

	die "No targets defined" if ! scalar @{ $self->targets };

	$self->_check_targets;

	# construct all of our connection targets
	foreach my $t ( @{ $self->targets } ) {
		if ( ! exists $t->{'type'} ) {
			die "type missing from target info";
		}

		# convert the path to an absolute path
		if ( exists $t->{'path'} ) {
			$t->{'path'} = Path::Class::Dir->new( $t->{'path'} )->absolute( '/' );
		}

		# pull user/pass from a .netrc file if a username was not given explicitly
		if ( ! exists $t->{'username'} ) {
			my $netrc = $self->_netrc_credentials( $t->{'hostname'} );
			$t->{'username'} = $netrc->{'username'} if ! exists $t->{'username'} && defined $netrc->{'username'};
			$t->{'password'} = $netrc->{'password'} if ! exists $t->{'password'} && defined $netrc->{'password'};
		}

		my $type = delete $t->{'type'};
		if ( ! grep { $_ eq $type } @TARGET_TYPES ) {
			# with a mistyped separator the type holds the whole target, password
			# and all: only its leading word is shown
			my ( $shown ) = $type =~ /\A(\w*)/;
			$shown .= '...' if $shown ne $type;
			die "Unknown target type: $shown (known: " . join( ', ', @TARGET_TYPES ) . ")";
		}
		my $class = "App::Shotgun::Target::$type";
		( my $file = "$class.pm" ) =~ s{::}{/}g;
		require $file;
		my $connection = eval { $class->new( %$t, shotgun => $self ) };
		die $self->_target_error( $type, $t->{'password'}, $@ ) if ! $connection;
		$self->new_connection( $connection );
	}
}

# the errors of a constructor list its arguments, the password among them: only
# the message is passed on
sub _target_error {
	my ( $self, $type, $password, $error ) = @_;

	my $message = blessed( $error ) && $error->can('message') ? $error->message : ( split( /\n/, $error ) )[0];
	for my $secret ( ref $password eq 'ARRAY' ? @$password : $password ) {
		$message =~ s/\Q$secret\E/***/g if defined $secret && length $secret;
	}

	return "Unable to set up the $type target: $message\n";
}

sub _netrc_credentials {
	my( $self, $hostname ) = @_;

	return {} if ! defined $hostname;

	my $mach = Net::Netrc->lookup( $hostname );
	if ( ! $mach ) {
		# try the default entry
		$mach = Net::Netrc->lookup( 'default' );
	}
	return {} if ! $mach;

	my %ret;
	$ret{'username'} = $mach->login    if defined $mach->login;
	$ret{'password'} = $mach->password if defined $mach->password;
	return \%ret;
}

sub _log_transfer {
	my( $self, $target ) = @_;

	return if ! $self->has_transferlog;

	open( my $fh, '>>', $self->transferlog ) or do {
		$self->logger->warn( "Unable to open transferlog '" . $self->transferlog . "': $!" );
		return;
	};
	print {$fh} scalar( localtime ) . " " . $target->name . " " . $self->current_file . "\n";
	close( $fh ) or $self->logger->warn( "Unable to close transferlog '" . $self->transferlog . "': $!" );

	return;
}

sub _error {
	my( $self, $error ) = @_;

	# ignore stacked errors
	return if defined $self->error;

	$self->logger->debug( "ERROR: $error" );
	$self->error( $error . "\n" );

	# Tell all of our targets to shutdown
	foreach my $t ( @{ $self->connections } ) {
		$t->yield( 'shutdown' );
	}

	return;
}

sub _ready {
	my( $self, $target ) = @_;

	# target is ready, set it's state
	# convenience, really - so I don't have to type this in all the targets :)
	$self->logger->debug( "Target [" . $target->name . "] is ready" );
	$target->state( 'ready' );

	# $target is now ready for transfer, are all of our targets ready?
	foreach my $t( @{ $self->connections } ) {
		if ( $t->state ne 'ready' ) {
			return;
		}
	}

	# got here, all of our targets are ready!
	# start the process by transferring the first file!
	$self->current_file( $self->next_file );

	if ( $self->parallel ) {
		# fire up a transfer on ALL targets at the same time
		foreach my $c ( @{ $self->connections } ) {
			$c->yield( 'transfer' );
		}
	} else {
		$self->connections->[ $self->current_connection ]->yield( 'transfer' );
	}

	return;
}

sub _xferdone {
	my( $self, $target ) = @_;

	# target finished transferring
	# convenience, really - so I don't have to type this in all the targets :)
	$self->logger->debug( "Target [" . $target->name . "] finished transferring '" . $self->current_file . "'" );
	$target->state( 'ready' );

	# log this transfer to the transferlog file if configured
	$self->_log_transfer( $target );

	if ( $self->parallel ) {
		# are all of our targets done with the current file?
		foreach my $t( @{ $self->connections } ) {
			if ( $t->state ne 'ready' ) {
				return;
			}
		}

		# got here, all targets are done with the current file
		if ( $self->num_files ) {
			# fire up the next file on all targets at the same time
			$self->current_file( $self->next_file );
			foreach my $c ( @{ $self->connections } ) {
				$c->yield( 'transfer' );
			}
		} else {
			# SHOTGUN DONE
			$self->success( 1 );

			# Tell all of our targets to shutdown
			foreach my $t ( @{ $self->connections } ) {
				$t->yield( 'shutdown' );
			}
		}

		return;
	}

	# Okay, move on to the next connection
	$self->current_connection( $self->current_connection + 1 );
	if ( ! defined $self->connections->[ $self->current_connection ] ) {
		# finished sending this file to all connections!
		# do we have more files to send?
		if ( $self->num_files ) {
			# process the next file
			$self->current_connection( 0 );
			$self->current_file( $self->next_file );
			$self->connections->[ $self->current_connection ]->yield( 'transfer' );
		} else {
			# SHOTGUN DONE
			$self->success( 1 );

			# Tell all of our targets to shutdown
			foreach my $t ( @{ $self->connections } ) {
				$t->yield( 'shutdown' );
			}
		}
	} else {
		# Tell the next connection to process the file
		$self->connections->[ $self->current_connection ]->yield( 'transfer' );
	}

	return;
}

no Moose;
__PACKAGE__->meta->make_immutable;
1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::Shotgun - mass upload of files via FTP and SFTP

=head1 VERSION

version 0.100

=head1 SYNOPSIS

	use App::Shotgun;

	# the targets as strings, like on the command line
	my $shotgun = App::Shotgun->new(
		source => '/path/to/site',
		file   => [
			# relative to source
			'robots.txt',
			'dir/dir/dir/file.txt',
			'index.html',
		],
		target => [
			'FTP:hostname=ftp.example.com:username=user:password=secret:path=htdocs',
			'SFTP:hostname=sftp.example.com:username=user:path=/srv/www',
		],
	);

	# or the targets as hashes, which allows a name and a list for ssh_options
	my $other_shotgun = App::Shotgun->new(
		source   => '/path/to/site',
		filelist => 'filelist.txt',
		targets  => [
			{
				type     => 'SFTP',
				name     => 'Target 1', # optional
				path     => '/tmp/testenv', # optional
				hostname => 'sftp.example.com',
				username => 'user',
				# prepared ssh key authentication just works
			},
		],
	);

	# Order of upload:
	# FTP target:  robots.txt
	# SFTP target: robots.txt
	# FTP target:  dir/dir/dir/file.txt
	# SFTP target: dir/dir/dir/file.txt
	# ...

	$shotgun->shot;

	print "Success: ".( $shotgun->success ? 'YES' : 'NO' )."\n";
	print "Error: ".$shotgun->error unless $shotgun->success;

=head1 DESCRIPTION

This module uploads the filelist textfile given via L</filelist> or the filelist given as array via L</files> to all given L</targets>.
It uploads file after file, to target after target, that means, first file will get uploaded to all target, and if they all are
successful done, the next file will be uploaded. This module doesn't do any "smart" things like compare filesize/modification time/etc and
just uploads the files. Hence the name "shotgun" which is appropriate.

A failed run stops at the first error, shuts all targets down and leaves L</success> false and L</error> set.

Please look at the appropriate C<App::Shotgun::Target::*> classes for their attributes and how to use them.

The targets are L<App::Shotgun::Target::FTP> and L<App::Shotgun::Target::SFTP>. A target without a C<username> takes its
login from F<~/.netrc>.

A name in the file list is relative to L</source> and to the path of the target: a name that is absolute or has a
C<..> part is refused before anything is connected ( for the details see L</files> ). So are control characters ( line ends among them ) in a file name
or in the path of a target. A symlink named in L</file> or L</filelist> is followed wherever
it points; for L</filerecursive> see there.

The command line front end is L<shotgun>.

App::Shotgun runs on Unix-like systems (Linux, the BSDs, macOS and Cygwin).
Native Windows is not supported: L<Expect>, which the SFTP transport depends
on, needs L<IO::Tty>, and that does not build there.

=head2 logger

A L<Log::Dispatch> object that everything is logged to, including the errors of a failed run. The targets log through
this object too.

The default is: a logger printing every message to the screen. Only for Perl, not a command line option.

=head2 transferlog

Path to a file that every successful transfer is logged to, one line per transfer.

If not set, transfers are not logged to a file.

=head2 parallel

Enable full parallel uploads to ALL targets at the same time, instead of the
default behaviour of uploading one file to one target at a time.

The default is: 0 ( disabled )

=head2 filerecursive

Get the file list from the source directory, recursively ( like C<ls -lR> ).

A symlink to a file or directory inside L</source> is followed and uploaded under the name of the link, also inside
a linked directory, so every way to a file is uploaded. A link back into a directory that is being walked is left
out, so a symlink loop ends. A directory link that would be followed more than 1000 times ( cross linked directories )
ends the run with an error naming it. A symlink that leads out of L</source>, or that cannot be resolved, is refused:
the run dies naming it, before anything is connected.

The default is: 0 ( disabled )

=head2 source

The source directory containing the files to upload. Defaults to current working directory.

=head2 filelist

Path to a text file containing list of files to upload (one per line, LF or CRLF line ends). Alternative to
L</file>.

=head2 file

ArrayRef of files to upload. Can be specified multiple times on command line. Alternative to L</filelist>.

=head2 files

ArrayRef of the files to upload, relative to L</source>. Built from either L</filelist> or L</file> unless given.
When L</filerecursive> is set, the list is instead built by scanning the L</source> directory recursively. Only for
Perl, not a command line option.

A name that is absolute, has a C<..> part or contains a control character is refused: the run dies naming it, before
anything is connected. A backslash counts as a separator, and a part of only dots and spaces with two or more dots
counts as C<..>.

=head2 targets

ArrayRef of target configurations, one HashRef each: the C<type> (C<FTP> or C<SFTP>) and the attributes of that
transport. Built from L</target> unless given.

A mistyped separator in a target string can put the password into another value, so a target is refused, without
showing the value, when a value other than C<password> contains C<password=>, when its C<hostname> contains a space,
C<=>, C<;> or a control character, or when its C<username> or C<password> contains a control character.

=head2 target

ArrayRef of target specification strings. Format: C<type:key=value:key=value...>

Example: C<FTP:hostname=ftp.example.com:username=user:password=pass:path=/htdocs>

=head2 connections

Internal ArrayRef of connection objects (instances of C<App::Shotgun::Target::*>).

=head2 current_connection

Internal counter tracking which connection is currently being used for upload.

=head2 current_file

Internal attribute tracking the file currently being uploaded.

=head2 success

Boolean indicating whether all uploads completed successfully. Check this after calling L</shot>.

=head2 error

Error message if the upload failed. Only set when L</success> is false.

=head2 shot

The main entry point of this module. Connects to all targets, uploads the files and runs the POE kernel until the run
is over.

Returns nothing. Check L</success> and L</error> afterwards: the first error stops the run, all targets are shut down.
A run without files or without targets dies before anything is connected.

=head2 shot_poe

Use this method if you are embedding this module in a bigger POE-based program. The only difference with L</shot> is that
this method will not run the POE kernel, leaving it to the caller to do so.

=head1 SEE ALSO

L<shotgun>, L<App::Shotgun::Target>, L<App::Shotgun::Target::FTP>, L<App::Shotgun::Target::SFTP>

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-app-shotgun/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHORS

=over 4

=item *

Torsten Raudssus <getty@cpan.org>

=item *

Apocalypse <APOCAL@cpan.org>

=back

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
