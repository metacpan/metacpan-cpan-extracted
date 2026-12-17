package System::InvAndConf::Packages::Inventory::Installed::backends::Linux::OpenWrt;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Installed::backends::Linux';
use File::Slurp qw(read_file);
use JSON;
use System::InvAndConf::Util qw();
use System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Alpine qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Installed::backends::Linux::OpenWrt - OpenWrt installed packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

OpenWrt 25.12 and later, which use apk 3. Read via
C<apk query --installed --format json>, with C<--root> under a root, as
OpenWrt versions such as C<26.288.56989~75a306d> or C<27> often lack the
C<-rN> that C<apk list> output is split on.

Then C</etc/apk/world>, under the root too, for C<automatic>, as on
Alpine. apk does not record which repo a package came from, so C<repo>
is undef.

=head1 METHODS

=head2 collect

Returns an array ref of packages, or undef if apk fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = $target->{root};

	my @command = ('apk');
	if ( defined($root) ) {
		push( @command, '--root', $root );
	}
	push( @command, 'query', '--installed', '--format', 'json', '--fields', 'name,version,arch,origin', '*' );
	my $packages = parse_apk_query( System::InvAndConf::Util::run_command(@command) );
	return undef if !defined($packages);

	my $world_text = read_file( ( $root // '' ) . '/etc/apk/world', err_mode => 'quiet' );
	my $world      = System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Alpine::parse_world($world_text);
	System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Alpine::add_details( $packages, $world );

	return $packages;
} ## end sub collect

=head2 parse_apk_query

Parses the JSON from C<apk query --format json --fields
name,version,arch,origin>, an array of hash refs. C<repo> is undef, and
C<automatic> is too until
L<System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Alpine/add_details>
fills it in. Entries without a name or version are skipped. Returns an
array ref of packages, or undef if given undef or it is not a JSON
array.

    parse_apk_query('[{"name":"luci","version":"26.288.56989~75a306d","arch":"noarch","origin":"feeds/luci/collections/luci"}]');
    # [ { name => 'luci', version => '26.288.56989~75a306d', arch => 'noarch',
    #     origin => 'feeds/luci/collections/luci', manager => 'apk', repo => undef, automatic => undef } ]

=cut

sub parse_apk_query {
	my ($output) = @_;

	return undef if !defined($output);
	my $entries = eval { JSON->new->decode($output) };
	return undef if ref($entries) ne 'ARRAY';

	my @packages;
	foreach my $entry ( @{$entries} ) {
		next if ref($entry) ne 'HASH';
		next if !defined( $entry->{name} );
		next if !defined( $entry->{version} );
		push(
			@packages,
			{
				name      => $entry->{name},
				version   => $entry->{version},
				arch      => $entry->{arch},
				origin    => $entry->{origin},
				manager   => 'apk',
				repo      => undef,
				automatic => undef,
			}
		);
	} ## end foreach my $entry ( @{$entries} )

	return \@packages;
} ## end sub parse_apk_query

1;
