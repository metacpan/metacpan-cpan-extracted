package System::InvAndConf::Shares;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::Shares - NFS exports and Samba shares, who they are shared with, and their options, for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Its config units, see System::InvAndConf/Extending. Shares need zfs,
# mounts, and users, for what they share and who they share it with.
our %AREA = ( configs =>
		[ { key => 'shares', module => 'System::InvAndConf::Shares::Config', needs => [qw(zfs mounts users)] } ] );

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	shares => {
		path   => 'shares.all.shares',
		find   => ['path'],
		fields => {
			protocol   => 'text',
			name       => 'text',
			path       => 'text',
			source     => 'text',
			filesystem => 'text',
			read_only  => 'boolean',
			guest_ok   => 'boolean',
			comment    => 'text_empty',
		},
		key => [qw(protocol name)],
		max => 4096,
	},
	share_clients => {
		path   => 'shares.all.clients',
		find   => ['client'],
		fields => {
			protocol      => 'text',
			name          => 'text',
			client        => 'text',
			kind          => 'text',
			options       => 'text_empty',
			exported_with => 'text_empty',
			source        => 'text',
		},
		key => [qw(protocol name client)],
		max => 4096,
	},
	share_settings => {
		path   => 'shares.all.settings',
		fields => {
			protocol => 'text',
			name     => 'text',
			value    => 'text_empty',
		},
		key => [qw(protocol name)],
		max => 1024,
	},
);

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected.
our @PARTS = (
	{ key => 'nfs', module => 'System::InvAndConf::Shares::NFS' },
	{ key => 'smb', module => 'System::InvAndConf::Shares::SMB' },
	{ key => 'all', module => 'System::InvAndConf::Shares', method => 'all' },
);

=head1 SYNOPSIS

    use System::InvAndConf::Shares;

    my $shares = System::InvAndConf::Shares->collect;
    # { nfs => { shares => [ { name => '/srv', path => '/srv', source => '/etc/exports', ... } ],
    #            clients => [ { name => '/srv', client => '10.0.0.0/24', kind => 'network', ... } ], errors => [] },
    #   smb => { shares => [ ... ], clients => [ ... ], settings => [ { name => 'workgroup', value => 'HOME' } ],
    #            errors => [] },
    #   all => { shares => [ ... ], clients => [ ... ], settings => [ ... ] } }

=head1 DESCRIPTION

The entry point of the shares area, C<shares> in the report of
L<System::InvAndConf/collect>. Reads what a host shares, for an
inventory. L<System::InvAndConf::Shares::Config> sets them up as a
config says.

The parts are...

- nfs :: L<System::InvAndConf::Shares::NFS>, NFS exports, from the
exports files, C<exportfs -v> on Linux, and ZFS C<sharenfs>.

- smb :: L<System::InvAndConf::Shares::SMB>, Samba shares and
C<[global]> settings, from C<testparm -s>, usershares, and ZFS
C<sharesmb>.

- all :: L</all>, what is shared by NFS and SMB together, as the rows of
an inventory.

The nfs and smb parts each have an C<errors> array ref of what is wrong
in what it read. One that fails outright is skipped.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>, which collects the
parts and returns the area's tree. It takes such options as C<want>
and C<os>.

    my $shares = System::InvAndConf::Shares->collect( want => ['shares.nfs'] );

=cut

=head2 all

Returns what is shared by NFS and SMB together, as the rows of an
inventory, as C<shares.all> of the report, from the parts collected
before it, a hash ref of...

- shares :: Array ref of hash refs of C<protocol>, C<nfs> or C<smb>,
C<name>, C<path>, C<source>, C<filesystem>, C<read_only>, C<guest_ok>,
C<comment>, and C<raw>, a hash ref of its C<options>.

- clients :: Array ref of the clients of each, as its part gives them,
with C<protocol>.

- settings :: Array ref of the settings of each, as its part gives them,
with C<protocol>.

Takes C<collected>, the report so far. Dies if C<shares.nfs> or
C<shares.smb> is not in it, with the protocol and why, as what it
shares can then not be told. What a part says is wrong with what it
read, its C<errors>, is put in C<warnings> of the report, under
C<shares.all>.

    my $all = System::InvAndConf::Shares->all( collected => $report );
    # { shares => [ { protocol => 'nfs', name => '/srv', path => '/srv', ... } ],
    #   clients => [ { protocol => 'nfs', name => '/srv', client => '10.0.0.0/24', ... } ],
    #   settings => [ { protocol => 'smb', name => 'workgroup', value => 'HOME' } ] }

=cut

sub all {
	my ( $class, %opts ) = @_;

	my %all = ( shares => [], clients => [], settings => [] );
	my @warnings;
	foreach my $protocol (qw(nfs smb)) {
		my $found = System::InvAndConf::Area::found( $opts{collected}, 'shares.' . $protocol );
		if ( !defined($found) ) {
			my $error = $opts{collected}{errors}{ 'shares.' . $protocol } // 'not collected';
			die( $protocol . ': ' . $error . "\n" );
		}
		foreach my $share ( @{ $found->{shares} } ) {
			push(
				@{ $all{shares} },
				{
					protocol   => $protocol,
					name       => $share->{name},
					path       => $share->{path},
					source     => $share->{source},
					filesystem => $share->{filesystem},
					read_only  => $share->{read_only},
					guest_ok   => $share->{guest_ok},
					comment    => $share->{comment},
					raw        => { options => $share->{options} // {} },
				}
			);
		} ## end foreach my $share ( @{ $found->{shares} } )
		push( @{ $all{clients} },  map { { %{$_}, protocol => $protocol } } @{ $found->{clients} } );
		push( @{ $all{settings} }, map { { %{$_}, protocol => $protocol } } @{ $found->{settings} // [] } );
		push( @warnings,           map { $protocol . ': ' . $_ } @{ $found->{errors} // [] } );
	} ## end foreach my $protocol (qw(nfs smb))
	$opts{collected}{warnings}{'shares.all'} = join( '; ', @warnings ) if @warnings;

	return \%all;
} ## end sub all

1;
