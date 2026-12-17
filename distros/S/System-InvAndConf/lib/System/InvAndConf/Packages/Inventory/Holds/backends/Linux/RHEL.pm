package System::InvAndConf::Packages::Inventory::Holds::backends::Linux::RHEL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Holds::backends::Linux';
use File::Slurp                                    qw(read_file);
use System::InvAndConf::Packages::Inventory::Holds qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Holds::backends::Linux::RHEL - RHEL and derivatives version locked packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The versionlock files, relative to the root, dnf5's first.
our @FILES
	= ( '/etc/dnf/versionlock.toml', '/etc/dnf/plugins/versionlock.list', '/etc/yum/pluginconf.d/versionlock.list' );

=head1 DESCRIPTION

Reads the versionlock files, for the host or a root, so the plugin need
not be installed to list them: dnf5's C</etc/dnf/versionlock.toml>, and
dnf4's C</etc/dnf/plugins/versionlock.list> or yum's
C</etc/yum/pluginconf.d/versionlock.list>. Excludes, entries starting
with C<!>, are not holds and are left out.

=head1 METHODS

=head2 collect

Returns an array ref of the version locked package names, empty if there
are no versionlock files, or undef if one can not be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = '';
	if ( defined( $target->{root} ) ) {
		$root = $target->{root};
	}
	my %held;
	foreach my $file (@FILES) {
		next if !-e $root . $file;
		my $text = read_file( $root . $file, err_mode => 'quiet' );
		return undef if !defined($text);
		my $names;
		if ( $file =~ /\.toml\z/ ) {
			$names = parse_toml($text);
		} else {
			$names = parse_list($text);
		}
		foreach my $name ( @{$names} ) {
			$held{$name} = 1;
		}
	} ## end foreach my $file (@FILES)

	return [ sort( keys(%held) ) ];
} ## end sub collect

=head2 parse_list

Returns an array ref of the names in a dnf4 or yum versionlock list, a
C<name-epoch:version-release.arch> pattern a line, or for yum,
C<epoch:name-version-release.arch>.

    parse_list("curl-0:7.76.1-26.el9.*\n!kernel-0:5.14.0-1.el9.*\n");    # ['curl']

=cut

sub parse_list {
	my ($text) = @_;

	my @names;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		$line =~ s/\A\s+|\s+\z//g;
		next if $line eq '';
		# comments, and excludes, which are not holds
		next if $line =~ /\A[#!]/;
		# yum writes the epoch first, as in 0:bash-4.2.46-34.el7.*
		my $name = $line;
		$name =~ s/\A[0-9]+://;
		# strip the version-release, leaving the name
		my $stripped = $name =~ s/-[^-]+-[^-]+\z//;
		next if !$stripped;
		next if $name eq '';
		push( @names, $name );
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@names;
} ## end sub parse_list

=head2 parse_toml

Returns an array ref of the names in dnf5's versionlock.toml, the C<name>
of each C<[[packages]]> table.

    parse_toml(qq{version = "1.0"\n[[packages]]\nname = "curl"\n[[packages.conditions]]\nkey = "evr"\n});
    # ['curl']

=cut

sub parse_toml {
	my ($text) = @_;

	my @names;
	my $section = '';
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A\s*\[\[?\s*([^\]]+?)\s*\]\]?\s*\z/ ) {
			$section = $1;
		} elsif ( $section eq 'packages' && $line =~ /\A\s*name\s*=\s*["']([^"']+)["']/ ) {
			push( @names, $1 );
		}
	}

	return \@names;
} ## end sub parse_toml

1;
