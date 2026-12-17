package System::InvAndConf::Packages::Config::Repos::backends::Linux::Debian;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Config::Repos::backends::Linux';
use System::InvAndConf::Packages::Inventory::Repos                          qw();
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Debian qw();
use System::InvAndConf::Util                                                qw();

=head1 NAME

System::InvAndConf::Packages::Config::Repos::backends::Linux::Debian - apt repo management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where added repos and their keys go.
our $SOURCES_DIR = '/etc/apt/sources.list.d';
our $KEYRING_DIR = '/etc/apt/keyrings';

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

Needs C<suites>, and C<components> unless a suite is a path ending in
C</>, in which case there may be none. Refuses C<priority> and
C<key_name>.

=cut

sub check_add {
	my ( $class, $add ) = @_;

	die("apt repos need suites\n")      if !defined( $add->{suites}[0] );
	die("apt repos have no priority\n") if defined( $add->{priority} );
	die("key_name is only for apk\n")   if defined( $add->{key_name} );
	# a suite ending in / is a path in a flat repo
	my $has_path_suite = 0;
	foreach my $suite ( @{ $add->{suites} } ) {
		if ( $suite =~ m{/\z} ) {
			$has_path_suite = 1;
		}
	}
	if ($has_path_suite) {
		die("a suite that is a path can not have components\n") if defined( $add->{components}[0] );
	} elsif ( !defined( $add->{components}[0] ) ) {
		die("apt repos need components\n");
	}

	return;
} ## end sub check_add

=head2 add_steps

Writes the key, if any, then the C<.sources> file, then deletes an old
key, or a file of the repo's not named as added now.

=cut

sub add_steps {
	my ( $class, %opts ) = @_;

	my $root     = $opts{fs_root};
	my $file     = $SOURCES_DIR . '/' . System::InvAndConf::Util::tool_name() . '-' . $opts{name} . '.sources';
	my $key_file = $KEYRING_DIR . '/' . System::InvAndConf::Util::tool_name() . '-' . $opts{name} . '.asc';

	my @lines = (
		System::InvAndConf::Util::managed_header('#'),
		'Types: deb',
		'URIs: ' . $opts{url},
		'Suites: ' . join( ' ', @{ $opts{suites} } ),
	);
	push( @lines, 'Components: ' . join( ' ', @{ $opts{components} } ) ) if defined( $opts{components}[0] );
	push( @lines, 'Signed-By: ' . $key_file )                            if defined( $opts{key} );
	push( @lines, 'Trusted: yes' )                                       if $opts{unsigned};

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

=head2 remove_steps

Deletes the repo's file and its key.

=cut

sub remove_steps {
	my ( $class, %opts ) = @_;

	return (
		{ name => 'delete', path => $opts{fs_root} . $opts{repo}{file} },
		{
			name => 'delete',
			path => $opts{fs_root}
				. $KEYRING_DIR . '/'
				. System::InvAndConf::Util::tool_name() . '-'
				. $opts{name} . '.asc'
		},
	);
} ## end sub remove_steps

=head2 toggle_steps

Edits the repo's file, see L</set_enabled>.

=cut

sub toggle_steps {
	my ( $class, %opts ) = @_;

	my $path     = $opts{fs_root} . $opts{repo}{file};
	my $original = $class->read_original($path);
	my $deb822   = 0;
	if ( $path =~ /\.sources\z/ ) {
		$deb822 = 1;
	}

	return (
		{
			name     => 'edit',
			path     => $path,
			original => $original,
			content  => set_enabled( $original, $opts{enable}, $deb822 )
		}
	);
} ## end sub toggle_steps

=head2 set_enabled

Returns the text of a sources file with its entries enabled or
disabled. For deb822, C<Enabled> is set in each stanza, added before
its first field to disable one without it. For one line entries,
disabling comments out each, starting it with C<#NAME-disabled#>, NAME
being L<System::InvAndConf::Util/tool_name>,
and enabling uncomments only those.

- text :: The file's contents.

- enable :: 1 to enable, 0 to disable.

- deb822 :: 1 if a C<.sources> file.

    set_enabled( "deb https://x trixie main\n", 0, 0 );
    # "#dangernoodle-disabled# deb https://x trixie main\n"

=cut

sub set_enabled {
	my ( $text, $enable, $deb822 ) = @_;

	my $marker = System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Debian::disabled_marker();
	my @lines  = split( /\n/, $text, -1 );
	if ( !$deb822 ) {
		foreach my $line (@lines) {
			if ($enable) {
				if ( index( $line, $marker ) == 0 ) {
					$line = substr( $line, length($marker) );
				}
			} elsif ( $line =~ /\A\s*deb(?:-src)?\s/ ) {
				$line = $marker . $line;
			}
		}
		return join( "\n", @lines );
	} ## end if ( !$deb822 )

	my @out;
	my @stanza;
	foreach my $line (@lines) {
		if ( $line =~ /\A\s*\z/ ) {
			# a blank line ends the stanza
			push( @out, _set_stanza_enabled( \@stanza, $enable ) );
			@stanza = ();
			push( @out, $line );
		} else {
			push( @stanza, $line );
		}
	} ## end foreach my $line (@lines)
	push( @out, _set_stanza_enabled( \@stanza, $enable ) );

	return join( "\n", @out );
} ## end sub set_enabled

# _set_stanza_enabled
#
# Sets the Enabled field of one deb822 stanza.
#
# Args...
#   - stanza :: Array ref of the stanza's lines, comments included, no
#     blank lines. Not changed.
#   - enable :: 1 to enable, 0 to disable.
#
# Returns...
#   The list of the stanza's lines, with any Enabled field set to yes or
#   no, or if there is none and it is being disabled, "Enabled: no" put
#   before the first field. A stanza of only comments is left as is.
#
# Example...
#   my @lines = _set_stanza_enabled( [ '# main', 'Types: deb', 'URIs: http://deb.example.org' ], 0 );
#   # ( '# main', 'Enabled: no', 'Types: deb', 'URIs: http://deb.example.org' )
sub _set_stanza_enabled {
	my ( $stanza, $enable ) = @_;

	my @stanza_lines = @{$stanza};
	my $value        = 'no';
	if ($enable) {
		$value = 'yes';
	}

	# the index of the first field, past any comments
	my $first_field;
	foreach my $index ( 0 .. $#stanza_lines ) {
		if ( $stanza_lines[$index] =~ /\A[A-Za-z0-9\-]+\s*:/ ) {
			$first_field = $index;
			last;
		}
	}
	return @stanza_lines if !defined($first_field);

	my $has_enabled = 0;
	foreach my $stanza_line (@stanza_lines) {
		if ( $stanza_line =~ /\AEnabled\s*:/i ) {
			$has_enabled = 1;
		}
	}
	if ($has_enabled) {
		foreach my $stanza_line (@stanza_lines) {
			$stanza_line =~ s/\A(Enabled\s*:\s*).*\z/$1$value/i;
		}
	} elsif ( !$enable ) {
		splice( @stanza_lines, $first_field, 0, 'Enabled: no' );
	}

	return @stanza_lines;
} ## end sub _set_stanza_enabled

1;
