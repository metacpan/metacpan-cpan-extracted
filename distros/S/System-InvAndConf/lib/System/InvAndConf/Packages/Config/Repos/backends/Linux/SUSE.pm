package System::InvAndConf::Packages::Config::Repos::backends::Linux::SUSE;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Config::Repos::backends::Linux';
use System::InvAndConf::Packages::Inventory::Repos qw();
use System::InvAndConf::Util                       qw();

=head1 NAME

System::InvAndConf::Packages::Config::Repos::backends::Linux::SUSE - zypper repo management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where added repos and their keys go.
our $REPO_DIR = '/etc/zypp/repos.d';
our $KEY_DIR  = '/etc/pki/rpm-gpg';

=head1 DESCRIPTION

See L<System::InvAndConf::Packages::Config::Repos/Per Family>, and
L<System::InvAndConf::Packages::Config::Repos::backends::Linux> for what each method
is for.

=head1 METHODS

=head2 can_manage

Returns 1.

=cut

sub can_manage {
	return 1;
}

=head2 check_add

As the parent's, plus the priority must be 1 to 99.

=cut

sub check_add {
	my ( $class, $add ) = @_;

	$class->SUPER::check_add($add);
	if ( defined( $add->{priority} ) ) {
		die("priority must be 1 to 99\n") if $add->{priority} < 1;
		die("priority must be 1 to 99\n") if $add->{priority} > 99;
	}

	return;
} ## end sub check_add

=head2 add_steps

Writes the key, if any, and imports it with C<rpm --import> if it was
written, then writes the C<.repo> file, then deletes an old key, or a
file of the repo's not named as added now.

=cut

sub add_steps {
	my ( $class, %opts ) = @_;

	my $root     = $opts{fs_root};
	my $file     = $REPO_DIR . '/' . System::InvAndConf::Util::tool_name() . '-' . $opts{name} . '.repo';
	my $key_file = $KEY_DIR . '/RPM-GPG-KEY-' . System::InvAndConf::Util::tool_name() . '-' . $opts{name};

	my @lines = (
		System::InvAndConf::Util::managed_header('#'),
		'[' . $opts{name} . ']',
		'name=' . $opts{name},
		'enabled=1', 'autorefresh=1', 'baseurl=' . $opts{url},
		'type=rpm-md',
	);
	if ( $opts{unsigned} ) {
		push( @lines, 'gpgcheck=0' );
	} else {
		push( @lines, 'gpgcheck=1' );
	}
	push( @lines, 'gpgkey=file://' . $key_file )  if defined( $opts{key} );
	push( @lines, 'priority=' . $opts{priority} ) if defined( $opts{priority} );

	my @steps;
	if ( defined( $opts{key} ) ) {
		push(
			@steps,
			{ name => 'write', path => $root . $key_file, content => $opts{key}, mode => oct('0644') },
			{
				name        => 'import',
				command     => [ 'rpm', '--import', $root . $key_file ],
				after_write => $root . $key_file
			},
		);
	} ## end if ( defined( $opts{key} ) )
	push( @steps,
		{ name => 'write', path => $root . $file, content => join( "\n", @lines ) . "\n", mode => oct('0644') } );
	# without a key, one written for it before is removed
	if ( !defined( $opts{key} ) ) {
		push( @steps, { name => 'delete', path => $root . $key_file } );
	}
	# a repo moved from a file of another name
	if ( defined( $opts{repo} ) && $opts{repo}{file} ne $file ) {
		push( @steps, { name => 'delete', path => $root . $opts{repo}{file} } );
	}

	return @steps;
} ## end sub add_steps

=head2 remove_steps

Deletes the repo's file and its key file. The key stays in the rpm
database, as other repos may be signed with it.

=cut

sub remove_steps {
	my ( $class, %opts ) = @_;

	return (
		{ name => 'delete', path => $opts{fs_root} . $opts{repo}{file} },
		{
			name => 'delete',
			path => $opts{fs_root}
				. $KEY_DIR
				. '/RPM-GPG-KEY-'
				. System::InvAndConf::Util::tool_name() . '-'
				. $opts{name}
		},
	);
} ## end sub remove_steps

=head2 toggle_steps

C<zypper -n modifyrepo -e> or C<-d>.

=cut

sub toggle_steps {
	my ( $class, %opts ) = @_;

	if ( $opts{enable} ) {
		return ( { name => 'enable', command => [ 'zypper', '-n', 'modifyrepo', '-e', $opts{name} ] } );
	}

	return ( { name => 'disable', command => [ 'zypper', '-n', 'modifyrepo', '-d', $opts{name} ] } );
}

1;
