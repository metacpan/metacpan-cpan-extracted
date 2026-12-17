package System::InvAndConf::Shares::SMB;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Shares::SMB - Samba shares and settings, from testparm, usershares, and ZFS

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Share options listing who it is shared with, to the option the client
# gets.
our %CLIENT_OPTIONS = (
	'valid users'   => 'valid',
	'invalid users' => 'invalid',
	'read list'     => 'read',
	'write list'    => 'write',
	'admin users'   => 'admin',
	'hosts allow'   => 'allow',
	'hosts deny'    => 'deny',
);

# Where smb.conf is if smbd -b does not say.
our %DEFAULT_CONFIG = ( freebsd => '/usr/local/etc/smb4.conf', linux => '/etc/samba/smb.conf' );

=head1 SYNOPSIS

    use System::InvAndConf::Shares::SMB;

    my $smb = System::InvAndConf::Shares::SMB->collect;

=head1 DESCRIPTION

Reads what is shared over SMB by Samba. Nothing is collected unless C<smbd>
is installed, as C<testparm> and a stock smb.conf often come along with
client packages on hosts that are not Samba servers.

- Shares and settings :: C<testparm -s>, which gives the config as
Samba takes it, includes followed and only what differs from the
defaults, with names as Samba spells them, such as C<read only> for
C<writable = yes>.

- Usershares :: C<net usershare info>, with a source of C<usershare>,
their ACL entries as clients.

- ZFS :: Datasets with C<sharesmb> set, on Linux, where no usershare
already covers the path, as ZFS makes them as usershares, with a source
of C<zfs:DATASET>.

Who a share is shared with is taken from C<valid users>, C<invalid
users>, C<read list>, C<write list>, C<admin users>, C<hosts allow>,
and C<hosts deny>, each name a client with the option C<valid>,
C<invalid>, C<read>, C<write>, C<admin>, C<allow>, or C<deny>.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- shares :: Array ref of hash refs of C<name>, C<path>, C<source>,
C<testparm>, C<usershare>, or C<zfs:DATASET>, C<read_only>, 1 or 0,
C<guest_ok>, 1 or 0, C<comment>, and C<options>, a hash ref of all its
options.

- clients :: Array ref of hash refs of C<name>, C<client>, C<kind>,
C<user>, C<group>, C<host>, or C<any>, C<options>, an array ref, and
C<source>. For a usershare, C<options> is its ACL letter, C<R> for read
only, C<F> for full access, or C<D> for denied.

- settings :: Array ref of hash refs of C<name> and C<value>, the
C<[global]> settings.

- errors :: Array ref of what went wrong.

