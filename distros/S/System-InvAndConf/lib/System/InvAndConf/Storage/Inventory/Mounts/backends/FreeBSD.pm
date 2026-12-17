package System::InvAndConf::Storage::Inventory::Mounts::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                        qw(-no_match_vars);
use System::InvAndConf::Util                       qw();
use System::InvAndConf::Storage::Inventory::Mounts qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Mounts::backends::FreeBSD - mounts, swap, and jail fstabs on FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Joins the parameters jail -e gives, a control character no value is
# expected to have.
our $EXHIBIT_SEPARATOR = "\x1f";

=head1 SYNOPSIS

    my $mounts = System::InvAndConf::Storage::Inventory::Mounts->collect( os => 'freebsd', target => { jail => 'www' } );

=head1 DESCRIPTION

Reads C<mount -p> and C<swapctl -l>, and for a jail, its path via
C<jls> and C<mount.fstab> via C<jail -e>, see L</jail>, C<mount> and
C<jls> via libxo JSON.

=head1 METHODS

=head2 mounted

Returns an array ref of what is mounted, see
L<System::InvAndConf::Storage::Inventory::Mounts/collect>, or undef if it can not be read.

=cut

sub mounted {
	my $mounted = System::InvAndConf::Util::libxo_json( 'mount', '-p' );
	return undef if !defined($mounted);

	require System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD;
	return System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD::parse_mount_p($mounted);
}

=head2 swap

Returns an array ref of the devices swapped on, or undef if it can not
be read.

=cut

sub swap {
	my $output = System::InvAndConf::Util::run_command( 'swapctl', '-l' );
	return undef if !defined($output);

	return System::InvAndConf::Storage::Inventory::Mounts::parse_swap_list($output);
}

=head2 systemd

Returns 0.

=cut

sub systemd {
	return 0;
}

=head2 units

Returns an empty hash ref.

=cut

sub units {
	return {};
}

=head2 jail

Takes a jail name. Returns a hash ref of C<root>, its path, from C<jls>,
and C<fstab>, the file its C<mount.fstab> names. That is a
pseudo-parameter, which C<jls> can not show, so it is read via
C<jail -f FILE -e SEP>, from the file rc.d/jail starts it from, see
L</jail_conf>, which needs FreeBSD 13.0 or later. Dies if it is not
running, that can not be read, or it has no C<mount.fstab>, as then
there is no fstab of its own to manage. A jail only in rc.conf, by C<jail_NAME_rootdir> and the
like, is not read, so has none.

    System::InvAndConf::Storage::Inventory::Mounts::backends::FreeBSD->jail('www');    # { root => '/usr/local/jails/www', fstab => '/etc/fstab.www' }

=cut

sub jail {
	my ( $class, $name ) = @_;

	my $jls = System::InvAndConf::Util::libxo_json( 'jls', '-j', $name, 'path' );
	die( 'jail ' . $name . " is not running\n" ) if !defined($jls);
	my $root = parse_jls( $jls, $name );

	my $conf      = jail_conf($name);
	my $exhibited = System::InvAndConf::Util::run_command( 'jail', '-f', $conf, '-e', $EXHIBIT_SEPARATOR );
	die( 'jail -e could not read ' . $conf . ' for jail ' . $name . ', which needs FreeBSD 13.0 or later' . "\n" )
		if !defined($exhibited);
	my $params = parse_jail_exhibit( $exhibited, $name ) // {};
	my $fstab  = $params->{'mount.fstab'};
	if ( !defined($fstab) || $fstab !~ m{\A/} ) {
		die( 'jail ' . $name . ' has no mount.fstab set in ' . $conf . "\n" );
	}

	return { root => $root, fstab => $fstab };
} ## end sub jail

=head2 jail_conf

Takes a jail name. Returns the file rc.d/jail starts it from, the first
of C<jail_NAME_conf> in rc.conf, NAME with all but letters and digits
made C<_>, else C</etc/jail.NAME.conf>, if readable, then
C</etc/jail.conf.d/NAME.conf>, if readable and C<jail_conf> does not
C<.include> that dir, else C<jail_conf>, default C</etc/jail.conf>.

    jail_conf('www');    # '/etc/jail.conf.d/www.conf'

=cut

