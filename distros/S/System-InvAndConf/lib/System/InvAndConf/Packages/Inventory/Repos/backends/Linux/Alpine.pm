package System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Alpine;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux';
use File::Slurp              qw(read_file);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Alpine - apk repos

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C</etc/apk/repositories>, for the host or a root. A line commented out
that is only a URL, or a tag and URL, is a disabled repo, as that is how
Alpine ships those not used. apk always checks signatures.

A repo is named by the first of these it has...

- For one added by L<System::InvAndConf::Packages::Config::Repos>, the
name in the C<# TOOL NAME> line before it, TOOL being
L<System::InvAndConf::Util/tool_name>. If that line has
C<key=FILE>, the key is C</etc/apk/keys/FILE>.

- Its tag, without the C<@>.

- The last two parts of its URL after any C<scheme://>, such as
C<v3.20/main>, or the only one, such as C<packages> for C</packages>,
with any character a repo name can not have, such as the C<:> of a
port, made C<_>.

C<extra> has C<line>, the line as it is when enabled, C<tag> if tagged,
and C<key_name>, the C<key=FILE> name, if its C<# TOOL> line has
one.

=head1 METHODS

=head2 collect

Returns an array ref as from L<System::InvAndConf::Packages::Inventory::Repos>, or undef if
C</etc/apk/repositories> can not be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = '';
	if ( defined( $target->{root} ) ) {
		$root = $target->{root};
	}

	my $text = read_file( $root . '/etc/apk/repositories', err_mode => 'quiet' );

	return parse_repositories($text);
} ## end sub collect

=head2 parse_repositories

Parses C</etc/apk/repositories>, returning an array ref as from
L<System::InvAndConf::Packages::Inventory::Repos>, or undef if given undef.

    parse_repositories("https://dl-cdn.alpinelinux.org/alpine/v3.20/main\n#https://dl-cdn.alpinelinux.org/alpine/v3.20/community\n");
    # [ { name => 'v3.20/main', url => 'https://dl-cdn.alpinelinux.org/alpine/v3.20/main', enabled => 1, signed => 1,
    #     key => undef, priority => undef, file => '/etc/apk/repositories', managed => 0,
    #     extra => { line => 'https://dl-cdn.alpinelinux.org/alpine/v3.20/main' } },
    #   { name => 'v3.20/community', url => 'https://dl-cdn.alpinelinux.org/alpine/v3.20/community', enabled => 0, ... } ]

=cut

sub parse_repositories {
	my ($text) = @_;

	return undef if !defined($text);

	# The # TOOL line before a repo added by a repo job.
	my $tool_name = System::InvAndConf::Util::tool_name();
	my @repos;
	my $marker;
	foreach my $line ( split( /\n/, $text ) ) {
		if ( $line =~ /\A\s*#\s*\Q$tool_name\E\s+(\S+)(?:\s+key=(\S+))?\s*\z/ ) {
			my $marker_name = $1;
			my $marker_key  = $2;
			$marker = { name => $marker_name, key => $marker_key };
			next;
		}
		my $enabled = 1;
		if ( $line =~ s/\A\s*#\s*// ) {
			$enabled = 0;
		}
		if ( $line !~ /\A\s*(?:\@(\S+)\s+)?((?:[a-z][a-z0-9+.\-]*:\/\/|\/)\S*)\s*\z/ ) {
			undef($marker);
			next;
		}
		my $tag = $1;
		my $url = $2;

		# named by the last two parts of the URL after its scheme, such as
		# v3.20/main, or its only one, such as packages for /packages
		( my $without_scheme = $url ) =~ s{\A[a-z][a-z0-9+.\-]*://}{};
		my @url_parts = grep { $_ ne '' } split( /\//, $without_scheme );
		my $name      = join( '/', @url_parts > 1 ? @url_parts[ -2, -1 ] : @url_parts );
		# what a repo name can not have, such as the : of a port
		$name =~ tr{A-Za-z0-9_./\-}{_}c;

		my %repo = (
			name     => $name,
			url      => $url,
			enabled  => $enabled,
			signed   => 1,
			key      => undef,
			priority => undef,
			file     => '/etc/apk/repositories',
			managed  => 0,
			extra    => { line => $url },
		);
		if ( defined($tag) ) {
			$repo{name}        = $tag;
			$repo{extra}{tag}  = $tag;
			$repo{extra}{line} = '@' . $tag . ' ' . $url;
		}
		if ( defined($marker) ) {
			$repo{name}    = $marker->{name};
			$repo{managed} = 1;
			if ( defined( $marker->{key} ) ) {
				$repo{key} = '/etc/apk/keys/' . $marker->{key};
				$repo{extra}{key_name} = $marker->{key};
			}
		}

		push( @repos, \%repo );
		undef($marker);
	} ## end foreach my $line ( split( /\n/, $text ) )

	return \@repos;
} ## end sub parse_repositories

1;