Takes C<os>, as C<$OSNAME>, defaulting to this system's.

    my $smb = System::InvAndConf::Shares::SMB->collect;

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os        = $opts{os} // $OSNAME;
	my %collected = ( shares => [], clients => [], settings => [], errors => [] );

	return \%collected if !defined( System::InvAndConf::Util::find_in_path('smbd') );

	if ( defined( System::InvAndConf::Util::find_in_path('testparm') ) ) {
		my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( 'testparm', '-s' );
		if ( defined($output) && $output =~ /^\s*\[/m ) {
			my $sections = parse_config($output);
			foreach my $section ( @{$sections} ) {
				if ( lc( $section->{name} ) eq 'global' ) {
					push(
						@{ $collected{settings} },
						map { +{ name => $_, value => $section->{options}{$_} } }
							sort( keys( %{ $section->{options} } ) )
					);
					next;
				}
				_add_share( \%collected, $section->{name}, 'testparm', $section->{options} );
			} ## end foreach my $section ( @{$sections} )
		} elsif ( $exit != 0 ) {
			push( @{ $collected{errors} }, 'testparm -s exited ' . $exit );
		}
	} ## end if ( defined( System::InvAndConf::Util::find_in_path...))

	my %usershare_paths;
	if ( defined( System::InvAndConf::Util::find_in_path('net') ) ) {
		my $output = System::InvAndConf::Util::run_command( 'net', 'usershare', 'info' );
		foreach my $section ( @{ parse_config($output) } ) {
			my $usershare = $section->{options};
			my %options   = (
				path        => $usershare->{path}    // '',
				comment     => $usershare->{comment} // '',
				'guest ok'  => ( ( $usershare->{guest_ok} // 'n' ) =~ /\Ay/i ? 'Yes' : 'No' ),
				'read only' => 'No',
			);
			my $share = _add_share( \%collected, $section->{name}, 'usershare', \%options, 1 );
			$usershare_paths{ $options{path} } = 1;
			foreach my $entry ( grep { $_ ne '' } split( /,/, $usershare->{usershare_acl} // '' ) ) {
				next if $entry !~ /\A(.+):([RFD])\z/i;
				my ( $who, $access ) = ( $1, uc($2) );
				push(
					@{ $collected{clients} },
					{
						name    => $section->{name},
						client  => ( lc($who) eq 'everyone' ? '*'   : $who ),
						kind    => ( lc($who) eq 'everyone' ? 'any' : 'user' ),
						options => [$access],
						source  => 'usershare',
					}
				);
			} ## end foreach my $entry ( grep { $_ ne '' } split( /,/...))
		} ## end foreach my $section ( @{ parse_config($output) ...})
	} ## end if ( defined( System::InvAndConf::Util::find_in_path...))

	if ( $os ne 'freebsd' && defined( System::InvAndConf::Util::find_in_path('zfs') ) ) {
		my $output = System::InvAndConf::Util::run_command( 'zfs', 'get', '-H', '-o', 'name,property,value', '-t',
			'filesystem', 'sharesmb,mountpoint' );
		my %datasets;
		foreach my $raw ( split( /\n/, $output // '' ) ) {
			my ( $dataset, $property, $value ) = split( /\t/, $raw );
			$datasets{$dataset}{$property} = $value if defined($value);
		}
		foreach my $dataset ( sort( keys(%datasets) ) ) {
			my $sharesmb   = $datasets{$dataset}{sharesmb}   // 'off';
			my $mountpoint = $datasets{$dataset}{mountpoint} // '';
			next if $sharesmb eq 'off' || $sharesmb eq '-' || $mountpoint !~ m{\A/};
			next if $usershare_paths{$mountpoint};
			my ($name) = $sharesmb =~ /(?:\A|,)name=([^,]+)/;
			( $name //= $dataset ) =~ s{[/:]}{_}g;
			_add_share( \%collected, $name, 'zfs:' . $dataset, { path => $mountpoint, sharesmb => $sharesmb } );
		}
	} ## end if ( $os ne 'freebsd' && defined( System::InvAndConf::Util::find_in_path...))

	return \%collected;
} ## end sub collect

=head1 FUNCTIONS

=head2 parse_config

Parses Samba config text, as C<testparm -s> or C<net usershare info>
give it, into an array ref of hash refs of C<name>, the section, and
C<options>, a hash ref of names to values, names lower cased with their
spaces squeezed, the last of a name winning. Lines before the first
section are left out.

    parse_config("[global]\n\tworkgroup = HOME\n[data]\n\tpath = /srv/data\n");
    # [ { name => 'global', options => { workgroup => 'HOME' } }, { name => 'data', options => { path => '/srv/data' } } ]

=cut

sub parse_config {
	my ($text) = @_;

	my @sections;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*(?:[#;]|\z)/;
		if ( $line =~ /\A\s*\[([^\]]+)\]\s*\z/ ) {
			push( @sections, { name => $1, options => {} } );
			next;
		}
		next if !@sections || $line !~ /\A\s*([^=]+?)\s*=\s*(.*?)\s*\z/;
		$sections[-1]{options}{ normalize_name($1) } = $2;
	}

	return \@sections;
} ## end sub parse_config

=head2 normalize_name

Returns a Samba option name as compared, lower case with runs of
whitespace as one space.

    normalize_name('Read  Only');    # 'read only'

=cut

sub normalize_name {
	my ($name) = @_;

	$name = lc( $name // '' );
	$name =~ s/\s+/ /g;
	$name =~ s/\A | \z//g;

	return $name;
}

=head2 true

Returns 1 if a Samba value is true, C<yes>, C<true>, C<1>, or C<on>,
else 0.

    true('Yes');    # 1

=cut

sub true {
	my ($value) = @_;

	return ( ( $value // '' ) =~ /\A\s*(?:yes|true|1|on)\s*\z/i ) ? 1 : 0;
}

=head2 list_values

Splits a Samba list, such as C<valid users>, on commas and whitespace,
keeping double quoted names with spaces whole, and dropping C<EXCEPT>.

    list_values('@staff, "Some User" bob');    # ( '@staff', 'Some User', 'bob' )

=cut

sub list_values {
	my ($value) = @_;

	my @values;
	while ( ( $value // '' ) =~ /\G[\s,]*(?:"([^"]*)"|([^\s,"]+))/gc ) {
		my $item = $1 // $2;
		next if $item eq '' || uc($item) eq 'EXCEPT';
		push( @values, $item );
	}

	return @values;
} ## end sub list_values

=head2 config_file

Returns where smb.conf is, from C<smbd -b>, else C<%DEFAULT_CONFIG> for
the OS.

    config_file('freebsd');    # '/usr/local/etc/smb4.conf'

=cut

sub config_file {
	my ($os) = @_;

	if ( defined( System::InvAndConf::Util::find_in_path('smbd') ) ) {
		my $output = System::InvAndConf::Util::run_command( 'smbd', '-b' );
		return $1 if defined($output) && $output =~ /^\s*CONFIGFILE:\s*(\S+)/m;
	}

	return $DEFAULT_CONFIG{ $os // $OSNAME } // $DEFAULT_CONFIG{linux};
} ## end sub config_file

# _add_share
#
# Adds a share, and its clients from the options listing who it is
# shared with, to what collect returns.
#
# Args...
#   - collected :: The hash ref collect returns.
#   - name :: The share's name.
#   - source :: 'testparm', 'usershare', or 'zfs:DATASET'.
#   - options :: Hash ref of its options, names normalized.
#   - no_clients :: If true, its clients are not taken from its options,
#     as for usershares, whose ACL is used.
#
# Returns the share hash ref added.
#
# Example...
#   _add_share( \%collected, 'data', 'testparm', { path => '/srv/data', 'valid users' => '@staff' } );
sub _add_share {
	my ( $collected, $name, $source, $options, $no_clients ) = @_;

	my $share = {
		name      => $name,
		path      => $options->{path},
		source    => $source,
		read_only => ( exists( $options->{'read only'} ) ? true( $options->{'read only'} ) : 1 ),
		guest_ok  => true( $options->{'guest ok'} ),
		comment   => $options->{comment},
		options   => $options,
	};
	push( @{ $collected->{shares} }, $share );
	return $share if $no_clients;

	my %clients;
	my @order;
	foreach my $option ( sort( keys(%CLIENT_OPTIONS) ) ) {
		next if !defined( $options->{$option} );
		my $is_host = $option =~ /\Ahosts /;
		foreach my $who ( list_values( $options->{$option} ) ) {
			push( @order, $who ) if !$clients{$who};
			$clients{$who} //= {
				name    => $name,
				client  => $who,
				kind    => ( $is_host ? 'host' : ( $who =~ /\A[@+&]/ ? 'group' : 'user' ) ),
				options => [],
				source  => $source,
			};
			push( @{ $clients{$who}{options} }, $CLIENT_OPTIONS{$option} );
		} ## end foreach my $who ( list_values( $options->{$option...}))
	} ## end foreach my $option ( sort( keys(%CLIENT_OPTIONS...)))
	push( @{ $collected->{clients} }, map { $clients{$_} } @order );

	return $share;
} ## end sub _add_share

1;
