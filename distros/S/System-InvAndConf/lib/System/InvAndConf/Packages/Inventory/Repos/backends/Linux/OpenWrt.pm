package System::InvAndConf::Packages::Inventory::Repos::backends::Linux::OpenWrt;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux';
use File::Slurp qw(read_file);

=head1 NAME

System::InvAndConf::Packages::Inventory::Repos::backends::Linux::OpenWrt - OpenWrt package feeds

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

OpenWrt 25.12 and later, which use apk 3. The feeds are the C<.list>
files in C</etc/apk/repositories.d>, such as C<distfeeds.list> and
C<customfeeds.list>, then C</etc/apk/repositories> if there is one,
for the host or a root. Commented out lines are not listed, as
C<customfeeds.list> ships with a commented out example.

A feed is named by its tag, without the C<@>, else by the dir holding
C<packages.adb>, such as C<base> or C<luci>. The target's own feed,
C<targets/x86/64/packages>, is C<core>, and the kernel modules feed,
C<targets/x86/64/kmods/VERSION>, is C<kmods>, as OpenWrt names them.
apk always checks signatures, against the keys in C</etc/apk/keys>.

C<extra> has C<line>, the line as it is, and C<tag> if tagged.

=head1 METHODS

=head2 collect

Returns an array ref as from
L<System::InvAndConf::Packages::Inventory::Repos>, or undef if none of
the files can be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = '';
	if ( defined( $target->{root} ) ) {
		$root = $target->{root};
	}

	my @files;
	my $dir_handle;
	if ( opendir( $dir_handle, $root . '/etc/apk/repositories.d' ) ) {
		foreach my $entry ( sort( readdir($dir_handle) ) ) {
			next if $entry !~ /\A[^.].*\.list\z/;
			push( @files, '/etc/apk/repositories.d/' . $entry );
		}
		closedir($dir_handle);
	}
	push( @files, '/etc/apk/repositories' );

	my @repos;
	my $read_any = 0;
	foreach my $file (@files) {
		my $text = read_file( $root . $file, err_mode => 'quiet' );
		next if !defined($text);
		$read_any = 1;
		push( @repos, @{ parse_repositories( $text, $file ) } );
	}
	return undef if !$read_any;

	return \@repos;
} ## end sub collect

=head2 parse_repositories

Parses an apk repositories file, as found in
C</etc/apk/repositories.d>. Takes the text and the path it was read
from, used for C<file>. Returns an array ref as from
L<System::InvAndConf::Packages::Inventory::Repos>, or undef if given
undef.

    parse_repositories( "https://downloads.openwrt.org/releases/25.12.6/packages/x86_64/base/packages.adb\n",
        '/etc/apk/repositories.d/distfeeds.list' );
    # [ { name => 'base', url => 'https://downloads.openwrt.org/releases/25.12.6/packages/x86_64/base/packages.adb',
    #     enabled => 1, signed => 1, key => undef, priority => undef,
    #     file => '/etc/apk/repositories.d/distfeeds.list', managed => 0,
    #     extra => { line => 'https://downloads.openwrt.org/releases/25.12.6/packages/x86_64/base/packages.adb' } } ]

=cut

sub parse_repositories {
	my ( $text, $file ) = @_;

	return undef if !defined($text);

	my @repos;
	foreach my $line ( split( /\n/, $text ) ) {
		next if $line =~ /\A\s*#/;
		next if $line !~ /\A\s*(?:\@(\S+)\s+)?((?:[a-z][a-z0-9+.\-]*:\/\/|\/)\S*)\s*\z/;
		my $tag = $1;
		my $url = $2;

		my %repo = (
			name     => feed_name($url),
			url      => $url,
			enabled  => 1,
			signed   => 1,
			key      => undef,
			priority => undef,
			file     => $file,
			managed  => 0,
			extra    => { line => $url },
		);
		if ( defined($tag) ) {
			$repo{name}        = $tag;
			$repo{extra}{tag}  = $tag;
			$repo{extra}{line} = '@' . $tag . ' ' . $url;
		}
		push( @repos, \%repo );
	} ## end foreach my $line ( split( /\n/, $text ) )

	return \@repos;
} ## end sub parse_repositories

=head2 feed_name

Returns the name of a feed from its URL. C<core> for the target's own
packages, C<kmods> for its kernel modules, else the dir holding
C<packages.adb>, or the last part of the URL path if it does not end in
a file.

    feed_name('https://downloads.openwrt.org/releases/25.12.6/targets/x86/64/packages/packages.adb');    # 'core'
    feed_name('https://downloads.openwrt.org/releases/25.12.6/targets/x86/64/kmods/6.12.112-1-b412/packages.adb');    # 'kmods'
    feed_name('https://downloads.openwrt.org/releases/25.12.6/packages/x86_64/luci/packages.adb');    # 'luci'

=cut

sub feed_name {
	my ($url) = @_;

	my @parts;
	foreach my $part ( split( /\//, $url ) ) {
		next if $part eq '';
		push( @parts, $part );
	}
	if ( @parts && $parts[-1] =~ /\.adb\z/ ) {
		pop(@parts);
	}

	my $targets_at = -1;
	foreach my $index ( 0 .. $#parts ) {
		if ( $parts[$index] eq 'targets' ) {
			$targets_at = $index;
		}
	}
	if ( $targets_at >= 0 ) {
		# targets/TARGET/SUBTARGET/packages or targets/TARGET/SUBTARGET/kmods/VERSION
		my $after_target = $parts[ $targets_at + 3 ] // '';
		return 'kmods' if $after_target eq 'kmods';
		return 'core'  if $after_target eq 'packages';
	}

	return $parts[-1] // $url;
} ## end sub feed_name

1;
