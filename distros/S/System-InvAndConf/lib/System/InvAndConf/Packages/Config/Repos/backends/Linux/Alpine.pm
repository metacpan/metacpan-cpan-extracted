package System::InvAndConf::Packages::Config::Repos::backends::Linux::Alpine;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Config::Repos::backends::Linux';
use File::Slurp                                    qw(read_file);
use System::InvAndConf::Packages::Inventory::Repos qw();
use System::InvAndConf::Util                       qw();

=head1 NAME

System::InvAndConf::Packages::Config::Repos::backends::Linux::Alpine - apk repo management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The repo list and where keys go.
our $REPOSITORIES = '/etc/apk/repositories';
our $KEY_DIR      = '/etc/apk/keys';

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

=head2 check_add

A key needs C<key_name>, a file name ending in C<.pub>, C<@> allowed as
in Alpine's own, and C<key_name> needs a key. Refuses C<unsigned>, C<priority>, C<suites>,
and C<components>.

=cut

sub check_add {
	my ( $class, $add ) = @_;

	die("apk always checks signatures, so a repo can not be unsigned\n") if $add->{unsigned};
	die("apk repos have no priority\n")                                  if defined( $add->{priority} );
	if ( defined( $add->{suites}[0] ) || defined( $add->{components}[0] ) ) {
		die("suites and components are only for apt\n");
	}
	if ( defined( $add->{key} ) && !defined( $add->{key_name} ) ) {
		die("an apk key needs key_name, the file name it is signed as\n");
	}
	if ( !defined( $add->{key} ) && defined( $add->{key_name} ) ) {
		die("key_name needs a key\n");
	}
	if ( defined( $add->{key_name} ) ) {
		my $key_name    = $add->{key_name};
		my $invalid_key = 'key_name "' . $key_name . "\" is not valid\n";
		die($invalid_key) if ref($key_name);
		# such as alpine-devel@lists.alpinelinux.org-6165ee59.rsa.pub
		die($invalid_key) if $key_name !~ /\A[A-Za-z0-9][A-Za-z0-9_.\@\-]*\.pub\z/;
		die($invalid_key) if length($key_name) > 200;
	}

	return;
} ## end sub check_add

=head2 add_steps

Writes the key, unless already there the same, then edits the repo
list, replacing a repo of the name added before, or appending it. A key
written is noted in the marker line, so removing deletes it. A key file
there with other contents is refused, unless it was this repo's.

=cut

