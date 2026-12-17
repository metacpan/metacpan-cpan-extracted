package System::InvAndConf::Packages::Inventory::Updates::backends::Linux::OpenWrt;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Updates::backends::Linux';
use JSON;
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Updates::backends::Linux::OpenWrt - OpenWrt pending updates

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where apk keeps the fetched indexes. On OpenWrt it is a link into /tmp,
# so it is empty after each boot until apk update is run.
our $INDEX_DIR = '/var/cache/apk';

=head1 DESCRIPTION

OpenWrt 25.12 and later, which use apk 3. The installed versions come
from C<apk query --installed --format json>, and the new ones from
C<apk query --upgradable --format json>, against the indexes as last
fetched.

OpenWrt keeps the indexes in C</tmp>, so they are gone after a reboot
until C<apk update> is run. With none fetched, undef is returned, as
the updates can not be told, rather than an empty list saying there are
none.

=head1 METHODS

=head2 collect

Returns an array ref of pending updates, or undef if apk fails or no
indexes have been fetched.

=cut

sub collect {
	return undef if !have_indexes($INDEX_DIR);

	my @query     = ( 'apk', 'query', '--format', 'json', '--fields', 'name,version' );
	my $installed = System::InvAndConf::Util::run_command( @query, '--installed', '*' );
	return undef if !defined($installed);
	my $upgradable = System::InvAndConf::Util::run_command( @query, '--upgradable', '*' );

	return parse_apk_query( $installed, $upgradable );
} ## end sub collect

=head2 have_indexes

Returns 1 if a dir holds a fetched apk index, a file starting with
C<APKINDEX.>, else 0.

    have_indexes('/var/cache/apk');    # 0 just after boot

=cut

sub have_indexes {
	my ($dir) = @_;

	my $dir_handle;
	return 0 if !opendir( $dir_handle, $dir );
	my @indexes = grep { /\AAPKINDEX\./ } readdir($dir_handle);
	closedir($dir_handle);
	return 1 if @indexes;

	return 0;
} ## end sub have_indexes

=head2 parse_apk_query

Takes the JSON from C<apk query --format json --fields name,version>
for the installed packages, then that for the upgradable ones, which
gives the new versions. Returns an array ref of hash refs of C<name>,
C<version>, the installed version, and C<new_version>, sorted by name,
or undef if either is undef or not a JSON array.

    parse_apk_query( '[{"name":"luci","version":"26.288.56989~75a306d"}]',
        '[{"name":"luci","version":"26.304.26398~e969939"}]' );
    # [ { name => 'luci', version => '26.288.56989~75a306d', new_version => '26.304.26398~e969939' } ]

=cut

sub parse_apk_query {
	my ( $installed_json, $upgradable_json ) = @_;

	return undef if !defined($installed_json);
	return undef if !defined($upgradable_json);
	my $installed  = eval { JSON->new->decode($installed_json) };
	my $upgradable = eval { JSON->new->decode($upgradable_json) };
	return undef if ref($installed) ne 'ARRAY';
	return undef if ref($upgradable) ne 'ARRAY';

	# name to the installed version
	my %installed_versions;
	foreach my $entry ( @{$installed} ) {
		next if ref($entry) ne 'HASH';
		next if !defined( $entry->{name} );
		$installed_versions{ $entry->{name} } = $entry->{version};
	}

	my @updates;
	foreach my $entry ( @{$upgradable} ) {
		next if ref($entry) ne 'HASH';
		next if !defined( $entry->{name} );
		push(
			@updates,
			{
				name        => $entry->{name},
				version     => $installed_versions{ $entry->{name} },
				new_version => $entry->{version},
			}
		);
	} ## end foreach my $entry ( @{$upgradable} )
	@updates = sort { $a->{name} cmp $b->{name} } @updates;

	return \@updates;
} ## end sub parse_apk_query

1;