sub jail_conf {
	my ($name) = @_;

	( my $variable_name = $name ) =~ s/[^A-Za-z0-9]/_/g;
	my $own_conf = _sysrc( 'jail_' . $variable_name . '_conf' ) // '/etc/jail.' . $name . '.conf';
	return $own_conf if -r System::InvAndConf::Util::root_path($own_conf);

	my $main_conf = _sysrc('jail_conf') // '/etc/jail.conf';
	my $dir_conf  = '/etc/jail.conf.d/' . $name . '.conf';
	if ( -r System::InvAndConf::Util::root_path($dir_conf) ) {
		my $main_text = System::InvAndConf::Util::read_root($main_conf) // '';
		# as rc.d/jail checks, so the dir's file is not read twice
		return $dir_conf if $main_text !~ m{^\s*\.include\s*["']?/etc/jail\.conf\.d/}m;
	}

	return $main_conf;
} ## end sub jail_conf

=head1 FUNCTIONS

=head2 parse_jls

Takes the decoded C<jls --libxo json -j NAME path> and the jail's name,
for errors. Returns its path, C<''> for C</>, as the host's root is.
Dies if it is missing.

    parse_jls( { 'jail-information' => { jail => [ { path => '/usr/local/jails/www' } ] } }, 'www' );
    # '/usr/local/jails/www'

=cut

sub parse_jls {
	my ( $jls, $name ) = @_;

	my $information = ref($jls) eq 'HASH' ? $jls->{'jail-information'} : undef;
	my $jails       = ref($information) eq 'HASH' ? $information->{jail} : undef;
	my $jail        = ref($jails) eq 'ARRAY' && ref( $jails->[0] ) eq 'HASH' ? $jails->[0] : {};
	my $root        = $jail->{path};
	if ( !defined($root) || $root !~ m{\A/} ) {
		die( 'the path of jail ' . $name . " could not be found\n" );
	}

	return $root eq '/' ? '' : $root;
} ## end sub parse_jls

=head2 parse_jail_exhibit

Takes the output of C<jail -e $EXHIBIT_SEPARATOR>, a line per jail
configured, each of C<name=value> fields joined by the separator, and a
jail's name. Returns a hash ref of that jail's parameters to their
values, with the quotes jail(8) puts around a value with spaces or
quotes, or an empty one, taken off, or undef if it is not there or the
output is undef. A parameter without a value, such as C<persist>, is
C<''>, and one of several values has them as given, joined by C<,>.

    parse_jail_exhibit( "name=www\x1fpath=/jails/www\x1fmount.fstab=/etc/fstab.www\x1fpersist\n", 'www' );
    # { name => 'www', path => '/jails/www', 'mount.fstab' => '/etc/fstab.www', persist => '' }

=cut

sub parse_jail_exhibit {
	my ( $output, $name ) = @_;

	foreach my $line ( split( /\n/, $output // '' ) ) {
		my %params;
		foreach my $field ( split( /\Q$EXHIBIT_SEPARATOR\E/, $line ) ) {
			my ( $param, $value ) = split( /=/, $field, 2 );
			$value //= '';
			# quoted "..." or '...', with \ before the quote and \ in it
			if ( $value =~ /\A(["'])(.*)\1\z/s ) {
				$value = $2;
				$value =~ s/\\(.)/$1/gs;
			}
			$params{$param} = $value;
		} ## end foreach my $field ( split( /\Q$EXHIBIT_SEPARATOR\E/...))
		return \%params if defined( $params{name} ) && $params{name} eq $name;
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return undef;
} ## end sub parse_jail_exhibit

# _sysrc
#
# Reads a rc.conf variable, defaults included, via sysrc -n.
#
# Args...
#   - variable :: The variable's name, such as jail_conf.
#
# Returns its value, the trailing newline taken off, or undef if it is
# not set or sysrc fails.
#
# Example...
#   _sysrc('jail_conf');        # '/etc/jail.conf'
#   _sysrc('jail_www_conf');    # undef, if not set
sub _sysrc {
	my ($variable) = @_;

	my $value = System::InvAndConf::Util::run_command( 'sysrc', '-n', $variable );
	return undef if !defined($value);
	$value =~ s/\s+\z//;

	return $value eq '' ? undef : $value;
}

1;
