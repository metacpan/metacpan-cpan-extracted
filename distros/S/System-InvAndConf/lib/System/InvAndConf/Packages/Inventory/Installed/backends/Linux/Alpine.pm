package System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Alpine;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Installed::backends::Linux';
use File::Slurp              qw(read_file);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Alpine - Alpine installed packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<apk list --installed>, with C<--root> under a root.

Then C</etc/apk/world>, under the root too, the packages asked for by
name, so the rest were only installed as dependencies. apk does not
record which repo a package came from, so C<repo> is undef.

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
	push( @command, 'list', '--installed' );

	my $packages = parse_apk_list( System::InvAndConf::Util::run_command(@command) );
	return undef if !defined($packages);

	my $world = parse_world( scalar( read_file( ( $root // '' ) . '/etc/apk/world', err_mode => 'quiet' ) ) );
	add_details( $packages, $world );

	return $packages;
} ## end sub collect

=head2 parse_apk_list

Parses C<apk list --installed>, lines such as
C<musl-1.2.5-r0 x86_64 {musl} (MIT) [installed]>. C<repo> is undef, and
C<automatic> is too until L</add_details> fills it in. Returns an array
ref of packages, or undef if given undef.

    parse_apk_list("musl-1.2.5-r0 x86_64 {musl} (MIT) [installed]\n");
    # [ { name => 'musl', version => '1.2.5-r0', arch => 'x86_64', origin => 'musl', manager => 'apk',
    #     repo => undef, automatic => undef } ]

=cut

sub parse_apk_list {
	my ($output) = @_;

	return undef if !defined($output);

	my @packages;
	foreach my $line ( split( /\n/, $output ) ) {
		next if $line !~ /\A(\S+?)-([0-9][^-\s]*-r[0-9]+)\s+(\S+)(?:\s+\{([^}]*)\})?/;
		my $name    = $1;
		my $version = $2;
		my $arch    = $3;
		my $origin  = $4;
		push(
			@packages,
			{
				name      => $name,
				version   => $version,
				arch      => $arch,
				origin    => $origin,
				manager   => 'apk',
				repo      => undef,
				automatic => undef,
			}
		);
	} ## end foreach my $line ( split( /\n/, $output ) )

	return \@packages;
} ## end sub parse_apk_list

=head2 parse_world

Parses C</etc/apk/world>, a package a line, as a name alone or with a
version constraint or repo tag, such as C<nginx>, C<busybox=1.36.1-r0>,
C<curl@edge>, or C<zsh>5>. Returns a hash ref of the names to 1, or
undef if given undef.

    parse_world("busybox=1.36.1-r0\ncurl@edge\nnginx\n");    # { busybox => 1, curl => 1, nginx => 1 }

=cut

sub parse_world {
	my ($text) = @_;

	return undef if !defined($text);

	my %names;
	foreach my $line ( split( /\n/, $text ) ) {
		$line =~ s/\A\s+|\s+\z//g;
		next if $line eq '' || $line =~ /\A#/;
		next if $line                !~ /\A!?([^\s<>=~\@!]+)/;
		$names{$1} = 1;
	}

	return \%names;
} ## end sub parse_world

=head2 add_details

Sets C<automatic> on each of an array ref of packages, 0 for those in a
hash ref as from L</parse_world> and 1 for the rest, or undef for all
if given undef, as when the world file can not be read. Returns
nothing.

    add_details( $packages, { nginx => 1 } );

=cut

sub add_details {
	my ( $packages, $world ) = @_;

	foreach my $package ( @{$packages} ) {
		$package->{automatic} = undef;
		if ( defined($world) ) {
			$package->{automatic} = $world->{ $package->{name} } ? 0 : 1;
		}
	}

	return;
} ## end sub add_details

1;