sub add_steps {
	my ( $class, %opts ) = @_;

	my $root     = $opts{fs_root};
	my $path     = $root . $REPOSITORIES;
	my $original = $class->read_original($path);
	my $old_key;
	if ( defined( $opts{repo} ) ) {
		$old_key = $opts{repo}{extra}{key_name};
	}

	# The key, if written here, is noted in the marker line so removing
	# deletes it.
	my @steps;
	my $noted_key;
	if ( defined( $opts{key} ) ) {
		my $key_path    = $root . $KEY_DIR . '/' . $opts{key_name};
		my $current     = read_file( $key_path, err_mode => 'quiet' );
		my $key_is_ours = 0;
		if ( defined($old_key) && $old_key eq $opts{key_name} ) {
			$key_is_ours = 1;
		}
		if ( !defined($current) || $key_is_ours ) {
			push( @steps, { name => 'write', path => $key_path, content => $opts{key}, mode => oct('0644') } );
			$noted_key = $opts{key_name};
		} elsif ( $current ne $opts{key} ) {
			die( $key_path . " already exists with other contents\n" );
		}
	} ## end if ( defined( $opts{key} ) )

	my $marker = '# ' . System::InvAndConf::Util::tool_name() . ' ' . $opts{name};
	if ( defined($noted_key) ) {
		$marker .= ' key=' . $noted_key;
	}
	my $text = remove_block( $original, $opts{name} );
	if ( $text ne '' && $text !~ /\n\z/ ) {
		$text .= "\n";
	}
	$text .= $marker . "\n" . $opts{url} . "\n";
	push( @steps, { name => 'edit', path => $path, original => $original, content => $text } );

	if ( defined($old_key) && ( $noted_key // '' ) ne $old_key ) {
		push( @steps, { name => 'delete', path => $root . $KEY_DIR . '/' . $old_key } );
	}

	return @steps;
} ## end sub add_steps

=head2 remove_steps

Edits the repo out of the list, then deletes the key it wrote, if any.

=cut

sub remove_steps {
	my ( $class, %opts ) = @_;

	my $path         = $opts{fs_root} . $REPOSITORIES;
	my $original     = $class->read_original($path);
	my $content      = remove_block( $original, $opts{name} );
	my @steps        = ( { name => 'edit', path => $path, original => $original, content => $content } );
	my $old_key_name = $opts{repo}{extra}{key_name};
	if ( defined($old_key_name) ) {
		push( @steps, { name => 'delete', path => $opts{fs_root} . $KEY_DIR . '/' . $old_key_name } );
	}

	return @steps;
} ## end sub remove_steps

=head2 toggle_steps

Comments the repo's line out, or back in.

=cut

sub toggle_steps {
	my ( $class, %opts ) = @_;

	my $path     = $opts{fs_root} . $REPOSITORIES;
	my $original = $class->read_original($path);
	my @lines    = split( /\n/, $original, -1 );
	my $wanted   = $opts{repo}{extra}{line};

	# A repo added before is the line after its marker, so lines before
	# that are passed over.
	my $past_marker = 1;
	if ( $opts{repo}{managed} ) {
		$past_marker = 0;
	}
	my $tool_name = System::InvAndConf::Util::tool_name();
	foreach my $index ( 0 .. $#lines ) {
		if ( !$past_marker && $lines[$index] =~ /\A\s*#\s*\Q$tool_name\E\s+\Q$opts{name}\E(?:\s|\z)/ ) {
			$past_marker = 1;
		}
		next if !$past_marker;

		my $line      = $lines[$index];
		my $commented = 0;
		if ( $line =~ s/\A\s*#\s*// ) {
			$commented = 1;
		}
		# the repo's line is kept with single spaces, so one spaced out by
		# hand is matched with its spaces made single too
		( my $single_spaced = $line ) =~ s/\s+/ /g;
		next if $single_spaced !~ /\A ?\Q$wanted\E ?\z/;
		if ( $opts{enable} && $commented ) {
			$lines[$index] = $wanted;
			last;
		}
		if ( !$opts{enable} && !$commented ) {
			$lines[$index] = '#' . $wanted;
			last;
		}
	} ## end foreach my $index ( 0 .. $#lines )

	return ( { name => 'edit', path => $path, original => $original, content => join( "\n", @lines ) } );
} ## end sub toggle_steps

=head2 remove_block

Returns the text of the repo list without a repo added before, its
C<# TOOL NAME> line, TOOL being L<System::InvAndConf::Util/tool_name>,
and the line after.

    remove_block( "# dangernoodle local\nhttps://x/main\n", 'local' );    # ''

=cut

sub remove_block {
	my ( $text, $name ) = @_;

	my $tool_name = System::InvAndConf::Util::tool_name();
	my @lines     = split( /\n/, $text, -1 );
	my @kept;
	# the repo is the line after its marker, so both are dropped
	my $skip_next = 0;
	foreach my $line (@lines) {
		if ($skip_next) {
			$skip_next = 0;
			next;
		}
		if ( $line =~ /\A\s*#\s*\Q$tool_name\E\s+\Q$name\E(?:\s|\z)/ ) {
			$skip_next = 1;
			next;
		}
		push( @kept, $line );
	} ## end foreach my $line (@lines)

	return join( "\n", @kept );
} ## end sub remove_block

1;
