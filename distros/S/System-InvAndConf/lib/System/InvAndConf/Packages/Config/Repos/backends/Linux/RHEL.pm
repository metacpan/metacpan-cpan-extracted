package System::InvAndConf::Packages::Config::Repos::backends::Linux::RHEL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Config::Repos::backends::Linux';
use System::InvAndConf::Packages::Inventory::Repos qw();
use System::InvAndConf::Util                       qw();

=head1 NAME

System::InvAndConf::Packages::Config::Repos::backends::Linux::RHEL - dnf and yum repo management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where added repos and their keys go.
our $REPO_DIR = '/etc/yum.repos.d';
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

=head2 url_types

Returns C<baseurl>, C<mirrorlist>, and C<metalink>.

=cut

sub url_types {
	return qw(baseurl mirrorlist metalink);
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

Writes the key, if any, then the C<.repo> file, then deletes an old key,
or a file of the repo's not named as added now.

=cut

sub add_steps {
	my ( $class, %opts ) = @_;

	my $root     = $opts{fs_root};
	my $file     = $REPO_DIR . '/' . System::InvAndConf::Util::tool_name() . '-' . $opts{name} . '.repo';
	my $key_file = $class->key_file( $opts{name} );

	my @lines = (
		System::InvAndConf::Util::managed_header('#'),
		'[' . $opts{name} . ']',
		'name=' . $opts{name},
		$opts{url_type} . '=' . $opts{url}, 'enabled=1',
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
		push( @steps, { name => 'write', path => $root . $key_file, content => $opts{key}, mode => oct('0644') } );
	}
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

=head2 key_file

Returns the path of the key of an added repo, without the root.

    System::InvAndConf::Packages::Config::Repos::backends::Linux::RHEL->key_file('vendor');
    # '/etc/pki/rpm-gpg/RPM-GPG-KEY-dangernoodle-vendor'

=cut

sub key_file {
	my ( $class, $name ) = @_;

	return $KEY_DIR . '/RPM-GPG-KEY-' . System::InvAndConf::Util::tool_name() . '-' . $name;
}

=head2 remove_steps

Deletes the repo's file and its key.

=cut

sub remove_steps {
	my ( $class, %opts ) = @_;

	return (
		{ name => 'delete', path => $opts{fs_root} . $opts{repo}{file} },
		{ name => 'delete', path => $opts{fs_root} . $class->key_file( $opts{name} ) },
	);
}

=head2 toggle_steps

Edits C<enabled> in the repo's section of its file.

=cut

sub toggle_steps {
	my ( $class, %opts ) = @_;

	my $path     = $opts{fs_root} . $opts{repo}{file};
	my $original = $class->read_original($path);
	my $enabled  = 0;
	if ( $opts{enable} ) {
		$enabled = 1;
	}

	return (
		{
			name     => 'edit',
			path     => $path,
			original => $original,
			content  => set_ini_value( $original, $opts{name}, 'enabled', $enabled )
		}
	);
} ## end sub toggle_steps

=head2 set_ini_value

Returns the text of an INI file with a key of a section set, replacing
the line if there, else adding it after the section's header.

    set_ini_value( "[epel]\nenabled=1\n", 'epel', 'enabled', 0 );    # "[epel]\nenabled=0\n"

=cut

sub set_ini_value {
	my ( $text, $section, $key, $value ) = @_;

	my @lines = split( /\n/, $text, -1 );
	my $in_section;
	my $header;
	my $set;
	foreach my $index ( 0 .. $#lines ) {
		if ( $lines[$index] =~ /\A\s*\[\s*([^\]]+?)\s*\]/ ) {
			my $section_name = $1;
			$in_section = 0;
			if ( $section_name eq $section ) {
				$in_section = 1;
				# the first header for it, if listed twice
				if ( !defined($header) ) {
					$header = $index;
				}
			}
		} elsif ( $in_section && $lines[$index] =~ /\A\s*\Q$key\E\s*=/i ) {
			$lines[$index] = $key . '=' . $value;
			$set = 1;
		}
	} ## end foreach my $index ( 0 .. $#lines )
	# key missing, add it after the header
	if ( !$set && defined($header) ) {
		splice( @lines, $header + 1, 0, $key . '=' . $value );
	}

	return join( "\n", @lines );
} ## end sub set_ini_value

1;
