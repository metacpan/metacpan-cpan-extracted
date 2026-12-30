package App::Shotgun::Target;

our $VERSION = '0.100';

use strict;
use warnings;

# ABSTRACT: Role for all App::Shotgun targets

use Moose::Role;
use MooseX::Types::Path::Class;


has shotgun => (
	isa => 'App::Shotgun',
	is => 'ro',
	required => 1,
	weak_ref => 1,
	handles => {
		error => '_error',
		ready => '_ready',
		xferdone => '_xferdone',
		file => 'current_file',
	},
);

has _type => (
	isa => 'Str',
	is => 'ro',
	lazy => 1,
	init_arg => undef,
	default => sub {
		my $self = shift;
		if ( ref( $self ) =~ /::([^\:]+)$/ ) {
			return $1;
		} else {
			die "Unknown object: $self";
		}
	},
);


has name => (
	isa => 'Str',
	is => 'ro',
	lazy => 1,
	default => sub {
		my $self = shift;
		my $str = $self->_type . "::" . $self->hostname;
		if ( $self->can( 'port' ) ) {
			$str .= ":" . $self->port;
		}
		$str .= "::" . $self->path;
		return $str;
	},
);


has hostname => (
	isa => 'Str',
	is => 'ro',
	required => 1,
);


has path => (
	isa => 'Path::Class::Dir',
	is => 'ro',
	coerce => 1,
	default => sub { Path::Class::Dir->new( '/' ) },
);


# the state this target is in
{
	use Moose::Util::TypeConstraints;

	# init means it's still connecting/authenticating to the target
	# ready means it's ready to transfer files
	# testdir means it's testing to see if a path exists on the target
	# dir means it's creating/processing a directory on the target
	# xfer means it's currently transferring a file to the target
	has state => (
		isa => enum( [ qw( init ready testdir dir xfer ) ] ),
		is => 'rw',
		default => 'init',
		init_arg => undef,
	);

	no Moose::Util::TypeConstraints;
}

# the file we are currently transferring's path entries
has _filedirs => (
	isa => 'ArrayRef[Str]',
	is => 'rw',
	default => sub { [] },
	init_arg => undef,
);

# directories we know that is on the server
has _knowndirs => (
	traits => ['Hash'],
	isa => 'HashRef[Str]',
	is => 'ro',
	init_arg => undef,
	default => sub {
		return {
			# obviously the root exists... :)
			'/' => 1,
		};
	},
	handles => {
		known_dir => 'exists',
	},
);

sub add_known_dir {
	my( $self, $path ) = @_;

	$self->_knowndirs->{ $path } = 1;
	return;
}

sub _build_filedirs {
	my $self = shift;

	my @dirs;
	foreach my $d ( $self->file->dir->dir_list ) {
		if ( ! defined $dirs[0] ) {
			push( @dirs, Path::Class::Dir->new( $self->path, $d )->stringify );
		} else {
			push( @dirs, Path::Class::Dir->new( $dirs[-1], $d )->stringify );
		}
	}

	# Weed out the known directories
	foreach my $d ( @dirs ) {
		if ( ! $self->known_dir( $d ) ) {
			push( @{ $self->_filedirs }, $d );
		}
	}

	return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::Shotgun::Target - Role for all App::Shotgun targets

=head1 VERSION

version 0.100

=head1 SYNOPSIS

	package App::Shotgun::Target::Foo;

	use MooseX::POE::SweetArgs;

	with 'App::Shotgun::Target';

	# tell the sync loop when the connection is up
	sub START { ... $_[0]->ready( $_[0] ) }

	# upload $self->file, then report back
	event transfer => sub { ... $_[0]->xferdone( $_[0] ) };

	# end the run on the first failure
	event put_error => sub { $_[0]->error( 'went wrong' ) };

	# the sync loop asks for the disconnect
	event shutdown => sub { ... };

=head1 DESCRIPTION

The role every transport composes: L<App::Shotgun::Target::FTP> and L<App::Shotgun::Target::SFTP> do. It provides the
common attributes ( L</hostname>, L</path>, L</name>, L</state> ), the cache of the directories known to exist on the
server and the hand-over to the L<App::Shotgun> sync loop: C<ready> once connected, C<xferdone> after each file,
C<error> to end the run. A transport answers the events C<transfer> and C<shutdown>.

A new transport composes this role and is added to the list of known target types in L<App::Shotgun>.

=head2 shotgun

The L<App::Shotgun> object this target belongs to. Required, and held weakly: the target reports to it through
C<error>, C<ready> and C<xferdone> and reads the file being transferred from it.

=head2 name

The name of the target. Set this to something descriptive so you can figure out what went wrong in the logs!

The default is: type::hostname:port::path

Example: "FTP::foo.com:21::/"

=head2 hostname

The hostname of the target to connect to. Can be a DNS string or ipv4/6 address.

required.

=head2 path

The path on the target to consider our "root" directory.

The default is: /

=head2 state

The state the target is in, one of C<init> ( still connecting and authenticating ), C<ready> ( waiting for the next
file ), C<testdir> ( testing whether the directory of the file exists ), C<dir> ( creating the directory of the file )
and C<xfer> ( transferring the file ). Set by the transport, not by the caller.

=for Pod::Coverage add_known_dir known_dir

=head1 SEE ALSO

L<App::Shotgun>, L<App::Shotgun::Target::FTP>, L<App::Shotgun::Target::SFTP>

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
