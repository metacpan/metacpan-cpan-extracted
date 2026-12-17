package System::InvAndConf::Packages::Config::Repos::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                      qw(-no_match_vars);
use System::InvAndConf::Packages::Inventory::Repos               qw();
use System::InvAndConf::Packages::Config::Repos::backends::Linux qw();
use System::InvAndConf::Util                                     qw();

=head1 NAME

System::InvAndConf::Packages::Config::Repos::backends::FreeBSD - FreeBSD pkg repo management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where added repos and overrides go, and keys.
our $REPOS_DIR = '/usr/local/etc/pkg/repos';
our $KEY_DIR   = '/usr/local/etc/pkg/keys';

# The system's keys, for repos added without one.
our $FINGERPRINTS = '/usr/share/keys/pkg';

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

=head2 key_kind

Returns C<pem>.

=cut

sub key_kind {
	return 'pem';
}

=head2 url_types

Returns C<baseurl>.

=cut

sub url_types {
	return ('baseurl');
}

=head2 check_add

Refuses C<suites>, C<components>, and C<key_name>.

=cut

sub check_add {
	my ( $class, $add ) = @_;

	return System::InvAndConf::Packages::Config::Repos::backends::Linux->check_add($add);
}

=head2 add_steps

Writes the key, if any, then the repo's config, then deletes an old key.

=cut

sub add_steps {
	my ( $class, %opts ) = @_;

	my $root     = $opts{fs_root};
	my $file     = $REPOS_DIR . '/' . System::InvAndConf::Util::tool_name() . '-' . $opts{name} . '.conf';
	my $key_file = $KEY_DIR . '/' . System::InvAndConf::Util::tool_name() . '-' . $opts{name} . '.pub';

	my @values = ( 'url: "' . $opts{url} . '"' );
	push( @values, 'mirror_type: "srv"' ) if $opts{url} =~ /\Apkg\+/;
	if ( $opts{unsigned} ) {
		push( @values, 'signature_type: "none"' );
	} elsif ( defined( $opts{key} ) ) {
		push( @values, 'signature_type: "pubkey"', 'pubkey: "' . $key_file . '"' );
	} else {
		push( @values, 'signature_type: "fingerprints"', 'fingerprints: "' . $FINGERPRINTS . '"' );
	}
	push( @values, 'enabled: yes' );
	push( @values, 'priority: ' . $opts{priority} ) if defined( $opts{priority} );
	my $content
		= System::InvAndConf::Util::managed_header('#') . "\n"
		. $opts{name} . ": {\n"
		. join( ",\n", map { '  ' . $_ } @values ) . "\n}\n";

	my @steps;
	if ( defined( $opts{key} ) ) {
		push( @steps, { name => 'write', path => $root . $key_file, content => $opts{key}, mode => oct('0644') } );
	}
	push( @steps, { name => 'write', path => $root . $file, content => $content, mode => oct('0644') } );
	# without a key, one written for it before is removed
	if ( !defined( $opts{key} ) ) {
		push( @steps, { name => 'delete', path => $root . $key_file } );
	}

	return @steps;
} ## end sub add_steps

=head2 remove_steps

Deletes the repo's config and its key.

=cut

sub remove_steps {
	my ( $class, %opts ) = @_;

	my $base = System::InvAndConf::Util::tool_name() . '-' . $opts{name};

	return (
		{ name => 'delete', path => $opts{fs_root} . $REPOS_DIR . '/' . $base . '.conf' },
		{ name => 'delete', path => $opts{fs_root} . $KEY_DIR . '/' . $base . '.pub' },
	);
} ## end sub remove_steps

=head2 toggle_steps

For a repo added before, edits C<enabled> in its config. Otherwise
writes C<NAME: { enabled: yes }> or C<NAME: { enabled: no }> to
C</usr/local/etc/pkg/repos/NAME.conf>, or if that is there and only sets
up that repo, edits its C<enabled>, adding it if missing. Dies if it
sets up other repos too.

=cut

sub toggle_steps {
	my ( $class, %opts ) = @_;

	my $name  = $opts{name};
	my $value = 'no';
	my $verb  = 'disable';
	if ( $opts{enable} ) {
		$value = 'yes';
		$verb  = 'enable';
	}

	# A repo added before is changed in its own config, any other via a
	# override of its name.
	my $path = $opts{fs_root} . $REPOS_DIR . '/' . $name . '.conf';
	if ( $opts{repo}{managed} ) {
		$path = $opts{fs_root} . $REPOS_DIR . '/' . System::InvAndConf::Util::tool_name() . '-' . $name . '.conf';
	} elsif ( !-e $path ) {
		return (
			{
				name    => 'write',
				path    => $path,
				content => $name . ': { enabled: ' . $value . " }\n",
				mode    => oct('0644')
			}
		);
	} ## end elsif ( !-e $path )

	my $original = System::InvAndConf::Packages::Config::Repos::backends::Linux->read_original($path);
	# the repo names it sets up, comments left out
	my $bare = $original;
	$bare =~ s/#[^\n]*//g;
	my @names;
	while ( $bare =~ /^\s*"?([A-Za-z0-9_.\-]+)"?\s*[:=]?\s*\{/mg ) {
		push( @names, $1 );
	}
	if ( scalar(@names) != 1 || $names[0] ne $name ) {
		die( $path . ' sets up ' . join( ', ', @names ) . ', so can not be used to ' . $verb . ' ' . $name . "\n" );
	}

	# an enabled setting, at a line start or after { or , and its value
	my $enabled_setting = qr/((?:^|[{,])\s*enabled\s*[:=]\s*)"?(?:yes|no|true|false|on|off)"?/mi;
	# the repo's opening, name: {
	my $repo_opening = qr/(\Q$name\E"?\s*[:=]?\s*\{)/;

	my $content = $original;
	# set enabled if there, else add it just after the opening
	my $replaced = $content =~ s/$enabled_setting/$1$value/;
	if ( !$replaced ) {
		$content =~ s/$repo_opening/$1 enabled: $value,/;
	}

	return ( { name => 'edit', path => $path, original => $original, content => $content } );
} ## end sub toggle_steps

1;
